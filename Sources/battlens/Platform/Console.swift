import Foundation

/// Writes progress lines to standard output and diagnostics to standard
/// error.
///
/// Swift 6 rejects any use of glibc's mutable `stderr` global as not
/// concurrency-safe (swiftlang/swift#75601), so code writes through
/// `FileHandle` instead of `fputs(_:stderr)`.
enum Console {
    /// Writes one line to standard output straight away.
    ///
    /// `print` goes through stdio, which buffers whole blocks when stdout is
    /// a pipe or journald, so a tracker running as a service would show
    /// nothing until it exits. `FileHandle.write` is a direct `write(2)`.
    /// Do not mix this with `print` in one command, or lines can come out
    /// of order when stdout is a pipe.
    static func info(_ message: String) {
        FileHandle.standardOutput.write(Data((message + "\n").utf8))
    }

    static func error(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }
}
