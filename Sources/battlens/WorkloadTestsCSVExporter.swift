import Foundation

enum WorkloadTestsCSVExporter {
    private static let headers = [
        "record_type",
        "run_id",
        "profile",
        "status",
        "stop_reason",
        "timestamp",
        "started_at",
        "ended_at",
        "duration_seconds",
        "start_level",
        "end_level",
        "consumed_percent",
        "drain_percent_per_hour",
        "estimated_full_runtime_seconds",
        "sample_count",
        "event_kind",
        "message",
        "battery_level",
        "context_point",
        "os_version",
        "model_identifier",
        "processor_count",
        "active_processor_count",
        "thermal_state",
        "low_power_mode_enabled",
        "power_source",
        "os_name",
        "power_profile",
        "cpu_temperature_celsius"
    ]

    static func render(store: BattLensStore) throws -> String {
        try render(
            runs: store.loadWorkloadRuns(),
            events: store.loadWorkloadEvents(),
            contexts: store.loadWorkloadContexts()
        )
    }

    static func render(
        runs: [WorkloadRun],
        events: [WorkloadEvent],
        contexts: [WorkloadSystemContext]
    ) -> String {
        var rows: [[String]] = [headers]

        rows.append(contentsOf: runs.sorted { $0.startedAt < $1.startedAt }.map(runRow))
        rows.append(contentsOf: events.sorted { $0.timestamp < $1.timestamp }.map(eventRow))
        rows.append(contentsOf: contexts.sorted { $0.capturedAt < $1.capturedAt }.map(contextRow))

        return rows.map(csvLine).joined(separator: "\n") + "\n"
    }

    static func write(_ csv: String, to outputURL: URL) throws {
        let parentURL = outputURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parentURL, withIntermediateDirectories: true, attributes: nil)
        try Data(csv.utf8).write(to: outputURL, options: .atomic)
    }

    private static func runRow(_ run: WorkloadRun) -> [String] {
        return [
            "workload_run",
            run.id.uuidString,
            run.profileName,
            run.status.rawValue,
            run.stopReason?.rawValue ?? "",
            "",
            timestamp(run.startedAt),
            run.endedAt.map(timestamp) ?? "",
            run.summary.map { text($0.elapsedDuration) } ?? "",
            run.startBatteryLevel.map(text) ?? "",
            run.endBatteryLevel.map(text) ?? "",
            run.summary.map { text($0.consumedPercent) } ?? "",
            run.summary?.averageDrainPercentPerHour.map(text) ?? "",
            run.summary?.estimatedFullBatteryRuntime.map(text) ?? "",
            run.summary.map { String($0.sampleCount) } ?? "",
            "",
            "",
            "",
            "",
            "",
            "",
            "",
            "",
            "",
            "",
            "",
            "",
            "",
            ""
        ]
    }

    private static func eventRow(_ event: WorkloadEvent) -> [String] {
        return [
            "workload_event",
            event.runID.uuidString,
            "",
            "",
            "",
            timestamp(event.timestamp),
            "",
            "",
            "",
            "",
            "",
            "",
            "",
            "",
            "",
            event.kind.rawValue,
            event.message,
            event.batteryLevel.map(text) ?? "",
            "",
            "",
            "",
            "",
            "",
            "",
            "",
            "",
            "",
            "",
            ""
        ]
    }

    private static func contextRow(_ context: WorkloadSystemContext) -> [String] {
        return [
            "workload_context",
            context.runID.uuidString,
            "",
            "",
            "",
            timestamp(context.capturedAt),
            "",
            "",
            "",
            "",
            "",
            "",
            "",
            "",
            "",
            "",
            "",
            context.batteryLevel.map(text) ?? "",
            context.capturePoint.rawValue,
            context.osVersion,
            context.modelIdentifier ?? "",
            String(context.processorCount),
            String(context.activeProcessorCount),
            context.thermalState,
            context.lowPowerModeEnabled.map(String.init) ?? "",
            context.powerSource ?? "",
            context.osName ?? "",
            context.powerProfile ?? "",
            context.cpuTemperatureCelsius.map(text) ?? ""
        ]
    }

    private static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }

    private static func text(_ value: Double) -> String {
        String(value)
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
}
