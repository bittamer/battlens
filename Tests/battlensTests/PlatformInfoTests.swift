import Testing
@testable import battlens

private let home = "/home/tester"

@Test
func linuxDataDirectoryPrefersBattLensOverride() {
    let path = PlatformInfo.linuxDataDirectoryPath(
        environment: ["BATTLENS_DATA_DIR": "/tmp/battlens-data", "XDG_DATA_HOME": "/srv/data"],
        homeDirectory: home
    )
    #expect(path == "/tmp/battlens-data")
}

@Test
func linuxDataDirectoryIgnoresEmptyOverride() {
    let path = PlatformInfo.linuxDataDirectoryPath(
        environment: ["BATTLENS_DATA_DIR": "", "XDG_DATA_HOME": "/srv/data"],
        homeDirectory: home
    )
    #expect(path == "/srv/data/battlens")
}

@Test
func linuxDataDirectoryUsesAbsoluteXDGDataHome() {
    let path = PlatformInfo.linuxDataDirectoryPath(
        environment: ["XDG_DATA_HOME": "/srv/data/"],
        homeDirectory: home
    )
    #expect(path == "/srv/data/battlens")
}

@Test(arguments: ["relative/data", "./data", "~/data", ""])
func linuxDataDirectoryIgnoresNonAbsoluteXDGDataHome(_ dataHome: String) {
    let path = PlatformInfo.linuxDataDirectoryPath(
        environment: ["XDG_DATA_HOME": dataHome],
        homeDirectory: home
    )
    #expect(path == "/home/tester/.local/share/battlens")
}

@Test
func linuxDataDirectoryFallsBackToLocalShare() {
    let path = PlatformInfo.linuxDataDirectoryPath(environment: [:], homeDirectory: home)
    #expect(path == "/home/tester/.local/share/battlens")
}
