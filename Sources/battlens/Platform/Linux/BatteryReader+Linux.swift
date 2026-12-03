#if os(Linux)
import Foundation

/// Placeholder until the sysfs reader lands.
enum BatteryReader {
    static func readSnapshot(now: Date = Date()) throws -> BatterySample {
        throw BattLensError.message("Not implemented on Linux yet.")
    }
}
#endif
