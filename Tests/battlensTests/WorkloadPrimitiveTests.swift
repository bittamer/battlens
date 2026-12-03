import Foundation
import Testing
@testable import battlens

@Test
func workloadPrimitiveTempDirectoryCanBePreparedAndCleaned() throws {
    let tempDirectory = primitiveTempDirectory()
    defer {
        try? FileManager.default.removeItem(at: tempDirectory.deletingLastPathComponent())
    }

    try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true, attributes: nil)
    try Data("stale".utf8).write(to: tempDirectory.appendingPathComponent("stale.txt"))

    try WorkloadPrimitives.prepareTempDirectory(tempDirectory)

    #expect(FileManager.default.fileExists(atPath: tempDirectory.path))
    #expect(try FileManager.default.contentsOfDirectory(atPath: tempDirectory.path).isEmpty)

    try WorkloadPrimitives.cleanupTempDirectory(tempDirectory)

    #expect(!FileManager.default.fileExists(atPath: tempDirectory.path))
}

@Test
func workloadPrimitivesExecuteShortBoundedPhases() throws {
    let tempDirectory = primitiveTempDirectory()
    defer {
        try? FileManager.default.removeItem(at: tempDirectory.deletingLastPathComponent())
    }

    try WorkloadPrimitives.prepareTempDirectory(tempDirectory)

    let idle = try WorkloadPrimitives.execute(
        WorkloadPhase(label: "Idle", kind: .idle, duration: 0.01),
        tempDirectory: tempDirectory,
        activeProcessorCount: 1
    )
    #expect(idle.phaseKind == .idle)
    #expect(idle.recordsProcessed == 0)

    let cpu = try WorkloadPrimitives.execute(
        WorkloadPhase(label: "CPU", kind: .cpuBurst, duration: 0.01, intensity: 0.5, workerCount: 1),
        tempDirectory: tempDirectory,
        activeProcessorCount: 1
    )
    #expect(cpu.phaseKind == .cpuBurst)
    #expect(cpu.checksum != 0)
    #expect(cpu.recordsProcessed > 0)

    let text = try WorkloadPrimitives.execute(
        WorkloadPhase(label: "Text", kind: .textProcessing, duration: 0.01, recordCount: 4),
        tempDirectory: tempDirectory,
        activeProcessorCount: 1
    )
    #expect(text.phaseKind == .textProcessing)
    #expect(text.recordsProcessed >= 48)
    #expect(text.checksum != 0)

    let json = try WorkloadPrimitives.execute(
        WorkloadPhase(label: "JSON", kind: .jsonParsing, duration: 0.01, recordCount: 4),
        tempDirectory: tempDirectory,
        activeProcessorCount: 1
    )
    #expect(json.phaseKind == .jsonParsing)
    #expect(json.recordsProcessed >= 4)
    #expect(json.bytesRead > 0)
    #expect(json.bytesWritten > 0)

    let html = try WorkloadPrimitives.execute(
        WorkloadPhase(label: "HTML", kind: .htmlProcessing, duration: 0.01, recordCount: 2),
        tempDirectory: tempDirectory,
        activeProcessorCount: 1
    )
    #expect(html.phaseKind == .htmlProcessing)
    #expect(html.recordsProcessed > 0)
    #expect(html.bytesRead > 0)

    // The Linux image step is a stub until the portable image work lands.
    // Re-enable this block on Linux then.
    #if !os(Linux)
    let image = try WorkloadPrimitives.execute(
        WorkloadPhase(label: "Image", kind: .imageProcessing, duration: 0.01, recordCount: 1),
        tempDirectory: tempDirectory,
        activeProcessorCount: 1
    )
    #expect(image.phaseKind == .imageProcessing)
    #expect(image.recordsProcessed > 0)
    #expect(image.bytesRead > 0)
    #expect(image.bytesWritten > 0)
    #endif

    let memory = try WorkloadPrimitives.execute(
        WorkloadPhase(label: "Memory", kind: .memoryTouch, duration: 0.01, megabytes: 1),
        tempDirectory: tempDirectory,
        activeProcessorCount: 1
    )
    #expect(memory.phaseKind == .memoryTouch)
    #expect(memory.bytesAllocated == 1_024 * 1_024)
    #expect(memory.recordsProcessed > 0)

    let fileIO = try WorkloadPrimitives.execute(
        WorkloadPhase(label: "File I/O", kind: .fileIO, duration: 0.01, megabytes: 1),
        tempDirectory: tempDirectory,
        activeProcessorCount: 1
    )
    #expect(fileIO.phaseKind == .fileIO)
    #expect(fileIO.bytesWritten == 1_024 * 1_024)
    #expect(fileIO.bytesRead >= 1_024 * 1_024)
    #expect(fileIO.recordsProcessed == 1)
    #expect(try FileManager.default.contentsOfDirectory(atPath: tempDirectory.path).isEmpty)
}

@Test
func cachedNetworkPrimitiveCreatesAndReadsCacheFiles() throws {
    let tempDirectory = primitiveTempDirectory()
    let cacheDirectory = tempDirectory.deletingLastPathComponent().appendingPathComponent("workload-cache", isDirectory: true)
    defer {
        try? FileManager.default.removeItem(at: tempDirectory.deletingLastPathComponent())
    }

    try WorkloadPrimitives.prepareTempDirectory(tempDirectory)

    let first = try WorkloadPrimitives.execute(
        WorkloadPhase(label: "Cached Network", kind: .cachedNetwork, duration: 0.01, megabytes: 1, recordCount: 2),
        tempDirectory: tempDirectory,
        cacheDirectory: cacheDirectory,
        activeProcessorCount: 1
    )
    let second = try WorkloadPrimitives.execute(
        WorkloadPhase(label: "Cached Network", kind: .cachedNetwork, duration: 0.01, megabytes: 1, recordCount: 2),
        tempDirectory: tempDirectory,
        cacheDirectory: cacheDirectory,
        activeProcessorCount: 1
    )

    #expect(first.phaseKind == .cachedNetwork)
    #expect(first.bytesRead > 0)
    #expect(first.bytesWritten > 0)
    #expect(first.networkFailures == 0)
    #expect(second.bytesRead > 0)
    #expect(second.bytesWritten == 0)
    #expect(second.networkFailures == 0)
    #expect(try FileManager.default.contentsOfDirectory(atPath: cacheDirectory.path).count == 2)
}

@Test
func workloadStopTokenLetsIdlePhaseExitEarly() throws {
    let tempDirectory = primitiveTempDirectory()
    defer {
        try? FileManager.default.removeItem(at: tempDirectory.deletingLastPathComponent())
    }

    let stopToken = WorkloadStopToken()
    stopToken.requestStop()

    let result = try WorkloadPrimitives.execute(
        WorkloadPhase(label: "Idle", kind: .idle, duration: 30),
        tempDirectory: tempDirectory,
        activeProcessorCount: 1,
        stopToken: stopToken
    )

    #expect(result.elapsedDuration < 1)
}

private func primitiveTempDirectory() -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("battlens-workload-primitives-\(UUID().uuidString)", isDirectory: true)
        .appendingPathComponent("workload-temp", isDirectory: true)
}
