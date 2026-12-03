import Foundation

/// Per-platform names and paths.
enum PlatformInfo {
    #if os(macOS)
    static let osName = "macOS"
    static let computerNoun = "Mac"
    static let agentNoun = "launch agent"
    /// Agent name where space is tight: dashboard key hints and status lines.
    static let shortAgentNoun = "launch agent"
    static let shortAgentTitle = "Launch agent"
    static let installAgentHelp = "Install a per-user launchd agent"
    static let uninstallAgentHelp = "Remove the launchd agent"
    /// Extra lines for the help text's Environment section.
    static let extraEnvironmentHelp: [String] = []
    #else
    static let osName = "Linux"
    static let computerNoun = "laptop"
    static let agentNoun = "systemd user service"
    static let shortAgentNoun = "service"
    static let shortAgentTitle = "Service"
    static let installAgentHelp = "Install a systemd user service"
    static let uninstallAgentHelp = "Remove the systemd user service"
    static let extraEnvironmentHelp = [
        "BATTLENS_POWER_SUPPLY_DIR Read batteries from this directory instead of /sys/class/power_supply",
        "BATTLENS_DEBUG            Log power, sleep, and uevent diagnostics to stderr",
    ]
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

    /// Makes `path` absolute against `directory`, which defaults to the
    /// current directory. Absolute paths come back unchanged. launchd and
    /// systemd both need an absolute executable path.
    static func absolutePath(_ path: String, relativeTo directory: String = FileManager.default.currentDirectoryPath) -> String {
        if path.hasPrefix("/") {
            return path
        }

        return URL(fileURLWithPath: directory, isDirectory: true)
            .appendingPathComponent(path)
            .standardized
            .path
    }

    /// Quotes `value` for a POSIX shell when it holds anything beyond
    /// letters, digits, and `/._+-`, so printed commands can be pasted.
    static func shellQuoted(_ value: String) -> String {
        let safe = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789/._+-")
        if !value.isEmpty, value.allSatisfy({ safe.contains($0) }) {
            return value
        }

        return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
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
