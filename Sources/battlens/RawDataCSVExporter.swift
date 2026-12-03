import Foundation

enum RawDataCSVExporter {
    private static let headers = [
        "record_type",
        "timestamp",
        "level_percent",
        "current_capacity",
        "max_capacity",
        "is_charging",
        "power_source",
        "time_remaining_minutes",
        "awake_start",
        "awake_end",
        "active_awake_start",
        "last_sample_at",
        "sample_interval_seconds",
        "tracker_pid",
        "state_updated_at",
        "capacity_unit"
    ]

    static func render(store: BattLensStore) throws -> String {
        try render(
            samples: store.loadSamples(),
            awakeSpans: store.loadAwakeSpans(),
            state: store.loadState()
        )
    }

    static func render(samples: [BatterySample], awakeSpans: [AwakeSpan], state: TrackerState?) -> String {
        let timestampFormatter = makeTimestampFormatter()
        var rows: [[String]] = [headers]

        rows.append(contentsOf: samples.map { sample in
            [
                "battery_sample",
                timestampFormatter.string(from: sample.timestamp),
                String(sample.level),
                String(sample.currentCapacity),
                String(sample.maxCapacity),
                String(sample.isCharging),
                sample.powerSource,
                sample.timeRemainingMinutes.map(String.init) ?? "",
                "",
                "",
                "",
                "",
                "",
                "",
                "",
                sample.capacityUnit ?? ""
            ]
        })

        rows.append(contentsOf: awakeSpans.map { span in
            [
                "awake_span",
                "",
                "",
                "",
                "",
                "",
                "",
                "",
                timestampFormatter.string(from: span.start),
                timestampFormatter.string(from: span.end),
                "",
                "",
                "",
                "",
                "",
                ""
            ]
        })

        if let state {
            rows.append([
                "tracker_state",
                "",
                "",
                "",
                "",
                "",
                "",
                "",
                "",
                "",
                state.activeAwakeStart.map { timestampFormatter.string(from: $0) } ?? "",
                state.lastSampleAt.map { timestampFormatter.string(from: $0) } ?? "",
                String(state.sampleInterval),
                String(state.trackerPID),
                timestampFormatter.string(from: state.updatedAt),
                ""
            ])
        }

        return rows.map(csvLine).joined(separator: "\n") + "\n"
    }

    static func defaultFileName(now: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "battlens-raw-\(formatter.string(from: now)).csv"
    }

    static func write(_ csv: String, to outputURL: URL) throws {
        let parentURL = outputURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parentURL, withIntermediateDirectories: true, attributes: nil)
        try Data(csv.utf8).write(to: outputURL, options: .atomic)
    }

    private static func csvLine(fields: [String]) -> String {
        fields.map(csvField).joined(separator: ",")
    }

    private static func csvField(_ value: String) -> String {
        guard value.contains(",") || value.contains("\"") || value.contains("\n") || value.contains("\r") else {
            return value
        }

        return "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
    }

    private static func makeTimestampFormatter() -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }
}
