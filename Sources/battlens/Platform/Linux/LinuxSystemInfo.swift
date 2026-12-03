import Foundation

/// Readers for the Linux system context: distribution name, model, power
/// profile, and CPU temperature. Everything here reads plain files from
/// paths the caller can override, so the tests run on any platform against
/// a temporary directory. No `#if` guard on purpose.
enum LinuxSystemInfo {
    static let defaultOSReleasePath = "/etc/os-release"
    static let defaultDMIRoot = "/sys/class/dmi/id"
    static let defaultPlatformProfilePath = "/sys/firmware/acpi/platform_profile"
    static let defaultEnergyPerformancePreferencePath = "/sys/devices/system/cpu/cpu0/cpufreq/energy_performance_preference"
    static let defaultThermalRoot = "/sys/class/thermal"

    // MARK: os-release

    /// Parses the `KEY=value` lines of an os-release file. Values may be
    /// unquoted, single-quoted, or double-quoted. Comments and blank lines
    /// are skipped. Inside double quotes, a backslash escapes the next
    /// character, as os-release(5) describes.
    static func parseOSRelease(_ contents: String) -> [String: String] {
        var fields: [String: String] = [:]

        for rawLine in contents.split(omittingEmptySubsequences: true, whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#"), let equals = line.firstIndex(of: "=") else {
                continue
            }

            let key = line[..<equals].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else {
                continue
            }

            fields[key] = unquote(line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces))
        }

        return fields
    }

    /// `PRETTY_NAME`, then `NAME`, then "Linux".
    static func osName(fromOSRelease contents: String?) -> String {
        guard let contents else {
            return "Linux"
        }

        let fields = parseOSRelease(contents)
        for key in ["PRETTY_NAME", "NAME"] {
            if let value = fields[key], !value.isEmpty {
                return value
            }
        }

        return "Linux"
    }

    static func osName(osReleasePath: String = defaultOSReleasePath) -> String {
        osName(fromOSRelease: readFile(osReleasePath))
    }

    private static func unquote(_ value: String) -> String {
        guard let first = value.first, first == "\"" || first == "'" else {
            return value
        }

        var result = ""
        var escaping = false
        for character in value.dropFirst() {
            if escaping {
                result.append(character)
                escaping = false
            } else if first == "\"" && character == "\\" {
                escaping = true
            } else if character == first {
                break
            } else {
                result.append(character)
            }
        }

        return result
    }

    // MARK: Model

    /// `sys_vendor` and `product_name` joined with a space. Nil when
    /// neither file has content.
    static func modelIdentifier(dmiRoot: String = defaultDMIRoot) -> String? {
        let parts = ["sys_vendor", "product_name"]
            .compactMap { readTrimmed(dmiRoot + "/" + $0) }

        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    // MARK: Power profile

    struct PowerSettings: Equatable {
        /// The raw ACPI platform profile, such as `balanced`.
        let platformProfile: String?
        /// True when the profile is `low-power` or the CPU's energy
        /// performance preference is `power`. False when at least one file
        /// was readable and neither matched. Nil when neither was readable.
        let lowPowerModeEnabled: Bool?
    }

    static func powerSettings(platformProfile: String?, energyPerformancePreference: String?) -> PowerSettings {
        let lowPower: Bool?
        if platformProfile == nil && energyPerformancePreference == nil {
            lowPower = nil
        } else {
            lowPower = platformProfile == "low-power" || energyPerformancePreference == "power"
        }

        return PowerSettings(platformProfile: platformProfile, lowPowerModeEnabled: lowPower)
    }

    static func powerSettings(
        platformProfilePath: String = defaultPlatformProfilePath,
        energyPerformancePreferencePath: String = defaultEnergyPerformancePreferencePath
    ) -> PowerSettings {
        powerSettings(
            platformProfile: readTrimmed(platformProfilePath),
            energyPerformancePreference: readTrimmed(energyPerformancePreferencePath)
        )
    }

    // MARK: Temperature

    /// The temperature of the `x86_pkg_temp` thermal zone, or of `acpitz`
    /// when there is no package sensor, in degrees Celsius.
    static func cpuTemperatureCelsius(thermalRoot: String = defaultThermalRoot) -> Double? {
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: thermalRoot)) ?? []
        let zones = entries
            .filter { $0.hasPrefix("thermal_zone") }
            .sorted { zoneNumber($0) < zoneNumber($1) }

        var zonesByType: [String: String] = [:]
        for zone in zones {
            let path = thermalRoot + "/" + zone
            if let type = readTrimmed(path + "/type"), zonesByType[type] == nil {
                zonesByType[type] = path
            }
        }

        for type in ["x86_pkg_temp", "acpitz"] {
            if let path = zonesByType[type],
               let raw = readTrimmed(path + "/temp"),
               let millidegrees = Double(raw) {
                return millidegrees / 1_000
            }
        }

        return nil
    }

    private static func zoneNumber(_ name: String) -> Int {
        Int(name.dropFirst("thermal_zone".count)) ?? Int.max
    }

    // MARK: Files

    private static func readFile(_ path: String) -> String? {
        guard let data = FileManager.default.contents(atPath: path) else {
            return nil
        }

        return String(decoding: data, as: UTF8.self)
    }

    /// The file's contents without surrounding whitespace, or nil when the
    /// file is missing, unreadable, or blank.
    private static func readTrimmed(_ path: String) -> String? {
        guard let value = readFile(path)?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }

        return value
    }
}
