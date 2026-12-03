import Foundation
import Testing
@testable import battlens

// Fixtures are written to a temp directory and read back through loadAll, so
// the file-reading path runs on both platforms too.

private let sampleTime = Date(timeIntervalSince1970: 1_700_000_000)

private let xpsBattery = """
POWER_SUPPLY_NAME=BAT0
POWER_SUPPLY_TYPE=Battery
POWER_SUPPLY_STATUS=Discharging
POWER_SUPPLY_PRESENT=1
POWER_SUPPLY_VOLTAGE_MIN_DESIGN=11400000
POWER_SUPPLY_VOLTAGE_NOW=12177000
POWER_SUPPLY_CURRENT_NOW=643000
POWER_SUPPLY_CHARGE_FULL_DESIGN=7393000
POWER_SUPPLY_CHARGE_FULL=5603000
POWER_SUPPLY_CHARGE_NOW=5310000
POWER_SUPPLY_CAPACITY=95

"""

private func mains(online: Bool, name: String = "AC") -> String {
    """
    POWER_SUPPLY_NAME=\(name)
    POWER_SUPPLY_TYPE=Mains
    POWER_SUPPLY_ONLINE=\(online ? 1 : 0)
    """
}

private func ucsiPort(online: Bool) -> String {
    """
    POWER_SUPPLY_NAME=ucsi-source-psy-USBC000:001
    POWER_SUPPLY_TYPE=USB
    POWER_SUPPLY_SCOPE=System
    POWER_SUPPLY_ONLINE=\(online ? 1 : 0)
    POWER_SUPPLY_USB_TYPE=C [PD] PD_PPS
    """
}

private func chargeBattery(
    name: String = "BAT0",
    status: String,
    now: Int,
    full: Int,
    current: Int?,
    extra: String = ""
) -> String {
    var lines = [
        "POWER_SUPPLY_NAME=\(name)",
        "POWER_SUPPLY_TYPE=Battery",
        "POWER_SUPPLY_STATUS=\(status)",
        "POWER_SUPPLY_PRESENT=1",
        "POWER_SUPPLY_CHARGE_FULL=\(full)",
        "POWER_SUPPLY_CHARGE_NOW=\(now)"
    ]
    if let current {
        lines.append("POWER_SUPPLY_CURRENT_NOW=\(current)")
    }
    if !extra.isEmpty {
        lines.append(extra)
    }
    return lines.joined(separator: "\n") + "\n"
}

/// Writes each entry as `<root>/<name>/uevent`, runs `body` on the loaded
/// supplies, and removes the directory.
private func withFixture<T>(
    _ entries: [String: String],
    _ body: ([PowerSupply], URL) throws -> T
) throws -> T {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("battlens-sysfs-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    for (name, uevent) in entries {
        let directory = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(uevent.utf8).write(to: directory.appendingPathComponent("uevent"))
    }

    return try body(PowerSupplySysfs.loadAll(root: root), root)
}

private func sample(_ entries: [String: String]) throws -> BatterySample {
    try withFixture(entries) { supplies, root in
        try PowerSupplySysfs.sample(from: supplies, now: sampleTime, root: root)
    }
}

// MARK: - parseUevent

@Test
func parseUeventStripsPrefixAndSkipsBlankLines() {
    let properties = PowerSupplySysfs.parseUevent("""
    POWER_SUPPLY_NAME=BAT0

    POWER_SUPPLY_TYPE=Battery\r
    DEVTYPE=power_supply
    not a property
    POWER_SUPPLY_MODEL_NAME=DELL=XPS=1

    """)

    #expect(properties == [
        "NAME": "BAT0",
        "TYPE": "Battery",
        "DEVTYPE": "power_supply",
        "MODEL_NAME": "DELL=XPS=1"
    ])
}

@Test
func loadAllSortsByNameAndToleratesMissingRoot() throws {
    let names = try withFixture(["BAT1": "POWER_SUPPLY_TYPE=Battery\n", "AC": mains(online: true), "BAT0": xpsBattery]) { supplies, _ in
        supplies.map(\.name)
    }
    #expect(names == ["AC", "BAT0", "BAT1"])

    let missing = FileManager.default.temporaryDirectory.appendingPathComponent("battlens-missing-\(UUID().uuidString)")
    #expect(try PowerSupplySysfs.loadAll(root: missing).isEmpty)
}

