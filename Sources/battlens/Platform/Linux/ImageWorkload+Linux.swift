#if os(Linux)
import Foundation

/// The per-image step of the browser-media image phase, using the pure
/// Swift code in `PortableImageWorkload`. The contract matches the macOS
/// version:
///
/// - `prepare(count:)` returns the encoded images. `bytesRead` counts
///   their size.
/// - `process(_:)` decodes, mirrors, and scales one image and returns the
///   output size. `bytesWritten` counts width * height * 4.
enum ImageWorkload {
    static func prepare(count imageCount: Int) throws -> [Data] {
        PortableImageWorkload.prepare(count: imageCount)
    }

    static func process(_ data: Data) throws -> (width: Int, height: Int) {
        try PortableImageWorkload.process(data)
    }
}
#endif
