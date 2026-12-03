import Foundation

/// Writes diagnostics to standard error.
///
/// Swift 6 rejects any use of glibc's mutable `stderr` global as not
/// concurrency-safe (swiftlang/swift#75601), so code writes through
/// `FileHandle` instead of `fputs(_:stderr)`.
enum Console {
    static func error(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }
}
