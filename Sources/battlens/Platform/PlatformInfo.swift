import Foundation

/// Per-platform names and paths.
enum PlatformInfo {
    #if os(macOS)
    static let osName = "macOS"
    static let computerNoun = "Mac"
    static let agentNoun = "launch agent"
    #else
    static let osName = "Linux"
    static let computerNoun = "laptop"
    static let agentNoun = "systemd user service"
    #endif

    /// Absolute path of the running binary, used as the default for
    /// `install-agent`.
    ///
    /// On Linux this reads the `/proc/self/exe` link, which always names the
    /// real file regardless of how the binary was started. Returns nil on
    /// macOS, and on Linux if `/proc` is unavailable, so callers keep their
    /// `CommandLine.arguments[0]` fallback.
    static func runningExecutablePath() -> String? {
        #if os(Linux)
        return try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/exe")
        #else
        return nil
        #endif
    }

    /// Resolves the Linux data directory following the XDG Base Directory spec.
    ///
    /// 1. `BATTLENS_DATA_DIR`, if set and not empty.
    /// 2. `$XDG_DATA_HOME/battlens`, if `XDG_DATA_HOME` is an absolute path.
    ///    The spec says to ignore relative values.
    /// 3. `<home>/.local/share/battlens`.
    ///
    /// Pure so tests can cover every branch on any platform.
    static func linuxDataDirectoryPath(environment: [String: String], homeDirectory: String) -> String {
        if let override = environment["BATTLENS_DATA_DIR"], !override.isEmpty {
            return override
        }

        if let dataHome = environment["XDG_DATA_HOME"], dataHome.hasPrefix("/") {
            return URL(fileURLWithPath: dataHome, isDirectory: true)
                .appendingPathComponent("battlens", isDirectory: true)
                .path
        }

        return URL(fileURLWithPath: homeDirectory, isDirectory: true)
            .appendingPathComponent(".local", isDirectory: true)
            .appendingPathComponent("share", isDirectory: true)
            .appendingPathComponent("battlens", isDirectory: true)
            .path
    }
}
