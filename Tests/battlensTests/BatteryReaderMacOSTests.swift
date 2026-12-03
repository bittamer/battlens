#if os(macOS)
import Foundation
import IOKit.ps
import Testing
@testable import battlens

@Test
func batteryReaderRejectsMissingCapacityInsteadOfRecordingZeroPercent() {
    let description: [String: Any] = [
        kIOPSTypeKey as String: kIOPSInternalBatteryType as String,
        kIOPSMaxCapacityKey as String: 100,
        kIOPSIsChargingKey as String: false,
        kIOPSPowerSourceStateKey as String: kIOPSBatteryPowerValue as String
    ]

    var didThrow = false

    do {
        _ = try BatteryReader.sample(from: description, now: Date(timeIntervalSince1970: 0))
    } catch {
        didThrow = true
        #expect(error.localizedDescription.contains("Current Capacity"))
    }

    #expect(didThrow)
}
#endif
