import Foundation

/// Renders the systemd user unit that runs `battlens track` in the background.
///
/// Pure and unguarded so its tests run on macOS too. `BackgroundAgent+Linux`
/// does the file and `systemctl` work.
enum SystemdUserUnit {
    static let unitName = "battlens.service"

    /// Exit status `main.swift` uses for "already tracking". The unit lists it
    /// in `RestartPreventExitStatus=` so systemd stops relaunching while a
    /// foreground tracker owns the data directory.
    static let alreadyTrackingExitStatus: Int32 = 3

    /// Returns the unit file text.
    ///
    /// Throws if systemd would refuse the paths: control characters anywhere
    /// (a newline would also split the setting), and `"`, `\` or `'` in the
    /// program path. systemd rejects those three in a program path even when
    /// escaped ("Executable path contains special characters", systemd 262).
    static func render(executablePath: String, interval: Int, dataDirectory: String?) throws -> String {
        try rejectControlCharacters(executablePath, name: "Executable path")
        if executablePath.contains(where: { $0 == "\"" || $0 == "\\" || $0 == "'" }) {
            throw BattLensError.message(
                "systemd does not accept \", \\ or ' in a service's program path: \(executablePath). " +
                "Copy battlens somewhere without them, for example ~/.local/bin/battlens, and install from there."
            )
        }

        var service = [
            "Type=simple",
            "ExecStart=\(quotedExecutable(executablePath)) track --interval \(interval)",
        ]

        if let dataDirectory {
            try rejectControlCharacters(dataDirectory, name: "Data directory")
            service.append("Environment=\(quotedAssignment(name: "BATTLENS_DATA_DIR", value: dataDirectory))")
        }

        service += [
            "Restart=always",
            "RestartSec=10",
            "RestartPreventExitStatus=\(alreadyTrackingExitStatus)",
        ]

        let lines = [
            "[Unit]",
            "Description=BattLens battery and awake-time tracker",
            "",
            "[Service]",
        ] + service + [
            "",
            "[Install]",
            "WantedBy=default.target",
        ]

        return lines.joined(separator: "\n") + "\n"
    }

    /// Where the unit file goes.
    ///
    /// `$XDG_CONFIG_HOME/systemd/user/battlens.service` when `XDG_CONFIG_HOME`
    /// is absolute, else `<home>/.config/systemd/user/battlens.service`. The
    /// XDG spec says to ignore relative values, and an empty value counts as
    /// unset.
    static func unitFilePath(environment: [String: String], homeDirectory: String) -> String {
        let configHome: URL
        if let value = environment["XDG_CONFIG_HOME"], value.hasPrefix("/") {
            configHome = URL(fileURLWithPath: value, isDirectory: true)
        } else {
            configHome = URL(fileURLWithPath: homeDirectory, isDirectory: true)
                .appendingPathComponent(".config", isDirectory: true)
        }

        return configHome
            .appendingPathComponent("systemd", isDirectory: true)
            .appendingPathComponent("user", isDirectory: true)
            .appendingPathComponent(unitName)
            .path
    }

    /// The program path for `ExecStart=`, in double quotes, with `%` doubled
    /// for specifier expansion (systemd.unit(5)).
    ///
    /// `render` has already rejected `"` and `\`, so nothing else needs
    /// escaping for systemd.syntax(7) quoting. `$` stays as it is:
    /// systemd.service(5) says the program to execute may not be a variable,
    /// and systemd never expands variables in it. Tested on systemd 262, a
    /// `$$` there stays `$$` and the exec fails with status 203/EXEC.
    static func quotedExecutable(_ path: String) -> String {
        "\"" + path.replacingOccurrences(of: "%", with: "%%") + "\""
    }

    /// One `Environment=` assignment, quoted as a whole.
    ///
    /// `$` has no meaning in `Environment=` (systemd.exec(5)), so only quoting
    /// and specifier escapes apply.
    static func quotedAssignment(name: String, value: String) -> String {
        var escaped = ""
        for character in "\(name)=\(value)" {
            switch character {
            case "\\": escaped += "\\\\"
            case "\"": escaped += "\\\""
            case "%": escaped += "%%"
            default: escaped.append(character)
            }
        }
        return "\"\(escaped)\""
    }

    private static func rejectControlCharacters(_ value: String, name: String) throws {
        if value.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) {
            throw BattLensError.message("\(name) contains a control character, which systemd cannot accept: \(value.debugDescription)")
        }
    }
}
