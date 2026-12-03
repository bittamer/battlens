import Foundation

/// The browser-media image step in plain Swift, used on Linux.
///
/// The macOS version decodes a PNG with ImageIO and draws it mirrored and
/// scaled with CoreGraphics. This file does the same shape of work without
/// a codec library:
///
/// 1. Generate the RGBA gradient the macOS code generates.
/// 2. Encode it once with PNG's Sub filter on every row. That is the "file".
/// 3. On every call, reverse the filter, mirror horizontally, and scale to
///    96 by 96 with bilinear sampling into a new buffer.
/// 4. Fold the output into a checksum.
///
/// The encoded layout is a 12-byte header (magic `BLSF`, then width and
/// height as big-endian `UInt32`), followed by one scanline per row. Each
/// scanline is a filter type byte and `width * 4` filtered bytes, exactly
/// as in a PNG's uncompressed image data. Filter type 0 (None) is accepted
/// too, any other type is rejected.
///
/// No `#if` guard, so the tests run on macOS as well.
enum PortableImageWorkload {
    static let sourceWidth = 160
    static let sourceHeight = 96
    static let outputWidth = 96
    static let outputHeight = 96
    static let bytesPerPixel = 4

    /// Upper bound on either dimension when decoding, so a corrupt header
    /// cannot ask for a huge allocation or overflow the size arithmetic.
    static let maximumDimension = 16_384

    private static let magic: [UInt8] = Array("BLSF".utf8)
    private static let headerSize = 12
    private static let filterNone: UInt8 = 0
    private static let filterSub: UInt8 = 1

    struct Image: Equatable {
        let width: Int
        let height: Int
        /// RGBA, row by row, no padding.
        let pixels: [UInt8]
    }

    struct Output: Equatable {
        let image: Image
        let checksum: UInt64
    }

    // MARK: ImageWorkload contract

    static func prepare(count imageCount: Int) -> [Data] {
        (0..<max(imageCount, 0)).map { index in
            encode(syntheticImage(seed: UInt8(truncatingIfNeeded: index * 31)))
        }
    }

    /// Decodes, mirrors, and scales one image, records the output checksum
    /// in `outputDigest`, and returns the output size.
    static func process(_ data: Data) throws -> (width: Int, height: Int) {
        let output = try transform(data)
        digest.fold(output.checksum)
        return (width: output.image.width, height: output.image.height)
    }

    /// Wrapping sum of every output checksum `process` produced. Storing the
    /// checksum somewhere observable keeps the optimizer from discarding
    /// the transform whose result the caller only reads the size of.
    static var outputDigest: UInt64 {
        digest.value
    }

    private static let digest = DigestSink()

    // MARK: Steps

    /// The same gradient as the macOS `syntheticPNGData`.
    static func syntheticImage(width: Int = sourceWidth, height: Int = sourceHeight, seed: UInt8) -> Image {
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

        return Image(width: width, height: height, pixels: pixels)
    }

    /// Applies the Sub filter to every row: each byte minus the byte one
    /// pixel to its left, modulo 256.
    static func encode(_ image: Image) -> Data {
        let bytesPerRow = image.width * bytesPerPixel
        var bytes: [UInt8] = []
        bytes.reserveCapacity(headerSize + image.height * (bytesPerRow + 1))
        bytes.append(contentsOf: magic)
        appendBigEndian(UInt32(image.width), to: &bytes)
        appendBigEndian(UInt32(image.height), to: &bytes)

        for y in 0..<image.height {
            let rowStart = y * bytesPerRow
            bytes.append(filterSub)
            for index in 0..<bytesPerRow {
                let left = index >= bytesPerPixel ? image.pixels[rowStart + index - bytesPerPixel] : 0
                bytes.append(image.pixels[rowStart + index] &- left)
            }
        }

        return Data(bytes)
    }

    /// Reverses the per-row filter and returns the pixels.
    static func decode(_ data: Data) throws -> Image {
        guard data.count >= headerSize else {
            throw malformed("is shorter than its header")
        }

        return try data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) -> Image in
            let bytes = buffer.bindMemory(to: UInt8.self)
            guard Array(bytes[0..<4]) == magic else {
                throw malformed("has the wrong signature")
            }

            let width = Int(readBigEndian(bytes, at: 4))
            let height = Int(readBigEndian(bytes, at: 8))
            guard (1...maximumDimension).contains(width), (1...maximumDimension).contains(height) else {
                throw malformed("has an invalid size \(width)x\(height)")
            }

            let bytesPerRow = width * bytesPerPixel
            guard bytes.count == headerSize + height * (bytesPerRow + 1) else {
                throw malformed("has \(bytes.count) bytes, expected \(headerSize + height * (bytesPerRow + 1))")
            }

            var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
            try pixels.withUnsafeMutableBufferPointer { output in
                for y in 0..<height {
                    let scanline = headerSize + y * (bytesPerRow + 1)
                    let filter = bytes[scanline]
                    let input = scanline + 1
                    let rowStart = y * bytesPerRow

                    switch filter {
                    case filterNone:
                        for index in 0..<bytesPerRow {
                            output[rowStart + index] = bytes[input + index]
                        }
                    case filterSub:
                        for index in 0..<bytesPerRow {
                            let left = index >= bytesPerPixel ? output[rowStart + index - bytesPerPixel] : 0
                            output[rowStart + index] = bytes[input + index] &+ left
                        }
                    default:
                        throw malformed("uses unsupported filter type \(filter) on row \(y)")
                    }
                }
            }

