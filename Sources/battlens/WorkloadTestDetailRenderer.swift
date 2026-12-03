import Foundation

struct WorkloadTestDetailRenderer {
    let events: [WorkloadEvent]
    let contexts: [WorkloadSystemContext]

    func render(run: WorkloadRun) -> String {
        var lines: [String] = []

        lines.append("Workload test \(shortRunID(run.id))")
        lines.append("")
        lines.append("Profile: \(run.profileName)")
        lines.append("Status: \(run.status.displayText)")
        lines.append("Stop: \(run.stopReason?.displayText ?? "n/a")")
        lines.append("Started: \(Formatters.timestamp.string(from: run.startedAt))")

        if let endedAt = run.endedAt {
            lines.append("Ended: \(Formatters.timestamp.string(from: endedAt))")
        }

        if let summary = run.summary {
            lines.append("Duration: \(formatDuration(summary.elapsedDuration))")
            lines.append("Samples: \(summary.sampleCount)")
            lines.append("Drain rate: \(summary.averageDrainPercentPerHour.map { String(format: "%.1f%%/hr", $0) } ?? "n/a")")
            lines.append("Estimated full-battery runtime: \(summary.estimatedFullBatteryRuntime.map(formatDuration) ?? "n/a")")
        }

        if let start = run.startBatteryLevel, let end = run.endBatteryLevel {
            lines.append("Battery: \(String(format: "%.1f", start))% -> \(String(format: "%.1f", end))%")
        }

        lines.append("")
        lines.append("System Context")
        lines.append(contentsOf: contextLines(for: run))
        lines.append("")
        lines.append("Events")
        lines.append(contentsOf: eventLines(for: run))

        return lines.joined(separator: "\n")
    }

    private func contextLines(for run: WorkloadRun) -> [String] {
        let runContexts = contexts
            .filter { $0.runID == run.id }
            .sorted { $0.capturedAt < $1.capturedAt }

        guard !runContexts.isEmpty else {
            return ["  n/a"]
        }

        return runContexts.map { context in
            let lowPower = context.lowPowerModeEnabled.map { $0 ? "on" : "off" } ?? "n/a"
            let model = context.modelIdentifier ?? "unknown"
            let power = context.powerSource ?? "unknown"
            let battery = context.batteryLevel.map { String(format: "%.1f%%", $0) } ?? "n/a"
            let osName = context.osName ?? "macOS"
            var line = "  \(context.capturePoint.rawValue): \(osName) \(context.osVersion), \(model), CPU \(context.activeProcessorCount)/\(context.processorCount), thermal \(context.thermalState), low power \(lowPower)"
            if let powerProfile = context.powerProfile {
                line += ", profile \(powerProfile)"
            }
            if let temperature = context.cpuTemperatureCelsius {
                line += ", CPU temp \(String(format: "%.1f", temperature))°C"
            }
            return line + ", power \(power), battery \(battery)"
        }
    }

    private func eventLines(for run: WorkloadRun) -> [String] {
        let runEvents = events
            .filter { $0.runID == run.id }
            .sorted { $0.timestamp < $1.timestamp }

        guard !runEvents.isEmpty else {
            return ["  n/a"]
        }

        return runEvents.map { event in
            let battery = event.batteryLevel.map { " \(String(format: "%.1f%%", $0))" } ?? ""
            return "  \(Formatters.timestamp.string(from: event.timestamp)) \(event.kind.rawValue)\(battery) - \(event.message)"
        }
    }

    private func shortRunID(_ id: UUID) -> String {
        String(id.uuidString.prefix(8)).lowercased()
    }
}
