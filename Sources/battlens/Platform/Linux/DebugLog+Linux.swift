#if os(Linux)
import Foundation

/// Diagnostics for the Linux observers, written to stderr only when
/// `BATTLENS_DEBUG` is set and not empty.
enum DebugLog {
    static let variable = "BATTLENS_DEBUG"

    static let isEnabled: Bool = {
        guard let value = ProcessInfo.processInfo.environment[variable] else {
            return false
        }
        return !value.isEmpty
    }()

    static func log(_ message: @autoclosure () -> String) {
        guard isEnabled else {
            return
        }
        Console.error("[\(Formatters.timestamp.string(from: Date()))] debug: \(message())")
    }
}
#endif