            return Image(width: width, height: height, pixels: pixels)
        }
    }

    /// Decodes `data`, mirrors it horizontally, and scales it to the given
    /// size with bilinear sampling into a new buffer. Scaling to the source
    /// size samples every pixel exactly, which gives a plain mirror.
    static func transform(
        _ data: Data,
        width targetWidth: Int = outputWidth,
        height targetHeight: Int = outputHeight
    ) throws -> Output {
        guard (1...maximumDimension).contains(targetWidth), (1...maximumDimension).contains(targetHeight) else {
            throw BattLensError.message("Invalid image output size \(targetWidth)x\(targetHeight).")
        }

        let source = try decode(data)
        let mirrored = mirror(source)
        let scaled = scale(mirrored, width: targetWidth, height: targetHeight)
        return Output(image: scaled, checksum: checksum(scaled.pixels))
    }

    static func mirror(_ image: Image) -> Image {
        let bytesPerRow = image.width * bytesPerPixel
        var pixels = [UInt8](repeating: 0, count: image.pixels.count)

        for y in 0..<image.height {
            let rowStart = y * bytesPerRow
            for x in 0..<image.width {
                let from = rowStart + (image.width - 1 - x) * bytesPerPixel
                let to = rowStart + x * bytesPerPixel
                pixels[to] = image.pixels[from]
                pixels[to + 1] = image.pixels[from + 1]
                pixels[to + 2] = image.pixels[from + 2]
                pixels[to + 3] = image.pixels[from + 3]
            }
        }

        return Image(width: image.width, height: image.height, pixels: pixels)
    }

    /// Bilinear scaling with pixel centers aligned, the same mapping
    /// CoreGraphics uses when it draws an image into a rectangle.
    static func scale(_ image: Image, width targetWidth: Int, height targetHeight: Int) -> Image {
        let columns = samplePositions(source: image.width, target: targetWidth)
        let rows = samplePositions(source: image.height, target: targetHeight)
        let sourceRow = image.width * bytesPerPixel
        var pixels = [UInt8](repeating: 0, count: targetWidth * targetHeight * bytesPerPixel)

        for (y, row) in rows.enumerated() {
            let top = row.lower * sourceRow
            let bottom = row.upper * sourceRow
            for (x, column) in columns.enumerated() {
                let left = column.lower * bytesPerPixel
                let right = column.upper * bytesPerPixel
                let output = (y * targetWidth + x) * bytesPerPixel

                for channel in 0..<bytesPerPixel {
                    let topValue = Double(image.pixels[top + left + channel]) * (1 - column.fraction)
                        + Double(image.pixels[top + right + channel]) * column.fraction
                    let bottomValue = Double(image.pixels[bottom + left + channel]) * (1 - column.fraction)
                        + Double(image.pixels[bottom + right + channel]) * column.fraction
                    let value = topValue * (1 - row.fraction) + bottomValue * row.fraction
                    pixels[output + channel] = UInt8(min(255, max(0, value.rounded())))
                }
            }
        }

        return Image(width: targetWidth, height: targetHeight, pixels: pixels)
    }

    /// FNV-1a over the bytes.
    static func checksum(_ bytes: [UInt8]) -> UInt64 {
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in bytes {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return hash
    }

    // MARK: Helpers

    private struct SamplePosition {
        let lower: Int
        let upper: Int
        let fraction: Double
    }

    private static func samplePositions(source: Int, target: Int) -> [SamplePosition] {
        let ratio = Double(source) / Double(target)
        return (0..<target).map { index in
            let position = min(max((Double(index) + 0.5) * ratio - 0.5, 0), Double(source - 1))
            let lower = Int(position)
            return SamplePosition(
                lower: lower,
                upper: min(lower + 1, source - 1),
                fraction: position - Double(lower)
            )
        }
    }

    private static func appendBigEndian(_ value: UInt32, to bytes: inout [UInt8]) {
        bytes.append(UInt8(truncatingIfNeeded: value >> 24))
        bytes.append(UInt8(truncatingIfNeeded: value >> 16))
        bytes.append(UInt8(truncatingIfNeeded: value >> 8))
        bytes.append(UInt8(truncatingIfNeeded: value))
    }

    private static func readBigEndian(_ bytes: UnsafeBufferPointer<UInt8>, at offset: Int) -> UInt32 {
        (UInt32(bytes[offset]) << 24)
            | (UInt32(bytes[offset + 1]) << 16)
            | (UInt32(bytes[offset + 2]) << 8)
            | UInt32(bytes[offset + 3])
    }

    private static func malformed(_ reason: String) -> BattLensError {
        BattLensError.message("Generated browser-media image \(reason).")
    }
}

/// A lock-protected wrapping sum, shared by every caller of `process`.
private final class DigestSink: @unchecked Sendable {
    private let lock = NSLock()
    private var current: UInt64 = 0

    var value: UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    func fold(_ checksum: UInt64) {
        lock.lock()
        current &+= checksum
        lock.unlock()
    }
}
