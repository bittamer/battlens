#if os(Linux)
import Foundation

enum BatteryReader {
    /// Overrides /sys/class/power_supply, so the CLI can run against a fake battery.
    static let rootOverrideVariable = "BATTLENS_POWER_SUPPLY_DIR"

    static func readSnapshot(now: Date = Date()) throws -> BatterySample {
        let root = powerSupplyRoot()
        let supplies = try PowerSupplySysfs.loadAll(root: root)
        return try PowerSupplySysfs.sample(from: supplies, now: now, root: root)
    }

    static func powerSupplyRoot(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let override = environment[rootOverrideVariable], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        return PowerSupplySysfs.defaultRoot
    }
}
#endif
