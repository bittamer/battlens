import Foundation

enum DurationParser {
    static func parse(_ rawValue: String) throws -> TimeInterval {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else {
            throw BattLensError.message("Duration cannot be empty.")
        }

        let unit = trimmed.last
        let multiplier: Double
        let numberText: Substring

        switch unit {
        case "s":
            multiplier = 1
            numberText = trimmed.dropLast()
        case "m":
            multiplier = 60
            numberText = trimmed.dropLast()
        case "h":
            multiplier = 3_600
            numberText = trimmed.dropLast()
        default:
            multiplier = 1
            numberText = Substring(trimmed)
        }

        guard let value = Double(numberText), value > 0 else {
            throw BattLensError.message("Duration expects a positive number with an optional s, m, or h suffix.")
        }

        return value * multiplier
    }
}
