import Foundation

struct WorkloadReportRenderer {
    let runs: [WorkloadRun]
    let contexts: [WorkloadSystemContext]
    let now: Date

    init(runs: [WorkloadRun], contexts: [WorkloadSystemContext] = [], now: Date) {
        self.runs = runs
        self.contexts = contexts
        self.now = now
    }

    func render(days: Int, limit: Int, profileName: String? = nil, includeID: Bool = false) -> String {
        let recentRuns = filteredRuns(days: days, profileName: profileName)
            .prefix(max(0, limit))

        var lines = ["Recent workload tests", ""]

        guard !recentRuns.isEmpty else {
            lines.append("No workload tests recorded yet. Run `battlens test --profile office --duration 1h --stop-at 20` to start one.")
            return lines.joined(separator: "\n")
        }

        if let summary = summaryLine(for: Array(recentRuns)) {
            lines.append(summary)
            lines.append("")
        }

        lines.append(header(includeID: includeID))

        for run in recentRuns {
            lines.append(row(for: run, includeID: includeID))
        }

        return lines.joined(separator: "\n")
    }

    private func filteredRuns(days: Int, profileName: String?) -> [WorkloadRun] {
        let normalizedProfileName = profileName?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let sortedRuns = runs.sorted { lhs, rhs in
            if lhs.startedAt == rhs.startedAt {
                return lhs.profileName < rhs.profileName
            }

            return lhs.startedAt > rhs.startedAt
        }

        guard days > 0 else {
            return sortedRuns.filter { run in profileMatches(run, normalizedProfileName: normalizedProfileName) }
        }

        let start = Calendar.current.date(byAdding: .day, value: -days, to: now) ?? now.addingTimeInterval(-Double(days) * 86_400)
        return sortedRuns.filter {
            $0.startedAt >= start && $0.startedAt <= now && profileMatches($0, normalizedProfileName: normalizedProfileName)
        }
    }

    private func profileMatches(_ run: WorkloadRun, normalizedProfileName: String?) -> Bool {
        guard let normalizedProfileName, !normalizedProfileName.isEmpty else {
            return true
        }

        return run.profileName.lowercased() == normalizedProfileName
    }

    private func header(includeID: Bool) -> String {
        let columns = [
            includeID ? fit("ID", width: 8) : nil,
            fit("Profile", width: 12),
            fit("When", width: 13),
            fit("Duration", width: 8),
            fit("Battery", width: 14),
            fit("Drain/hr", width: 9),
            fit("Runtime", width: 9),
            fit("Thermal", width: 8),
            "Stop"
        ].compactMap { $0 }

        return columns.joined(separator: " ")
    }

    private func row(for run: WorkloadRun, includeID: Bool) -> String {
        let columns = [
            includeID ? fit(shortRunID(run.id), width: 8) : nil,
            fit(run.profileName, width: 12),
            fit(Formatters.shortDateTime.string(from: run.startedAt), width: 13),
            fit(durationText(for: run), width: 8),
            fit(batteryText(for: run), width: 14),
            fit(drainText(for: run), width: 9),
            fit(runtimeText(for: run), width: 9),
            fit(thermalText(for: run), width: 8),
            stopText(for: run)
        ].compactMap { $0 }

        return columns.joined(separator: " ")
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

    private func thermalText(for run: WorkloadRun) -> String {
        latestContext(for: run)?.thermalState ?? "n/a"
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

    private func latestContext(for run: WorkloadRun) -> WorkloadSystemContext? {
        contexts
            .filter { $0.runID == run.id }
            .sorted { $0.capturedAt > $1.capturedAt }
            .first
    }

    private func shortRunID(_ id: UUID) -> String {
        String(id.uuidString.prefix(8)).lowercased()
    }

    private func summaryLine(for runs: [WorkloadRun]) -> String? {
        let measurableRuns = runs.filter {
            $0.status == .completed
                && $0.summary?.averageDrainPercentPerHour != nil
                && $0.summary?.estimatedFullBatteryRuntime != nil
        }

        guard !measurableRuns.isEmpty else {
            return nil
        }

        let averageDrain = measurableRuns.compactMap { $0.summary?.averageDrainPercentPerHour }.reduce(0, +) / Double(measurableRuns.count)
        let averageRuntime = measurableRuns.compactMap { $0.summary?.estimatedFullBatteryRuntime }.reduce(0, +) / Double(measurableRuns.count)

        return "Summary: \(measurableRuns.count) completed measurable run\(measurableRuns.count == 1 ? "" : "s"), avg drain \(String(format: "%.1f%%/hr", averageDrain)), avg runtime \(formatDuration(averageRuntime))"
    }
}
