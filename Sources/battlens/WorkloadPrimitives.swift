import Darwin
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

final class WorkloadStopToken: @unchecked Sendable {
    private let lock = NSLock()
    private var stopRequested = false

    func requestStop() {
        lock.withLock {
            stopRequested = true
        }
    }

    var isStopRequested: Bool {
        lock.withLock {
            stopRequested
        }
    }
}

private final class WorkloadPrimitiveAccumulator: @unchecked Sendable {
    private let lock = NSLock()
    private var checksum: UInt64 = 0
    private var recordsProcessed: UInt64 = 0

    func add(checksum: UInt64, recordsProcessed: UInt64) {
        lock.withLock {
            self.checksum ^= checksum
            self.recordsProcessed &+= recordsProcessed
        }
    }

    var snapshot: (checksum: UInt64, recordsProcessed: UInt64) {
        lock.withLock {
            (checksum, recordsProcessed)
        }
    }
}

struct WorkloadPrimitiveResult: Equatable {
    let phaseKind: WorkloadPhaseKind
    let label: String
    let requestedDuration: TimeInterval
    let elapsedDuration: TimeInterval
    let checksum: UInt64
    let bytesRead: UInt64
    let bytesWritten: UInt64
    let bytesAllocated: UInt64
    let recordsProcessed: UInt64
    let networkFailures: UInt64
    let warnings: [String]
}

enum WorkloadPrimitives {
    private static let oneMegabyte = 1_024 * 1_024

    static func tempDirectory(rootURL: URL) -> URL {
        rootURL.appendingPathComponent("workload-temp", isDirectory: true)
    }

    static func cacheDirectory(rootURL: URL) -> URL {
        rootURL.appendingPathComponent("workload-cache", isDirectory: true)
    }

