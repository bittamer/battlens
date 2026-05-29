import Foundation

struct WorkloadReportRenderer {
    let runs: [WorkloadRun]
    let now: Date

    func render(days: Int, limit: Int) -> String {
        let recentRuns = filteredRuns(days: days)
            .prefix(max(0, limit))

        var lines = ["Recent workload tests", ""]

        guard !recentRuns.isEmpty else {
            lines.append("No workload tests recorded yet. Run `battlens test --profile office --duration 1h --stop-at 20` to start one.")
            return lines.joined(separator: "\n")
        }

        lines.append("Profile      When          Duration  Battery         Drain/hr  Est. runtime  Stop")

        for run in recentRuns {
            lines.append(row(for: run))
        }

        return lines.joined(separator: "\n")
    }

    private func filteredRuns(days: Int) -> [WorkloadRun] {
        let sortedRuns = runs.sorted { lhs, rhs in
            if lhs.startedAt == rhs.startedAt {
                return lhs.profileName < rhs.profileName
            }

            return lhs.startedAt > rhs.startedAt
        }

        guard days > 0 else {
            return sortedRuns
        }

        let start = Calendar.current.date(byAdding: .day, value: -days, to: now) ?? now.addingTimeInterval(-Double(days) * 86_400)
        return sortedRuns.filter { $0.startedAt >= start && $0.startedAt <= now }
    }

    private func row(for run: WorkloadRun) -> String {
        [
            fit(run.profileName, width: 12),
            fit(Formatters.shortDateTime.string(from: run.startedAt), width: 13),
            fit(durationText(for: run), width: 8),
            fit(batteryText(for: run), width: 14),
            fit(drainText(for: run), width: 9),
            fit(runtimeText(for: run), width: 13),
            stopText(for: run)
        ].joined(separator: " ")
    }

    private func durationText(for run: WorkloadRun) -> String {
        if let elapsedDuration = run.summary?.elapsedDuration {
            return formatDuration(elapsedDuration)
        }

        if let endedAt = run.endedAt {
            return formatDuration(endedAt.timeIntervalSince(run.startedAt))
        }

        return "live"
    }

    private func batteryText(for run: WorkloadRun) -> String {
        guard let start = run.startBatteryLevel, let end = run.endBatteryLevel else {
            return "n/a"
        }

        return "\(String(format: "%.1f", start))->\(String(format: "%.1f", end))"
    }

    private func drainText(for run: WorkloadRun) -> String {
        guard let averageDrainPercentPerHour = run.summary?.averageDrainPercentPerHour else {
            return "n/a"
        }

        return String(format: "%.1f%%", averageDrainPercentPerHour)
    }

    private func runtimeText(for run: WorkloadRun) -> String {
        run.summary?.estimatedFullBatteryRuntime.map(formatDuration) ?? "n/a"
    }

    private func stopText(for run: WorkloadRun) -> String {
        guard let stopReason = run.stopReason else {
            return run.status.displayText
        }

        switch stopReason {
        case .durationReached:
            return "duration"
        case .batteryThresholdReached:
            return "battery"
        case .switchedToACPower:
            return "AC power"
        case .signal:
            return "signal"
        case .error:
            return "error"
        }
    }

    private func fit(_ value: String, width: Int) -> String {
        if value.count > width {
            let endIndex = value.index(value.startIndex, offsetBy: max(0, width - 1))
            return String(value[..<endIndex]) + "~"
        }

        return value.padding(toLength: width, withPad: " ", startingAt: 0)
    }
}
