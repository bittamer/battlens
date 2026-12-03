import Foundation

// Not guarded with #if os(Linux): this file only parses text and does
// arithmetic, so its tests run on macOS too.

/// One entry under /sys/class/power_supply.
struct PowerSupply {
    let name: String
    /// Properties from the `uevent` file, keys without the POWER_SUPPLY_ prefix.
    let properties: [String: String]

    func string(_ key: String) -> String? {
        guard let value = properties[key]?.trimmingCharacters(in: .whitespaces), !value.isEmpty else {
            return nil
        }
        return value
    }

    func int(_ key: String) -> Int? {
        string(key).flatMap { Int($0) }
    }

    var type: String? { string("TYPE") }

    /// SCOPE is absent on most laptop batteries. Peripherals set it to Device.
    var hasSystemScope: Bool {
        let scope = string("SCOPE")
        return scope == nil || scope == "System"
    }

    var isSystemBattery: Bool {
        let present = string("PRESENT")
        return type == "Battery" && hasSystemScope && (present == nil || present == "1")
    }

    /// Mains, or any USB type (USB, and USB_C, USB_PD and friends on older kernels).
    var isOnlineExternalSupply: Bool {
        guard let type, type == "Mains" || type.hasPrefix("USB") else {
            return false
        }
        return hasSystemScope && string("ONLINE") == "1"
    }
}

enum PowerSupplySysfs {
    static let defaultRoot = URL(fileURLWithPath: "/sys/class/power_supply", isDirectory: true)

    /// Maximum time remaining worth reporting. Larger values come from a
    /// near-zero rate and mean nothing.
    static let maxTimeRemainingMinutes = 48 * 60

    private static let keyPrefix = "POWER_SUPPLY_"

    /// The two ways firmware reports capacity. A battery uses one or the other.
    enum UnitFamily: Equatable {
        /// µAh in CHARGE_*, µA in CURRENT_NOW.
        case charge
        /// µWh in ENERGY_*, µW in POWER_NOW.
        case energy

        var nowKey: String { self == .charge ? "CHARGE_NOW" : "ENERGY_NOW" }
        var fullKey: String { self == .charge ? "CHARGE_FULL" : "ENERGY_FULL" }
        var rateKey: String { self == .charge ? "CURRENT_NOW" : "POWER_NOW" }
        var unit: String { self == .charge ? "mAh" : "mWh" }
    }

    static func parseUevent(_ text: String) -> [String: String] {
        var properties: [String: String] = [:]

        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard let separator = line.firstIndex(of: "=") else {
                continue
            }

            var key = String(line[..<separator])
            if key.hasPrefix(keyPrefix) {
                key.removeFirst(keyPrefix.count)
            }
            guard !key.isEmpty else {
                continue
            }

            properties[key] = String(line[line.index(after: separator)...])
        }