// MARK: - The nine phase 2 cases

@Test
func xpsChargeFamilyFixture() throws {
    let result = try sample(["BAT0": xpsBattery, "AC": mains(online: false), "ucsi-source-psy-USBC000:001": ucsiPort(online: false)])

    #expect(result.timestamp == sampleTime)
    #expect(result.level == 94.77)
    #expect(result.isCharging == false)
    #expect(result.powerSource == PowerSourceName.battery)
    #expect(result.currentCapacity == 5310)
    #expect(result.maxCapacity == 5603)
    #expect(result.capacityUnit == "mAh")
    #expect(result.timeRemainingMinutes == 495)
}

@Test
func thinkPadEnergyFamilyFixtureWhileCharging() throws {
    let battery = """
    POWER_SUPPLY_NAME=BAT0
    POWER_SUPPLY_TYPE=Battery
    POWER_SUPPLY_STATUS=Charging
    POWER_SUPPLY_PRESENT=1
    POWER_SUPPLY_VOLTAGE_NOW=12600000
    POWER_SUPPLY_POWER_NOW=20000000
    POWER_SUPPLY_ENERGY_FULL_DESIGN=57000000
    POWER_SUPPLY_ENERGY_FULL=50000000
    POWER_SUPPLY_ENERGY_NOW=40000000
    POWER_SUPPLY_CAPACITY=80
    """
    let result = try sample(["BAT0": battery, "AC": mains(online: true)])

    #expect(result.level == 80)
    #expect(result.isCharging)
    #expect(result.powerSource == PowerSourceName.ac)
    #expect(result.currentCapacity == 40000)
    #expect(result.maxCapacity == 50000)
    #expect(result.capacityUnit == "mWh")
    // (50 - 40) Wh at 20 W is half an hour.
    #expect(result.timeRemainingMinutes == 30)
}

@Test
func twoBatteriesInOneFamilyAreSummed() throws {
    let result = try sample([
        "BAT0": chargeBattery(name: "BAT0", status: "Discharging", now: 3_000_000, full: 4_000_000, current: -1_000_000),
        "BAT1": chargeBattery(name: "BAT1", status: "Unknown", now: 1_000_000, full: 2_000_000, current: 0)
    ])

    #expect(result.level == 66.67)
    #expect(result.currentCapacity == 4000)
    #expect(result.maxCapacity == 6000)
    #expect(result.isCharging == false)
    #expect(result.powerSource == PowerSourceName.battery)
    // 4 Ah left at 1 A, using the absolute value of the negative current.
    #expect(result.timeRemainingMinutes == 240)
}

@Test
func anyChargingBatteryMakesThePackCharging() throws {
    let result = try sample([
        "BAT0": chargeBattery(name: "BAT0", status: "Discharging", now: 1_000_000, full: 2_000_000, current: 500_000),
        "BAT1": chargeBattery(name: "BAT1", status: "Charging", now: 1_000_000, full: 2_000_000, current: 500_000)
    ])

    #expect(result.isCharging)
    #expect(result.powerSource == PowerSourceName.ac)
    // 2 Ah to go at a combined 1 A.
    #expect(result.timeRemainingMinutes == 120)
}

@Test
func mixedUnitFamiliesUseTheFirstBatteryByName() throws {
    let energyBattery = """
    POWER_SUPPLY_TYPE=Battery
    POWER_SUPPLY_STATUS=Discharging
    POWER_SUPPLY_ENERGY_FULL=40000000
    POWER_SUPPLY_ENERGY_NOW=10000000
    POWER_SUPPLY_POWER_NOW=10000000
    """
    let result = try sample([
        "BAT1": chargeBattery(name: "BAT1", status: "Discharging", now: 1_000_000, full: 2_000_000, current: 500_000),
        "BAT0": energyBattery
    ])

    #expect(result.level == 25)
    #expect(result.currentCapacity == 10000)
    #expect(result.maxCapacity == 40000)
    #expect(result.capacityUnit == "mWh")
    #expect(result.timeRemainingMinutes == 60)
}

