import Testing
@testable import battlens

private func execStartLine(_ unit: String) -> String? {
    unit.split(separator: "\n").first { $0.hasPrefix("ExecStart=") }.map(String.init)
}

private func environmentLine(_ unit: String) -> String? {
    unit.split(separator: "\n").first { $0.hasPrefix("Environment=") }.map(String.init)
}

@Test
func unitRendersPlainPathWithoutDataDirectory() throws {
    let unit = try SystemdUserUnit.render(
        executablePath: "/home/hubbi/.local/bin/battlens",
        interval: 300,
        dataDirectory: nil
    )
    #expect(unit == """
        [Unit]
        Description=BattLens battery and awake-time tracker

        [Service]
        Type=simple
        ExecStart="/home/hubbi/.local/bin/battlens" track --interval 300
        Restart=always
        RestartSec=10
        RestartPreventExitStatus=3

        [Install]
        WantedBy=default.target

        """)
}

@Test
func unitWritesDataDirectoryWhenGiven() throws {
    let unit = try SystemdUserUnit.render(
        executablePath: "/usr/local/bin/battlens",
        interval: 60,
        dataDirectory: "/tmp/battlens-data"
    )
    #expect(execStartLine(unit) == #"ExecStart="/usr/local/bin/battlens" track --interval 60"#)
    #expect(environmentLine(unit) == #"Environment="BATTLENS_DATA_DIR=/tmp/battlens-data""#)
}

@Test
func unitOmitsEnvironmentWithoutDataDirectory() throws {
    let unit = try SystemdUserUnit.render(executablePath: "/bin/battlens", interval: 300, dataDirectory: nil)
    #expect(environmentLine(unit) == nil)
}

@Test
func unitQuotesPathWithSpaces() throws {
    let unit = try SystemdUserUnit.render(
        executablePath: "/home/me/My Tools/battlens",
        interval: 300,
        dataDirectory: nil
    )
    #expect(execStartLine(unit) == #"ExecStart="/home/me/My Tools/battlens" track --interval 300"#)
}

@Test
func unitDoublesPercentInPath() throws {
    let unit = try SystemdUserUnit.render(executablePath: "/opt/100%/battlens", interval: 300, dataDirectory: nil)
    #expect(execStartLine(unit) == #"ExecStart="/opt/100%%/battlens" track --interval 300"#)
}

@Test
func unitKeepsDollarInPathLiteral() throws {
    // systemd never expands variables in the program path, so `$$` there
    // would stay `$$` and the exec would fail.
    let unit = try SystemdUserUnit.render(executablePath: "/opt/$HOME/battlens", interval: 300, dataDirectory: nil)
    #expect(execStartLine(unit) == #"ExecStart="/opt/$HOME/battlens" track --interval 300"#)
}

@Test
func unitRejectsQuoteBackslashAndApostropheInPath() {
    // systemd refuses these in a program path even when escaped.
    for path in [#"/opt/a"b/battlens"#, #"/opt/a\b/battlens"#, "/opt/it's/battlens"] {
        #expect(throws: BattLensError.self) {
            try SystemdUserUnit.render(executablePath: path, interval: 300, dataDirectory: nil)
        }
    }
}

@Test
func unitQuotesDataDirectoryWithSpaces() throws {
    let unit = try SystemdUserUnit.render(
        executablePath: "/bin/battlens",
        interval: 300,
        dataDirectory: "/home/me/Battery Data"
    )
    #expect(environmentLine(unit) == #"Environment="BATTLENS_DATA_DIR=/home/me/Battery Data""#)
}

@Test
func unitEscapesDataDirectorySpecialCharacters() throws {
    let unit = try SystemdUserUnit.render(
        executablePath: "/bin/battlens",
        interval: 300,
        dataDirectory: #"/data/50%/"q"/b\s/it's/$HOME"#
    )
    // `$` has no meaning in Environment=, so it stays single.
    #expect(environmentLine(unit) == #"Environment="BATTLENS_DATA_DIR=/data/50%%/\"q\"/b\\s/it's/$HOME""#)
}

@Test
func unitRejectsControlCharacters() {
    #expect(throws: BattLensError.self) {
        try SystemdUserUnit.render(executablePath: "/bin/batt\nlens", interval: 300, dataDirectory: nil)
    }
    #expect(throws: BattLensError.self) {
        try SystemdUserUnit.render(executablePath: "/bin/battlens", interval: 300, dataDirectory: "/tmp/a\tb")
    }
}

@Test
func unitPathUsesAbsoluteXDGConfigHome() {
    let path = SystemdUserUnit.unitFilePath(environment: ["XDG_CONFIG_HOME": "/srv/config"], homeDirectory: "/home/tester")
    #expect(path == "/srv/config/systemd/user/battlens.service")
}

@Test
func unitPathIgnoresRelativeXDGConfigHome() {
    let path = SystemdUserUnit.unitFilePath(environment: ["XDG_CONFIG_HOME": "config"], homeDirectory: "/home/tester")
    #expect(path == "/home/tester/.config/systemd/user/battlens.service")
}

@Test
func unitPathFallsBackToHomeWhenXDGConfigHomeEmptyOrUnset() {
    let empty = SystemdUserUnit.unitFilePath(environment: ["XDG_CONFIG_HOME": ""], homeDirectory: "/home/tester")
    let unset = SystemdUserUnit.unitFilePath(environment: [:], homeDirectory: "/home/tester")
    #expect(empty == "/home/tester/.config/systemd/user/battlens.service")
    #expect(unset == "/home/tester/.config/systemd/user/battlens.service")
}
