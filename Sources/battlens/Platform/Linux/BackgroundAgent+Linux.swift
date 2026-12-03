#if os(Linux)
import Foundation

/// Installs `battlens track` as a systemd user service.
///
/// The unit lives in `~/.config/systemd/user/` and needs no root. Output goes
/// to journald: `journalctl --user -u battlens`.
enum BackgroundAgent {
    static func install(store: BattLensStore, executablePath: String, interval: Int) throws {
        let unitPath = try displayPath()
        let unitURL = URL(fileURLWithPath: unitPath)
        let unit = try SystemdUserUnit.render(
            executablePath: executablePath,
            interval: interval,
            dataDirectory: dataDirectoryOverride(store: store)
        )

        try FileManager.default.createDirectory(
            at: unitURL.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: nil
        )
        try Data(unit.utf8).write(to: unitURL, options: .atomic)

        let finishByHand = """
            The unit file is at \(unitPath). To finish by hand, run:
              systemctl --user daemon-reload
              systemctl --user enable --now \(SystemdUserUnit.unitName)
            """
        try systemctl(["daemon-reload"], unitPath: unitPath, finishByHand: finishByHand)
        try systemctl(["enable", SystemdUserUnit.unitName], unitPath: unitPath, finishByHand: finishByHand)
        try systemctl(["restart", SystemdUserUnit.unitName], unitPath: unitPath, finishByHand: finishByHand)
    }

    static func uninstall() throws {
        let unitPath = try displayPath()
        guard FileManager.default.fileExists(atPath: unitPath) else {
            return
        }

        let finishByHand = """
            The unit file is at \(unitPath). To finish by hand, run:
              systemctl --user disable --now \(SystemdUserUnit.unitName)
              rm \(shellQuoted(unitPath))
              systemctl --user daemon-reload
            """
        try systemctl(["disable", "--now", SystemdUserUnit.unitName], unitPath: unitPath, finishByHand: finishByHand)
        // A unit that last exited with an error stays "failed" after it is
        // stopped. Clear that so `systemctl --user --failed` forgets it.
        // Fails harmlessly when the unit was not in the failed state.
        try? systemctl(["reset-failed", SystemdUserUnit.unitName], unitPath: unitPath, finishByHand: finishByHand)
        try FileManager.default.removeItem(atPath: unitPath)
        try systemctl(["daemon-reload"], unitPath: unitPath, finishByHand: finishByHand)
    }

    /// Throws only to match the macOS signature.
    static func displayPath() throws -> String {
        SystemdUserUnit.unitFilePath(
            environment: ProcessInfo.processInfo.environment,
            homeDirectory: NSHomeDirectory()
        )
    }

    /// Describes the user's lingering setting for `install-agent` to print.
    ///
    /// Read only. BattLens never changes lingering.
    static func lingerNote() -> String {
        let uid = String(getuid())
        let state: String
        if let result = try? run(executable: "loginctl", arguments: ["show-user", uid, "-p", "Linger"]),
           result.status == 0,
           let line = result.stdout.split(separator: "\n").first(where: { $0.hasPrefix("Linger=") }) {
            state = String(line.dropFirst("Linger=".count))
        } else {
            state = "unknown"
        }

        if state == "yes" {
            return "Lingering is on (Linger=yes), so the service starts at boot, before you log in."
        }

        return """
            Lingering is \(state == "no" ? "off (Linger=no)" : "unknown"), so the service starts at login and stops at logout.
            To start it at boot instead, run: loginctl enable-linger
            """
    }

    /// `BATTLENS_DATA_DIR` for the unit, matching the macOS plist: written only
    /// when the variable is set and not empty. The store's absolute path is
    /// used so a relative override still points at the same directory from the
    /// service, whose working directory is the home directory.
    private static func dataDirectoryOverride(store: BattLensStore) -> String? {
        guard let override = ProcessInfo.processInfo.environment["BATTLENS_DATA_DIR"], !override.isEmpty else {
            return nil
        }
        return store.rootURL.absoluteURL.standardized.path
    }

    private static func systemctl(_ arguments: [String], unitPath: String, finishByHand: String) throws {
        let command = "systemctl --user \(arguments.joined(separator: " "))"
        let result: CommandResult
        do {
            result = try run(executable: "systemctl", arguments: ["--user"] + arguments)
        } catch {
            throw BattLensError.message("Could not run \(command): \(error.localizedDescription)\n\(finishByHand)")
        }

        guard result.status != 0 else {
            return
        }

        let stderr = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        if userManagerUnreachable(stderr: stderr) {
            throw BattLensError.message(
                "Could not reach the systemd user manager (\(command) exited with status \(result.status): \(stderr)).\n\(finishByHand)"
            )
        }

        let detail = stderr.isEmpty ? "" : ": \(stderr)"
        throw BattLensError.message("\(command) failed with status \(result.status)\(detail)")
    }

    /// systemctl prints "Failed to connect to user scope bus ..." (systemd 254
    /// and later) or "Failed to connect to bus ..." (older) when there is no
    /// user manager or no `XDG_RUNTIME_DIR`.
    private static func userManagerUnreachable(stderr: String) -> Bool {
        stderr.contains("Failed to connect to") || stderr.contains("XDG_RUNTIME_DIR")
    }

    private struct CommandResult {
        let status: Int32
        let stdout: String
        let stderr: String
    }

    private static func run(executable name: String, arguments: [String]) throws -> CommandResult {
        guard let executableURL = resolveExecutable(name) else {
            throw BattLensError.message("\(name) was not found in /usr/bin or PATH")
        }

        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        try process.run()

        // Drain stderr on another thread while reading stdout here, so neither
        // pipe can fill up and block the child.
        let stderrBox = DataBox()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            stderrBox.data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        group.wait()
        process.waitUntilExit()

        return CommandResult(
            status: process.terminationStatus,
            stdout: String(decoding: stdoutData, as: UTF8.self),
            stderr: String(decoding: stderrBox.data, as: UTF8.self)
        )
    }

    private final class DataBox: @unchecked Sendable {
        var data = Data()
    }

    private static func resolveExecutable(_ name: String) -> URL? {
        let fileManager = FileManager.default
        let preferred = "/usr/bin/\(name)"
        if fileManager.isExecutableFile(atPath: preferred) {
            return URL(fileURLWithPath: preferred)
        }

        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        for directory in path.split(separator: ":") where directory.hasPrefix("/") {
            let candidate = URL(fileURLWithPath: String(directory), isDirectory: true).appendingPathComponent(name)
            if fileManager.isExecutableFile(atPath: candidate.path) {
                return candidate
            }
        }

        return nil
    }

    private static func shellQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
#endif