@Test
func fullWithMainsOnlineIsPluggedInIdle() throws {
    let result = try sample([
        "BAT0": chargeBattery(status: "Full", now: 5_603_000, full: 5_603_000, current: 0),
        "AC": mains(online: true)
    ])

    #expect(result.level == 100)
    #expect(result.isCharging == false)
    #expect(result.powerSource == PowerSourceName.ac)
    #expect(result.timeRemainingMinutes == nil)
    #expect(result.powerFlowState == .pluggedInIdle)
}

@Test
func notChargingWithOnlyUCSIPortOnlineIsOnAC() throws {
    let result = try sample([
        "BAT0": chargeBattery(status: "Not charging", now: 4_482_000, full: 5_603_000, current: 0),
        "AC": mains(online: false),
        "ucsi-source-psy-USBC000:001": ucsiPort(online: true)
    ])

    #expect(result.level == 79.99)
    #expect(result.isCharging == false)
    #expect(result.powerSource == PowerSourceName.ac)
    #expect(result.timeRemainingMinutes == nil)
}

@Test
func unknownStatusFollowsExternalSupplies() throws {
    let offline = try sample([
        "BAT0": chargeBattery(status: "Unknown", now: 1_000_000, full: 2_000_000, current: 0),
        "AC": mains(online: false)
    ])
    #expect(offline.powerSource == PowerSourceName.battery)

    let online = try sample([
        "BAT0": chargeBattery(status: "Unknown", now: 1_000_000, full: 2_000_000, current: 0),
        "ucsi-source-psy-USBC000:001": ucsiPort(online: true)
    ])
    #expect(online.powerSource == PowerSourceName.ac)

    // With no external supply at all, Not charging still means plugged in.
    let notCharging = try sample(["BAT0": chargeBattery(status: "Not charging", now: 1_000_000, full: 2_000_000, current: 0)])
    #expect(notCharging.powerSource == PowerSourceName.ac)
}

@Test
func deviceScopeBatteryIsIgnored() throws {
    let mouse = """
    POWER_SUPPLY_NAME=AAA-hidpp_battery_0
    POWER_SUPPLY_TYPE=Battery
    POWER_SUPPLY_SCOPE=Device
    POWER_SUPPLY_STATUS=Discharging
    POWER_SUPPLY_PRESENT=1
    POWER_SUPPLY_ENERGY_FULL=1000000
    POWER_SUPPLY_ENERGY_NOW=100000
    POWER_SUPPLY_CAPACITY=10
    """
    // The mouse sorts first and uses the other unit family, so counting it
    // would change the result.
    let result = try sample(["AAA-hidpp_battery_0": mouse, "BAT0": xpsBattery])
    #expect(result.level == 94.77)
    #expect(result.capacityUnit == "mAh")

    #expect(throws: BattLensError.self) {
        try sample(["AAA-hidpp_battery_0": mouse])
    }
}

@Test
func noSystemBatteryThrowsAndNamesTheRoot() throws {
    let absentBattery = chargeBattery(status: "Unknown", now: 0, full: 0, current: nil)
        .replacingOccurrences(of: "PRESENT=1", with: "PRESENT=0")

    try withFixture(["AC": mains(online: true), "BAT0": absentBattery]) { supplies, root in
        do {
            _ = try PowerSupplySysfs.sample(from: supplies, now: sampleTime, root: root)
            Issue.record("Expected an error when no system battery is present.")
        } catch {
            #expect(error.localizedDescription == "No system battery was found under \(root.path).")
        }
    }

    do {
        _ = try PowerSupplySysfs.sample(from: [], now: sampleTime)
        Issue.record("Expected an error for an empty supply list.")
    } catch {
        #expect(error.localizedDescription == "No system battery was found under /sys/class/power_supply.")
    }
}

@Test
func chargeNowAboveChargeFullClampsTo100() throws {
    let result = try sample(["BAT0": chargeBattery(status: "Full", now: 5_700_000, full: 5_603_000, current: 0)])

    #expect(result.level == 100)
    #expect(result.currentCapacity == 5603)
    #expect(result.maxCapacity == 5603)
}