    static func prepareTempDirectory(_ tempDirectory: URL) throws {
        try cleanupTempDirectory(tempDirectory)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true, attributes: nil)
    }

    static func cleanupTempDirectory(_ tempDirectory: URL) throws {
        guard FileManager.default.fileExists(atPath: tempDirectory.path) else {
            return
        }

        try FileManager.default.removeItem(at: tempDirectory)
    }

    static func execute(
        _ phase: WorkloadPhase,
        tempDirectory: URL,
        cacheDirectory: URL? = nil,
        activeProcessorCount: Int = ProcessInfo.processInfo.activeProcessorCount,
        stopToken: WorkloadStopToken = WorkloadStopToken()
    ) throws -> WorkloadPrimitiveResult {
        switch phase.kind {
        case .idle:
            return runIdle(phase, stopToken: stopToken)
        case .cpuBurst:
            return runCPUBurst(phase, activeProcessorCount: activeProcessorCount, stopToken: stopToken)
        case .fileIO:
            return try runFileIO(phase, tempDirectory: tempDirectory, stopToken: stopToken)
        case .memoryTouch:
            return runMemoryTouch(phase, stopToken: stopToken)
        case .textProcessing:
            return runTextProcessing(phase, stopToken: stopToken)
        case .jsonParsing:
            return try runJSONParsing(phase, stopToken: stopToken)
        case .htmlProcessing:
            return runHTMLProcessing(phase, stopToken: stopToken)
        case .imageProcessing:
            return try runImageProcessing(phase, stopToken: stopToken)
        case .cachedNetwork:
            return try runCachedNetwork(phase, cacheDirectory: cacheDirectory ?? tempDirectory, stopToken: stopToken)
        }
    }

    private static func runIdle(_ phase: WorkloadPhase, stopToken: WorkloadStopToken) -> WorkloadPrimitiveResult {
        let startedAt = Date()
        let deadline = startedAt.addingTimeInterval(phase.duration)

        while shouldContinue(until: deadline, stopToken: stopToken) {
            Thread.sleep(forTimeInterval: min(0.1, max(0.001, deadline.timeIntervalSinceNow)))
        }

        return result(for: phase, startedAt: startedAt)
    }

    private static func runCPUBurst(
        _ phase: WorkloadPhase,
        activeProcessorCount: Int,
        stopToken: WorkloadStopToken
    ) -> WorkloadPrimitiveResult {
        let startedAt = Date()
        let deadline = startedAt.addingTimeInterval(phase.duration)
        let workerCount = resolvedWorkerCount(for: phase, activeProcessorCount: activeProcessorCount)
        let throttleMicros = cpuThrottleMicros(for: phase.intensity)
        let accumulator = WorkloadPrimitiveAccumulator()

        DispatchQueue.concurrentPerform(iterations: workerCount) { workerIndex in
            var localChecksum = UInt64(workerIndex + 1) &* 0x9E37_79B9_7F4A_7C15
            var localIterations: UInt64 = 0

            repeat {
                for offset in 0..<512 {
                    localChecksum &+= UInt64(offset + 1)
                    localChecksum = localChecksum &* 0xBF58_476D_1CE4_E5B9
                    localChecksum ^= localChecksum >> 29
                    localChecksum = localChecksum &* 0x94D0_49BB_1331_11EB
                    localIterations &+= 1
                }

                if throttleMicros > 0 {
                    usleep(throttleMicros)
                }
            } while shouldContinue(until: deadline, stopToken: stopToken)

            accumulator.add(checksum: localChecksum &+ localIterations, recordsProcessed: localIterations)
        }

        let snapshot = accumulator.snapshot
        return result(
            for: phase,
            startedAt: startedAt,
            checksum: snapshot.checksum,
            recordsProcessed: snapshot.recordsProcessed
        )
    }

    private static func runFileIO(
        _ phase: WorkloadPhase,
        tempDirectory: URL,
        stopToken: WorkloadStopToken
    ) throws -> WorkloadPrimitiveResult {
        let startedAt = Date()
        let deadline = startedAt.addingTimeInterval(phase.duration)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true, attributes: nil)

        let phaseDirectory = tempDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: phaseDirectory, withIntermediateDirectories: true, attributes: nil)
        defer {
            try? FileManager.default.removeItem(at: phaseDirectory)
        }

        let megabytes = min(max(phase.megabytes ?? 4, 1), WorkloadProfileLimits.maxFileIOMegabytes)
        let targetBytes = megabytes * oneMegabyte
        let chunkSize = min(oneMegabyte, targetBytes)
        var bytesWritten: UInt64 = 0
        var bytesRead: UInt64 = 0
        var checksum: UInt64 = 0
        var fileURLs: [URL] = []
        var fileIndex = 0

        while Int(bytesWritten) < targetBytes {
            let remainingBytes = targetBytes - Int(bytesWritten)
            let bytesToWrite = min(chunkSize, remainingBytes)
            let data = deterministicData(size: bytesToWrite, seed: UInt8(truncatingIfNeeded: fileIndex))
            let fileURL = phaseDirectory.appendingPathComponent("chunk-\(fileIndex).bin")
            try data.write(to: fileURL, options: .atomic)
            checksum ^= checksumData(data)
            bytesWritten += UInt64(bytesToWrite)
            fileURLs.append(fileURL)
            fileIndex += 1
        }

        repeat {
            let scanURLs = try FileManager.default.contentsOfDirectory(
                at: phaseDirectory,
                includingPropertiesForKeys: [.fileSizeKey],
                options: [.skipsHiddenFiles]
            ).sorted { $0.lastPathComponent < $1.lastPathComponent }

            for fileURL in scanURLs {
                if stopToken.isStopRequested {
                    break
                }

                let data = try Data(contentsOf: fileURL)
                bytesRead += UInt64(data.count)
                checksum ^= checksumData(data)
            }
        } while shouldContinue(until: deadline, stopToken: stopToken)

        return result(
            for: phase,
            startedAt: startedAt,
            checksum: checksum,
            bytesRead: bytesRead,
            bytesWritten: bytesWritten,
            recordsProcessed: UInt64(fileURLs.count)
        )
    }

    private static func runMemoryTouch(
        _ phase: WorkloadPhase,
        stopToken: WorkloadStopToken
    ) -> WorkloadPrimitiveResult {
        let startedAt = Date()
        let deadline = startedAt.addingTimeInterval(phase.duration)
        let megabytes = min(max(phase.megabytes ?? 64, 1), WorkloadProfileLimits.maxMemoryMegabytes)
        let byteCount = megabytes * oneMegabyte
        let stride = 4_096
        var buffer = [UInt8](repeating: 0, count: byteCount)
        var checksum: UInt64 = 0
        var recordsProcessed: UInt64 = 0
        var value = UInt8(17)

        repeat {
            var index = 0
            while index < buffer.count {
                buffer[index] = value
                checksum &+= UInt64(buffer[index])
                value &+= 31
                recordsProcessed &+= 1
                index += stride
            }
        } while shouldContinue(until: deadline, stopToken: stopToken)

        return result(
            for: phase,
            startedAt: startedAt,
            checksum: checksum,
            bytesAllocated: UInt64(byteCount),
            recordsProcessed: recordsProcessed
        )
    }

    private static func runTextProcessing(
        _ phase: WorkloadPhase,
        stopToken: WorkloadStopToken
    ) -> WorkloadPrimitiveResult {
        let startedAt = Date()
        let deadline = startedAt.addingTimeInterval(phase.duration)
        let recordCount = max(phase.recordCount ?? WorkloadProfileLimits.defaultTextRecordCount, 1)
        var checksum: UInt64 = 0
        var recordsProcessed: UInt64 = 0

        repeat {
            var tokens: [String] = []
            tokens.reserveCapacity(recordCount * wordBank.count)

            for recordIndex in 0..<recordCount {
                let line = syntheticSentence(recordIndex: recordIndex)
                tokens.append(contentsOf: line.split(separator: " ").map(String.init))
            }

            tokens.sort()
            checksum ^= UInt64(tokens.first?.utf8.reduce(0, { $0 + UInt64($1) }) ?? 0)
            checksum &+= UInt64(tokens.last?.utf8.reduce(0, { $0 + UInt64($1) }) ?? 0)
            recordsProcessed += UInt64(tokens.count)
        } while shouldContinue(until: deadline, stopToken: stopToken)

        return result(
            for: phase,
            startedAt: startedAt,
            checksum: checksum,
            recordsProcessed: recordsProcessed
        )
    }

    private static func runJSONParsing(
        _ phase: WorkloadPhase,
        stopToken: WorkloadStopToken
    ) throws -> WorkloadPrimitiveResult {
        let startedAt = Date()
        let deadline = startedAt.addingTimeInterval(phase.duration)
        let recordCount = max(phase.recordCount ?? WorkloadProfileLimits.defaultJSONRecordCount, 1)
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        let records = (0..<recordCount).map {
            SyntheticJSONRecord(
                id: $0,
                name: "record-\($0)",
                tags: ["build", "parse", "battery", "\($0 % 17)"],
                weight: Double(($0 * 31) % 10_000) / 10
            )
        }
        var checksum: UInt64 = 0
        var bytesRead: UInt64 = 0
        var bytesWritten: UInt64 = 0
        var recordsProcessed: UInt64 = 0

        repeat {
            let encoded = try encoder.encode(records)
            let decoded = try decoder.decode([SyntheticJSONRecord].self, from: encoded)
            bytesWritten += UInt64(encoded.count)
            bytesRead += UInt64(encoded.count)
            recordsProcessed += UInt64(decoded.count)
            checksum ^= UInt64(decoded.count)
            checksum &+= UInt64(encoded.prefix(64).reduce(0) { $0 + UInt64($1) })
        } while shouldContinue(until: deadline, stopToken: stopToken)

        return result(
            for: phase,
            startedAt: startedAt,
            checksum: checksum,
            bytesRead: bytesRead,
            bytesWritten: bytesWritten,
            recordsProcessed: recordsProcessed
        )
    }

    private static func runHTMLProcessing(
        _ phase: WorkloadPhase,
        stopToken: WorkloadStopToken
    ) -> WorkloadPrimitiveResult {
        let startedAt = Date()
        let deadline = startedAt.addingTimeInterval(phase.duration)
        let documentCount = max(phase.recordCount ?? WorkloadProfileLimits.defaultHTMLDocumentCount, 1)
        var checksum: UInt64 = 0
        var bytesRead: UInt64 = 0
        var recordsProcessed: UInt64 = 0

        repeat {
            for documentIndex in 0..<documentCount {
                if stopToken.isStopRequested {
                    break
                }

                let document = syntheticHTMLDocument(index: documentIndex)
                let bytes = UInt64(document.utf8.count)
                bytesRead += bytes

                let linkCount = document.components(separatedBy: "<a ").count - 1
                let imageCount = document.components(separatedBy: "<img ").count - 1
                let paragraphCount = document.components(separatedBy: "<p>").count - 1
                let viewportChecksums = simulatedViewportChecksums(document)

                checksum &+= UInt64(linkCount + imageCount + paragraphCount)
                checksum ^= viewportChecksums
                recordsProcessed += UInt64(linkCount + imageCount + paragraphCount + 1)
            }
        } while shouldContinue(until: deadline, stopToken: stopToken)

        return result(
            for: phase,
            startedAt: startedAt,
            checksum: checksum,
            bytesRead: bytesRead,
            recordsProcessed: recordsProcessed
        )
    }

    private static func runImageProcessing(
        _ phase: WorkloadPhase,
        stopToken: WorkloadStopToken
    ) throws -> WorkloadPrimitiveResult {
        let startedAt = Date()
        let deadline = startedAt.addingTimeInterval(phase.duration)
        let imageCount = max(phase.recordCount ?? WorkloadProfileLimits.defaultImageCount, 1)
        var encodedImages: [Data] = []
        encodedImages.reserveCapacity(imageCount)

        for index in 0..<imageCount {
            encodedImages.append(try syntheticPNGData(width: 160, height: 96, seed: UInt8(truncatingIfNeeded: index * 31)))
        }

        var checksum: UInt64 = 0
        var bytesRead: UInt64 = 0
        var bytesWritten: UInt64 = 0
        var recordsProcessed: UInt64 = 0

        repeat {
            for data in encodedImages {
                if stopToken.isStopRequested {
                    break
                }

                guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                    throw BattLensError.message("Failed to decode generated browser-media image.")
                }

                let transformed = try transformedImage(from: image)
                checksum ^= UInt64(transformed.width * 31 + transformed.height)
                checksum &+= checksumData(Data(data.prefix(128)))
                bytesRead += UInt64(data.count)
                bytesWritten += UInt64(transformed.width * transformed.height * 4)
                recordsProcessed += 1
            }
        } while shouldContinue(until: deadline, stopToken: stopToken)

        return result(
            for: phase,
            startedAt: startedAt,
            checksum: checksum,
            bytesRead: bytesRead,
            bytesWritten: bytesWritten,
            recordsProcessed: recordsProcessed
        )
    }

    private static func runCachedNetwork(
        _ phase: WorkloadPhase,
        cacheDirectory: URL,
        stopToken: WorkloadStopToken
    ) throws -> WorkloadPrimitiveResult {
        let startedAt = Date()
        let deadline = startedAt.addingTimeInterval(phase.duration)
        try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true, attributes: nil)

        let requestCount = max(phase.recordCount ?? WorkloadProfileLimits.defaultCachedNetworkRequestCount, 1)
        let megabytes = min(max(phase.megabytes ?? 1, 1), WorkloadProfileLimits.maxCachedNetworkMegabytes)
        let targetBytesPerCycle = max(1, megabytes * oneMegabyte)
        var checksum: UInt64 = 0
        var bytesRead: UInt64 = 0
        var bytesWritten: UInt64 = 0
        var recordsProcessed: UInt64 = 0
        var networkFailures: UInt64 = 0
        var warnings: [String] = []

        repeat {
            for requestIndex in 0..<requestCount {
                if stopToken.isStopRequested {
                    break
                }

                let responseURL = cacheDirectory.appendingPathComponent("browser-media-\(requestIndex).cache")
                let responseSize = max(1_024, targetBytesPerCycle / requestCount)

                do {
                    if !FileManager.default.fileExists(atPath: responseURL.path) {
                        let response = cachedNetworkResponse(index: requestIndex, size: responseSize)
                        try response.write(to: responseURL, options: .atomic)
                        bytesWritten += UInt64(response.count)
                    }

                    let data = try Data(contentsOf: responseURL)
                    bytesRead += UInt64(data.count)
                    checksum ^= checksumData(data)
                    recordsProcessed += 1
                } catch {
                    networkFailures += 1
                    warnings.append("Cached response \(requestIndex) failed: \(error.localizedDescription)")
                }
            }
        } while shouldContinue(until: deadline, stopToken: stopToken)

        return result(
            for: phase,
            startedAt: startedAt,
            checksum: checksum,
            bytesRead: bytesRead,
            bytesWritten: bytesWritten,
            recordsProcessed: recordsProcessed,
            networkFailures: networkFailures,
            warnings: Array(warnings.prefix(5))
        )
    }

    private static func result(
        for phase: WorkloadPhase,
        startedAt: Date,
        checksum: UInt64 = 0,
        bytesRead: UInt64 = 0,
        bytesWritten: UInt64 = 0,
        bytesAllocated: UInt64 = 0,
        recordsProcessed: UInt64 = 0,
        networkFailures: UInt64 = 0,
        warnings: [String] = []
    ) -> WorkloadPrimitiveResult {
        WorkloadPrimitiveResult(
            phaseKind: phase.kind,
            label: phase.label,
            requestedDuration: phase.duration,
            elapsedDuration: max(0, Date().timeIntervalSince(startedAt)),
            checksum: checksum,
            bytesRead: bytesRead,
            bytesWritten: bytesWritten,
            bytesAllocated: bytesAllocated,
            recordsProcessed: recordsProcessed,
            networkFailures: networkFailures,
            warnings: warnings
        )
    }

    private static func resolvedWorkerCount(for phase: WorkloadPhase, activeProcessorCount: Int) -> Int {
        if let workerCount = phase.workerCount {
            return max(1, min(workerCount, max(1, activeProcessorCount)))
        }

        let workerFraction = phase.workerFraction ?? phase.intensity
        let workers = Int(Double(max(1, activeProcessorCount)) * min(max(workerFraction, 0.1), 1.0))
        return max(1, workers)
    }

    private static func cpuThrottleMicros(for intensity: Double) -> useconds_t {
        let normalized = min(max(intensity, 0.05), 1.0)
        guard normalized < 0.99 else {
            return 0
        }

        return useconds_t((1.0 - normalized) * 2_000)
    }

    private static func shouldContinue(until deadline: Date, stopToken: WorkloadStopToken) -> Bool {
        !stopToken.isStopRequested && Date() < deadline
    }

    private static func deterministicData(size: Int, seed: UInt8) -> Data {
        var data = Data(count: size)
        data.withUnsafeMutableBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else {
                return
            }

            let buffer = baseAddress.bindMemory(to: UInt8.self, capacity: size)
            for index in 0..<size {
                buffer[index] = UInt8(truncatingIfNeeded: index) &+ seed
            }
        }
        return data
    }

    private static func checksumData(_ data: Data) -> UInt64 {
        data.reduce(UInt64(0)) { partial, byte in
            (partial &* 16777619) ^ UInt64(byte)
        }
    }

    private static func syntheticHTMLDocument(index: Int) -> String {
        var sections: [String] = []
        sections.reserveCapacity(18)

        for sectionIndex in 0..<18 {
            let title = wordBank[(index + sectionIndex) % wordBank.count]
            let body = (0..<8)
                .map { wordBank[(index + sectionIndex + $0) % wordBank.count] }
                .joined(separator: " ")
            sections.append(
                """
                <section id="section-\(index)-\(sectionIndex)">
                  <h2>\(title.capitalized)</h2>
                  <p>\(body) \(body) \(body)</p>
                  <a href="/article/\(index)/\(sectionIndex)">Read more</a>
                  <img src="/generated/image-\((index + sectionIndex) % 9).png" width="320" height="180">
                </section>
                """
            )
        }

        let metadata = (0..<12)
            .map { "\"metric-\($0)\":\((index + 1) * ($0 + 3))" }
            .joined(separator: ",")

        return """
        <!doctype html>
        <html>
        <head>
          <title>Generated Browser Media Page \(index)</title>
          <script type="application/json">{\(metadata)}</script>
        </head>
        <body>
          <main>
            \(sections.joined(separator: "\n"))
          </main>
        </body>
        </html>
        """
    }

    private static func simulatedViewportChecksums(_ document: String) -> UInt64 {
        let bytes = Array(document.utf8)
        guard !bytes.isEmpty else {
            return 0
        }

        let viewportSize = min(768, max(1, bytes.count))
        let stride = max(1, viewportSize / 3)
        var checksum: UInt64 = 0
        var offset = 0

        while offset < bytes.count {
            let end = min(bytes.count, offset + viewportSize)
            for byte in bytes[offset..<end] {
                checksum = (checksum &* 1099511628211) ^ UInt64(byte)
            }

            offset += stride
        }

        return checksum
    }

    private static func syntheticPNGData(width: Int, height: Int, seed: UInt8) throws -> Data {
        let bytesPerPixel = 4
        let bytesPerRow = width * bytesPerPixel
        var pixels = [UInt8](repeating: 0, count: width * height * bytesPerPixel)

        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * bytesPerRow) + (x * bytesPerPixel)
                pixels[offset] = UInt8(truncatingIfNeeded: x) &+ seed
                pixels[offset + 1] = UInt8(truncatingIfNeeded: y * 2) &+ seed
                pixels[offset + 2] = UInt8(truncatingIfNeeded: x + y) &+ seed
                pixels[offset + 3] = 255
            }
        }

        let pixelData = Data(pixels)
        guard let provider = CGDataProvider(data: pixelData as CFData),
              let image = CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: bytesPerRow,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
              ) else {
            throw BattLensError.message("Failed to create generated browser-media image.")
        }

        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw BattLensError.message("Failed to create image encoder.")
        }

        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw BattLensError.message("Failed to encode generated browser-media image.")
        }

        return output as Data
    }

    private static func transformedImage(from image: CGImage) throws -> CGImage {
        let width = 96
        let height = 96
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw BattLensError.message("Failed to create image transform context.")
        }

        context.translateBy(x: CGFloat(width), y: 0)
        context.scaleBy(x: -1, y: 1)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        guard let transformed = context.makeImage() else {
            throw BattLensError.message("Failed to transform generated browser-media image.")
        }

        return transformed
    }

    private static func cachedNetworkResponse(index: Int, size: Int) -> Data {
        let header = """
        HTTP/1.1 200 OK
        Content-Type: application/json
        X-BattLens-Cache-Key: browser-media-\(index)

        {"index":\(index),"items":[
        """
        let footer = "]}"
        var payload = Data(header.utf8)
        var itemIndex = 0

        while payload.count + footer.utf8.count < size {
            let item = "{\"id\":\(itemIndex),\"title\":\"\(wordBank[(index + itemIndex) % wordBank.count])\",\"weight\":\((index + 1) * (itemIndex + 3))},"
            payload.append(Data(item.utf8))
            itemIndex += 1
        }

        payload.append(Data(footer.utf8))
        return payload
    }

    private static func syntheticSentence(recordIndex: Int) -> String {
        let rotatedWords = wordBank.indices.map { offset in
            wordBank[(recordIndex + offset) % wordBank.count]
        }

        return rotatedWords.joined(separator: " ")
    }

    private static let wordBank = [
        "battery",
        "window",
        "document",
        "message",
        "calendar",
        "search",
        "compile",
        "preview",
        "cursor",
        "render",
        "index",
        "notebook"
    ]
}

private struct SyntheticJSONRecord: Codable, Equatable {
    let id: Int
    let name: String
    let tags: [String]
    let weight: Double
}