        return properties
    }

    /// Reads every supply's `uevent` file, sorted by name. Entries without a
    /// readable `uevent` are skipped. A missing root gives an empty list.
    static func loadAll(root: URL) throws -> [PowerSupply] {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: root.path) else {
            return []
        }

        let names = try fileManager.contentsOfDirectory(atPath: root.path)
        var supplies: [PowerSupply] = []

        for name in names.sorted() where !name.hasPrefix(".") {
            let ueventURL = root.appendingPathComponent(name).appendingPathComponent("uevent")
            guard
                let data = try? Data(contentsOf: ueventURL),
                let text = String(data: data, encoding: .utf8)
            else {
                continue
            }
            supplies.append(PowerSupply(name: name, properties: parseUevent(text)))
        }

        return supplies
    }

    static func sample(from supplies: [PowerSupply], now: Date, root: URL = defaultRoot) throws -> BatterySample {
        let batteries = supplies
            .filter(\.isSystemBattery)
            .sorted { $0.name < $1.name }

        guard let first = batteries.first else {
            throw BattLensError.message("No system battery was found under \(root.path).")
        }

        let (isCharging, powerSource) = chargingAndPowerSource(batteries: batteries, supplies: supplies)

        // Sum batteries that share a unit family. Anything else, including a
        // battery that only reports CAPACITY, falls back to the first by name.
        let families = batteries.map(unitFamily(of:))
        let group: [PowerSupply]
        let family: UnitFamily?
        if let firstFamily = families[0], families.allSatisfy({ $0 == firstFamily }) {
            group = batteries
            family = firstFamily
        } else {
            group = [first]
            family = families[0]
        }

        if let family {
            let nowTotal = group.reduce(0) { $0 + ($1.int(family.nowKey) ?? 0) }
            let fullTotal = group.reduce(0) { $0 + ($1.int(family.fullKey) ?? 0) }

            if fullTotal > 0 {
                let rates = group.compactMap { $0.int(family.rateKey) }.map { abs($0) }
                let rate = rates.isEmpty ? nil : rates.reduce(0, +)
                let timeRemaining = timeRemainingMinutes(
                    now: max(0, nowTotal),
                    full: fullTotal,
                    rate: rate,
                    isCharging: isCharging,
                    isOnBattery: powerSource == PowerSourceName.battery
                )
                let maxCapacity = fullTotal / 1000

                return BatterySample(
                    timestamp: now,
                    level: roundedLevel(Double(nowTotal) / Double(fullTotal) * 100),
                    currentCapacity: min(max(0, nowTotal / 1000), maxCapacity),
                    maxCapacity: maxCapacity,
                    isCharging: isCharging,
                    powerSource: powerSource,
                    timeRemainingMinutes: timeRemaining,
                    capacityUnit: family.unit
                )
            }
        }

        guard let capacity = first.int("CAPACITY") else {
            throw BattLensError.message(
                "Battery sample from \(first.name) was missing CAPACITY and had no usable CHARGE_NOW/CHARGE_FULL or ENERGY_NOW/ENERGY_FULL values."
            )
        }

        let level = roundedLevel(Double(capacity))
        return BatterySample(
            timestamp: now,
            level: level,
            currentCapacity: Int(level.rounded()),
            maxCapacity: 100,
            isCharging: isCharging,
            powerSource: powerSource,
            timeRemainingMinutes: nil,
            capacityUnit: "percent"
        )
    }

    static func unitFamily(of battery: PowerSupply) -> UnitFamily? {
        for family in [UnitFamily.energy, .charge] {
            if battery.int(family.nowKey) != nil, battery.int(family.fullKey) != nil {
                return family
            }
        }
        return nil
    }

    private static func chargingAndPowerSource(
        batteries: [PowerSupply],
        supplies: [PowerSupply]
    ) -> (isCharging: Bool, powerSource: String) {
        let statuses = batteries.map { $0.string("STATUS") ?? "Unknown" }

        if statuses.contains("Charging") {
            return (true, PowerSourceName.ac)
        }
        if statuses.contains("Discharging") {
            return (false, PowerSourceName.battery)
        }
        if supplies.contains(where: \.isOnlineExternalSupply) {
            return (false, PowerSourceName.ac)
        }
        if statuses.contains("Full") || statuses.contains("Not charging") {
            return (false, PowerSourceName.ac)
        }
        return (false, PowerSourceName.battery)
    }

    /// `now` and `full` in µAh or µWh, `rate` in µA or µW.
    private static func timeRemainingMinutes(
        now: Int,
        full: Int,
        rate: Int?,
        isCharging: Bool,
        isOnBattery: Bool
    ) -> Int? {
        guard let rate, rate > 0 else {
            return nil
        }

        let remaining: Int
        if isCharging {
            remaining = max(0, full - now)
        } else if isOnBattery {
            remaining = now
        } else {
            return nil
        }

        let minutes = (Double(remaining) / Double(rate) * 60).rounded()
        guard minutes <= Double(maxTimeRemainingMinutes) else {
            return nil
        }
        return Int(minutes)
    }

    private static func roundedLevel(_ level: Double) -> Double {
        (min(100, max(0, level)) * 100).rounded() / 100
    }
}
