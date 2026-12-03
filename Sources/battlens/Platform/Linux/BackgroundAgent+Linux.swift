#if os(Linux)
import Foundation

/// Placeholder until the systemd user service installer lands.
enum BackgroundAgent {
    static func install(store: BattLensStore, executablePath: String, interval: Int) throws {
        throw BattLensError.message("Not implemented on Linux yet.")
    }

    static func uninstall() throws {
        throw BattLensError.message("Not implemented on Linux yet.")
    }

    static func displayPath() throws -> String {
        throw BattLensError.message("Not implemented on Linux yet.")
    }
}
#endif