@Test
func onlyCapacityFallsBackToPercent() throws {
    let battery = """
    POWER_SUPPLY_TYPE=Battery
    POWER_SUPPLY_STATUS=Discharging
    POWER_SUPPLY_CAPACITY=57
    POWER_SUPPLY_CURRENT_NOW=643000
    """
    let result = try sample(["BAT0": battery])

    #expect(result.level == 57)
    #expect(result.currentCapacity == 57)
    #expect(result.maxCapacity == 100)
    #expect(result.capacityUnit == "percent")
    #expect(result.timeRemainingMinutes == nil)

    // CHARGE_FULL of zero also falls back.
    let zeroFull = try sample(["BAT0": chargeBattery(status: "Discharging", now: 0, full: 0, current: 1, extra: "POWER_SUPPLY_CAPACITY=12")])
    #expect(zeroFull.level == 12)
    #expect(zeroFull.capacityUnit == "percent")
}

@Test
func missingCapacityEverywhereThrows() throws {
    #expect(throws: BattLensError.self) {
        try sample(["BAT0": "POWER_SUPPLY_TYPE=Battery\nPOWER_SUPPLY_STATUS=Discharging\n"])
    }
}

@Test
func zeroOrTinyRateGivesNoTimeRemaining() throws {
    let zero = try sample(["BAT0": chargeBattery(status: "Discharging", now: 5_310_000, full: 5_603_000, current: 0)])
    #expect(zero.timeRemainingMinutes == nil)

    let missing = try sample(["BAT0": chargeBattery(status: "Discharging", now: 5_310_000, full: 5_603_000, current: nil)])
    #expect(missing.timeRemainingMinutes == nil)

    // 5.31 Ah at 100 mA is 53.1 hours, past the 48 hour cutoff.
    let tiny = try sample(["BAT0": chargeBattery(status: "Discharging", now: 5_310_000, full: 5_603_000, current: 100_000)])
    #expect(tiny.timeRemainingMinutes == nil)
}

// MARK: - BatterySample coding

@Test
func batterySampleWithoutCapacityUnitOmitsTheKey() throws {
    let original = BatterySample(
        timestamp: Date(timeIntervalSince1970: 1_700_000_000.123),
        level: 42.5,
        currentCapacity: 43,
        maxCapacity: 100,
        isCharging: false,
        powerSource: PowerSourceName.battery,
        timeRemainingMinutes: 120
    )

    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .millisecondsSince1970
    let data = try encoder.encode(original)
    let json = String(decoding: data, as: UTF8.self)
    #expect(!json.contains("capacityUnit"))

    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .millisecondsSince1970
    let decoded = try decoder.decode(BatterySample.self, from: data)
    #expect(decoded.capacityUnit == nil)
    #expect(decoded.level == original.level)
    #expect(decoded.currentCapacity == original.currentCapacity)
    #expect(decoded.timeRemainingMinutes == original.timeRemainingMinutes)
}

@Test
func batterySampleCapacityUnitRoundTrips() throws {
    let original = BatterySample(
        timestamp: Date(timeIntervalSince1970: 0),
        level: 94.77,
        currentCapacity: 5310,
        maxCapacity: 5603,
        isCharging: false,
        powerSource: PowerSourceName.battery,
        timeRemainingMinutes: 495,
        capacityUnit: "mAh"
    )

    let data = try JSONEncoder().encode(original)
    #expect(String(decoding: data, as: UTF8.self).contains("\"capacityUnit\":\"mAh\""))
    #expect(try JSONDecoder().decode(BatterySample.self, from: data).capacityUnit == "mAh")
}

@Test
func legacyBatterySampleJSONStillDecodes() throws {
    let line = #"{"timestamp":1700000000000,"level":81,"currentCapacity":81,"maxCapacity":100,"isCharging":true,"powerSource":"AC Power","timeRemainingMinutes":null}"#

    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .millisecondsSince1970
    let decoded = try decoder.decode(BatterySample.self, from: Data(line.utf8))

    #expect(decoded.level == 81)
    #expect(decoded.isCharging)
    #expect(decoded.capacityUnit == nil)
}

#if os(Linux)
@Test
func powerSupplyRootHonoursOverride() {
    #expect(BatteryReader.powerSupplyRoot(environment: [:]).path == "/sys/class/power_supply")
    #expect(BatteryReader.powerSupplyRoot(environment: ["BATTLENS_POWER_SUPPLY_DIR": ""]).path == "/sys/class/power_supply")
    #expect(BatteryReader.powerSupplyRoot(environment: ["BATTLENS_POWER_SUPPLY_DIR": "/tmp/fake"]).path == "/tmp/fake")
}
#endif
