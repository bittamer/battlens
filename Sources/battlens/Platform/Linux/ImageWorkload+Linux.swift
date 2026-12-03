#if os(Linux)
import Foundation

/// Placeholder for the per-image step of the browser-media image phase.
/// The pure Swift implementation replaces these bodies. The contract
/// matches the macOS version:
///
/// - `prepare(count:)` returns the encoded images. `bytesRead` counts
///   their size.
/// - `process(_:)` decodes, mirrors, and scales one image and returns the
///   output size. `bytesWritten` counts width * height * 4.
enum ImageWorkload {
    static func prepare(count imageCount: Int) throws -> [Data] {
        throw BattLensError.message("Not implemented on Linux yet.")
    }

    static func process(_ data: Data) throws -> (width: Int, height: Int) {
        throw BattLensError.message("Not implemented on Linux yet.")
    }
}
#endif
