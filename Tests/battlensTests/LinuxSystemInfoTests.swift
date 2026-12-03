import Foundation
import Testing
@testable import battlens

@Test
func osReleaseParserHandlesQuotesCommentsAndBlankLines() {
    let contents = """
    # Comment line
    NAME="Arch Linux"

    PRETTY_NAME='Omarchy 3.1'
    ID=arch
      VERSION_ID = 2026.12
    BUILD_ID="rolling \\"edge\\""
    ANSI_COLOR="38;2;23;147;209"
    not a field
    =no key
    """

    let fields = LinuxSystemInfo.parseOSRelease(contents)

    #expect(fields["NAME"] == "Arch Linux")
    #expect(fields["PRETTY_NAME"] == "Omarchy 3.1")
    #expect(fields["ID"] == "arch")
    #expect(fields["VERSION_ID"] == "2026.12")
    #expect(fields["BUILD_ID"] == "rolling \"edge\"")
    #expect(fields["ANSI_COLOR"] == "38;2;23;147;209")
    #expect(fields.count == 6)
}

@Test
func osNamePrefersPrettyNameThenNameThenLinux() {
    #expect(LinuxSystemInfo.osName(fromOSRelease: "NAME=Arch\nPRETTY_NAME=\"Arch Linux\"\n") == "Arch Linux")
    #expect(LinuxSystemInfo.osName(fromOSRelease: "NAME=\"Fedora Linux\"\nID=fedora\n") == "Fedora Linux")
    #expect(LinuxSystemInfo.osName(fromOSRelease: "PRETTY_NAME=\"\"\nNAME=Debian\n") == "Debian")
    #expect(LinuxSystemInfo.osName(fromOSRelease: "ID=custom\n") == "Linux")
    #expect(LinuxSystemInfo.osName(fromOSRelease: nil) == "Linux")
}

@Test
func osNameReadsFileAndFallsBackWhenMissing() throws {
    let root = try systemInfoTempDirectory()
    defer { try? FileManager.default.removeItem(at: root) }

    let path = root.appendingPathComponent("os-release").path
    try write("PRETTY_NAME=\"Omarchy\"\n", to: path)

    #expect(LinuxSystemInfo.osName(osReleasePath: path) == "Omarchy")
    #expect(LinuxSystemInfo.osName(osReleasePath: root.appendingPathComponent("missing").path) == "Linux")
}

@Test
func modelIdentifierJoinsVendorAndProductName() throws {
    let root = try systemInfoTempDirectory()
    defer { try? FileManager.default.removeItem(at: root) }

    #expect(LinuxSystemInfo.modelIdentifier(dmiRoot: root.path) == nil)

    try write("XPS 15 9520\n", to: root.appendingPathComponent("product_name").path)
    #expect(LinuxSystemInfo.modelIdentifier(dmiRoot: root.path) == "XPS 15 9520")

    try write("  Dell Inc.\n", to: root.appendingPathComponent("sys_vendor").path)
    #expect(LinuxSystemInfo.modelIdentifier(dmiRoot: root.path) == "Dell Inc. XPS 15 9520")
}

@Test
func lowPowerTruthTable() {
    let cases: [(profile: String?, preference: String?, expected: Bool?)] = [
        (nil, nil, nil),
        ("balanced", nil, false),
        (nil, "balance_performance", false),
        ("balanced", "balance_power", false),
        ("low-power", nil, true),
        (nil, "power", true),
        ("low-power", "performance", true),
        ("performance", "power", true),
        ("quiet", "performance", false),
    ]

    for testCase in cases {
        let settings = LinuxSystemInfo.powerSettings(
            platformProfile: testCase.profile,
            energyPerformancePreference: testCase.preference
        )
        #expect(settings.lowPowerModeEnabled == testCase.expected, "profile \(testCase.profile ?? "nil"), preference \(testCase.preference ?? "nil")")
        #expect(settings.platformProfile == testCase.profile)
    }
}

@Test
func powerSettingsReadsFilesAndTrimsNewlines() throws {
    let root = try systemInfoTempDirectory()
    defer { try? FileManager.default.removeItem(at: root) }

    let profile = root.appendingPathComponent("platform_profile").path
    let preference = root.appendingPathComponent("energy_performance_preference").path

    #expect(LinuxSystemInfo.powerSettings(platformProfilePath: profile, energyPerformancePreferencePath: preference)
        == .init(platformProfile: nil, lowPowerModeEnabled: nil))

    try write("power\n", to: preference)
    #expect(LinuxSystemInfo.powerSettings(platformProfilePath: profile, energyPerformancePreferencePath: preference)
        == .init(platformProfile: nil, lowPowerModeEnabled: true))

    try write("balanced\n", to: profile)
    try write("balance_performance\n", to: preference)
    #expect(LinuxSystemInfo.powerSettings(platformProfilePath: profile, energyPerformancePreferencePath: preference)
        == .init(platformProfile: "balanced", lowPowerModeEnabled: false))
}

@Test
func cpuTemperaturePrefersPackageSensor() throws {
    let root = try systemInfoTempDirectory()
    defer { try? FileManager.default.removeItem(at: root) }

    try makeThermalZone(in: root, index: 0, type: "acpitz", millidegrees: "25000")
    try makeThermalZone(in: root, index: 1, type: "INT3400 Thermal", millidegrees: "20000")
    try makeThermalZone(in: root, index: 10, type: "x86_pkg_temp", millidegrees: "52500")

    #expect(LinuxSystemInfo.cpuTemperatureCelsius(thermalRoot: root.path) == 52.5)
}

@Test
func cpuTemperatureFallsBackToACPIZone() throws {
    let root = try systemInfoTempDirectory()
    defer { try? FileManager.default.removeItem(at: root) }

    try makeThermalZone(in: root, index: 0, type: "TCPU", millidegrees: "60000")
    try makeThermalZone(in: root, index: 1, type: "acpitz", millidegrees: "41000")

    #expect(LinuxSystemInfo.cpuTemperatureCelsius(thermalRoot: root.path) == 41)
}

@Test
func cpuTemperatureIsNilWithoutKnownZones() throws {
    let root = try systemInfoTempDirectory()
    defer { try? FileManager.default.removeItem(at: root) }

    #expect(LinuxSystemInfo.cpuTemperatureCelsius(thermalRoot: root.path) == nil)

    try makeThermalZone(in: root, index: 0, type: "TCPU", millidegrees: "60000")
    try FileManager.default.createDirectory(at: root.appendingPathComponent("cooling_device0"), withIntermediateDirectories: true)
    #expect(LinuxSystemInfo.cpuTemperatureCelsius(thermalRoot: root.path) == nil)
    #expect(LinuxSystemInfo.cpuTemperatureCelsius(thermalRoot: root.appendingPathComponent("missing").path) == nil)
}

private func systemInfoTempDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("battlens-system-info-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func makeThermalZone(in root: URL, index: Int, type: String, millidegrees: String) throws {
    let zone = root.appendingPathComponent("thermal_zone\(index)", isDirectory: true)
    try FileManager.default.createDirectory(at: zone, withIntermediateDirectories: true)
    try write(type + "\n", to: zone.appendingPathComponent("type").path)
    try write(millidegrees + "\n", to: zone.appendingPathComponent("temp").path)
}

private func write(_ contents: String, to path: String) throws {
    try Data(contents.utf8).write(to: URL(fileURLWithPath: path))
}
