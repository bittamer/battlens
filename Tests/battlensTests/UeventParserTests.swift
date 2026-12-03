import Foundation
import Testing
@testable import battlens

private func datagram(_ fields: [String]) -> Data {
    Data(fields.joined(separator: "\0").utf8) + Data([0])
}

// Shaped like what `udevadm monitor --kernel --property` prints for a USB-C
// charger connecting on a ThinkPad, in the kernel's wire format.
private let batteryChange = datagram([
    "change@/devices/LNXSYSTM:00/LNXSYBUS:00/PNP0A08:00/device:1f/PNP0C09:00/PNP0C0A:00/power_supply/BAT0",
    "ACTION=change",
    "DEVPATH=/devices/LNXSYSTM:00/LNXSYBUS:00/PNP0A08:00/device:1f/PNP0C09:00/PNP0C0A:00/power_supply/BAT0",
    "SUBSYSTEM=power_supply",
    "POWER_SUPPLY_NAME=BAT0",
    "POWER_SUPPLY_TYPE=Battery",
    "POWER_SUPPLY_STATUS=Charging",
    "POWER_SUPPLY_PRESENT=1",
    "POWER_SUPPLY_TECHNOLOGY=Li-poly",
    "POWER_SUPPLY_CYCLE_COUNT=112",
    "POWER_SUPPLY_VOLTAGE_MIN_DESIGN=15440000",
    "POWER_SUPPLY_VOLTAGE_NOW=16711000",
    "POWER_SUPPLY_POWER_NOW=21780000",
    "POWER_SUPPLY_ENERGY_FULL_DESIGN=57000000",
    "POWER_SUPPLY_ENERGY_FULL=51530000",
    "POWER_SUPPLY_ENERGY_NOW=40120000",
    "POWER_SUPPLY_CAPACITY=77",
    "POWER_SUPPLY_CAPACITY_LEVEL=Normal",
    "POWER_SUPPLY_MODEL_NAME=5B10W13975",
    "POWER_SUPPLY_MANUFACTURER=SMP",
    "SEQNUM=5321",
])

@Test func parsesAPowerSupplyChange() throws {
    let event = try #require(Uevent.parse(batteryChange))
    #expect(event.action == "change")
    #expect(event.subsystem == "power_supply")
    #expect(event.properties["POWER_SUPPLY_NAME"] == "BAT0")
    #expect(event.properties["POWER_SUPPLY_STATUS"] == "Charging")
    #expect(event.properties["SEQNUM"] == "5321")
    #expect(event.properties.count == 20)
}

@Test func headerSuppliesTheActionWhenTheKeyIsMissing() throws {
    let event = try #require(Uevent.parse(datagram(["add@/devices/foo", "SUBSYSTEM=usb"])))
    #expect(event.action == "add")
}

@Test func otherSubsystemsParseButDoNotMatch() throws {
    let event = try #require(Uevent.parse(datagram([
        "change@/devices/pci0000:00/0000:00:02.0/drm/card1",
        "ACTION=change",
        "DEVPATH=/devices/pci0000:00/0000:00:02.0/drm/card1",
        "SUBSYSTEM=drm",
        "HOTPLUG=1",
        "SEQNUM=5322",
    ])))
    #expect(event.subsystem == "drm")
    #expect(event.subsystem != "power_supply")
}

@Test func rejectsGarbageWithoutTrapping() {
    #expect(Uevent.parse(Data()) == nil)
    #expect(Uevent.parse(Data([0, 0, 0])) == nil)
    #expect(Uevent.parse(Data("no header here".utf8)) == nil)
    // udevd's own multicast format on group 2 starts with "libudev\0" and a binary header.
    #expect(Uevent.parse(Data("libudev".utf8) + Data([0, 0xfe, 0xed, 0xca, 0xfe, 0xff])) == nil)
    #expect(Uevent.parse(Data([0x40, 0xff, 0xfe])) == nil) // "@" with an empty action
    var random = SystemRandomNumberGenerator()
    for _ in 0..<200 {
        let bytes = (0..<Int.random(in: 0..<64, using: &random)).map { _ in UInt8.random(in: 0...255, using: &random) }
        _ = Uevent.parse(Data(bytes))
    }
}

@Test func truncatedDatagramKeepsWhatItCanRead() throws {
    let cut = batteryChange.prefix(batteryChange.count / 2)
    let event = try #require(Uevent.parse(cut))
    #expect(event.action == "change")
    #expect(event.subsystem == "power_supply")
    // Malformed fields with no key are skipped rather than trapping.
    let odd = try #require(Uevent.parse(datagram(["change@/x", "=novalue", "NOEQUALS", "K=v=w"])))
    #expect(odd.properties == ["K": "v=w"])
}

@Test func parsesFromASliceWithANonZeroStartIndex() throws {
    let padded = Data([0x41, 0x41]) + batteryChange
    let slice = padded.dropFirst(2)
    #expect(try #require(Uevent.parse(slice)).subsystem == "power_supply")
}
