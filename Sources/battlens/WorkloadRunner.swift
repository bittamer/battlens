import Foundation

struct WorkloadTestOptions: Equatable {
    let profile: WorkloadProfile
    let requestedDuration: TimeInterval
    let sampleInterval: TimeInterval
    let stopAtBatteryLevel: Double
    let allowPluggedIn: Bool
    let verbose: Bool
    let networkMode: WorkloadNetworkMode

    init(
        profile: WorkloadProfile,
        requestedDuration: TimeInterval,
        sampleInterval: TimeInterval,
        stopAtBatteryLevel: Double,
        allowPluggedIn: Bool,
        verbose: Bool,
        networkMode: WorkloadNetworkMode = .off
    ) {
        self.profile = profile
        self.requestedDuration = requestedDuration
        self.sampleInterval = sampleInterval
        self.stopAtBatteryLevel = stopAtBatteryLevel
        self.allowPluggedIn = allowPluggedIn
        self.verbose = verbose
        self.networkMode = networkMode
    }

    var validationErrors: [String] {
        var errors = profile.validationErrors

        if requestedDuration <= 0 {
            errors.append("Duration must be greater than 0.")
        }

        if sampleInterval <= 0 {
            errors.append("Sample interval must be greater than 0.")
        }

        if stopAtBatteryLevel < 5 || stopAtBatteryLevel > 95 {
            errors.append("Stop battery level must be between 5 and 95.")
        }

        return errors
    }
}

enum WorkloadNetworkMode: String, Codable, Equatable {
    case off
    case cached

    static func parse(_ rawValue: String?) throws -> WorkloadNetworkMode {
        guard let rawValue else {
            return .off
        }

        let normalizedValue = rawValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let mode = WorkloadNetworkMode(rawValue: normalizedValue) else {
            throw BattLensError.message("Option --network expects off or cached.")
        }

        return mode
    }
}

struct WorkloadTestResult {
    let run: WorkloadRun
    let samples: [BatterySample]
}

final class WorkloadRunner {
    typealias BatterySnapshotReader = (Date) throws -> BatterySample
    typealias SystemContextReader = (UUID, WorkloadContextCapturePoint, Date, BatterySample?) -> WorkloadSystemContext
    typealias OutputWriter = (String) -> Void

    private let store: BattLensStore
    private let options: WorkloadTestOptions
    private let batteryReader: BatterySnapshotReader
    private let systemContextReader: SystemContextReader
    private let outputWriter: OutputWriter
    private let shouldInstallSignalHandlers: Bool
    private let stopToken = WorkloadStopToken()
    private var signalSources: [DispatchSourceSignal] = []

    init(
        store: BattLensStore,
        options: WorkloadTestOptions,
        batteryReader: @escaping BatterySnapshotReader = { try BatteryReader.readSnapshot(now: $0) },
        systemContextReader: @escaping SystemContextReader = { runID, capturePoint, date, sample in
            WorkloadSystemContext.capture(runID: runID, capturePoint: capturePoint, now: date, sample: sample)
        },
        outputWriter: @escaping OutputWriter = { Console.info($0) },
        installSignalHandlers: Bool = true
    ) {
        self.store = store
        self.options = options
        self.batteryReader = batteryReader
        self.systemContextReader = systemContextReader
        self.outputWriter = outputWriter
        self.shouldInstallSignalHandlers = installSignalHandlers
    }

    func run() throws -> WorkloadTestResult {
        let validationErrors = options.validationErrors
        guard validationErrors.isEmpty else {
            throw BattLensError.message(validationErrors.joined(separator: " "))
        }

        let startedAt = Date()
        let runID = UUID()
        var samples: [BatterySample] = []
        var latestSample = try batteryReader(startedAt)

        guard latestSample.isOnBattery || options.allowPluggedIn else {
            throw BattLensError.message(
                "Workload tests run on battery by default. Unplug the \(PlatformInfo.computerNoun) or pass --allow-plugged-in for development."
            )
        }

        let tempDirectory = WorkloadPrimitives.tempDirectory(rootURL: store.rootURL)
        let cacheDirectory = WorkloadPrimitives.cacheDirectory(rootURL: store.rootURL)
        try WorkloadPrimitives.prepareTempDirectory(tempDirectory)
        defer {
            try? WorkloadPrimitives.cleanupTempDirectory(tempDirectory)
            uninstallSignalHandlers()
        }

        if shouldInstallSignalHandlers {
            installSignalHandlers()
        }

        let startedRun = WorkloadRun(
            id: runID,
            profileName: options.profile.name,
            startedAt: startedAt,
            endedAt: nil,
            status: .started,
            stopReason: nil,
            requestedDuration: options.requestedDuration,
            sampleInterval: options.sampleInterval,
            stopAtBatteryLevel: options.stopAtBatteryLevel,
            allowPluggedIn: options.allowPluggedIn,
            startBatteryLevel: latestSample.level,
            endBatteryLevel: nil,
            summary: nil
        )
        try store.appendWorkloadRun(startedRun)
        try appendEvent(runID: runID, kind: .runStarted, message: "Started \(options.profile.name) workload", batteryLevel: latestSample.level)
        try store.appendSample(latestSample)
        try appendEvent(runID: runID, kind: .sample, message: "Sampled battery", batteryLevel: latestSample.level)
        samples.append(latestSample)
        let startContext = try appendContext(runID: runID, capturePoint: .start, sample: latestSample)
        var lastThermalState = startContext.thermalState

        do {
            if options.verbose {
                outputWriter("Started \(options.profile.name) workload test at \(String(format: "%.1f%%", latestSample.level)).")
            }

            var stopReason: WorkloadStopReason?
            var lastSampleAt = latestSample.timestamp
            let deadline = startedAt.addingTimeInterval(options.requestedDuration)

            while stopReason == nil {
                for phase in options.profile.phases {
                    guard shouldRun(phase) else {
                        continue
                    }

                    stopReason = stopReasonToApply(latestSample: latestSample, deadline: deadline)
                    guard stopReason == nil else {
                        break
                    }

                    if Date() >= lastSampleAt.addingTimeInterval(options.sampleInterval) {
                        latestSample = try sample(runID: runID, at: Date(), samples: &samples)
                        lastSampleAt = latestSample.timestamp
                        stopReason = stopReasonToApply(latestSample: latestSample, deadline: deadline)
                        guard stopReason == nil else {
                            break
                        }
                    }

                    let remainingDuration = deadline.timeIntervalSinceNow
                    guard remainingDuration > 0 else {
                        stopReason = .durationReached
                        break
                    }

                    let phaseToRun = phase.limited(to: min(phase.duration, remainingDuration))
                    try appendEvent(runID: runID, kind: .phaseStarted, message: "Started phase: \(phase.label)", batteryLevel: latestSample.level)

                    if options.verbose {
                        outputWriter("Phase: \(phase.label) (\(formatDuration(phaseToRun.duration)))")
                    }

                    let result = try WorkloadPrimitives.execute(
                        phaseToRun,
                        tempDirectory: tempDirectory,
                        cacheDirectory: cacheDirectory,
                        stopToken: stopToken
                    )

                    try appendEvent(
                        runID: runID,
                        kind: .phaseCompleted,
                        message: completedMessage(for: result),
                        batteryLevel: latestSample.level
                    )
                    for warning in result.warnings {
                        try appendEvent(runID: runID, kind: .warning, message: warning, batteryLevel: latestSample.level)
                    }

                    latestSample = try sample(runID: runID, at: Date(), samples: &samples)
                    let phaseContext = systemContextReader(runID, .phase, Date(), latestSample)
                    if phaseContext.thermalState != lastThermalState {
                        try store.appendWorkloadContext(phaseContext)
                        lastThermalState = phaseContext.thermalState
                    }

                    lastSampleAt = latestSample.timestamp
                    stopReason = stopReasonToApply(latestSample: latestSample, deadline: deadline)

                    if stopReason != nil {
                        break
                    }
                }
            }

            let endedAt = Date()
            if latestSample.timestamp < endedAt {
                latestSample = try sample(runID: runID, at: endedAt, samples: &samples)
            }

            let resolvedStopReason = stopReason ?? .durationReached
            let status: WorkloadRunStatus = resolvedStopReason == .signal ? .interrupted : .completed
            _ = try appendContext(runID: runID, capturePoint: .end, sample: latestSample)
            let completedRun = makeFinalRun(
                id: runID,
                startedAt: startedAt,
                endedAt: endedAt,
                status: status,
                stopReason: resolvedStopReason,
                samples: samples,
                latestSample: latestSample
            )

            try store.updateWorkloadRun(completedRun)
            try appendEvent(
                runID: runID,
                kind: .runCompleted,
                message: "Completed workload test: \(resolvedStopReason.displayText)",
                batteryLevel: latestSample.level
            )

            return WorkloadTestResult(run: completedRun, samples: samples)
        } catch {
            _ = try? appendContext(runID: runID, capturePoint: .failed, sample: latestSample)
            let failedRun = makeFinalRun(
                id: runID,
                startedAt: startedAt,
                endedAt: Date(),
                status: .failed,
                stopReason: .error,
                samples: samples,
                latestSample: latestSample
            )
            try? store.updateWorkloadRun(failedRun)
            try? appendEvent(runID: runID, kind: .error, message: error.localizedDescription, batteryLevel: latestSample.level)
            throw error
        }
    }

    private func sample(runID: UUID, at date: Date, samples: inout [BatterySample]) throws -> BatterySample {
        let sample = try batteryReader(date)
        try store.appendSample(sample)
        try appendEvent(runID: runID, kind: .sample, message: "Sampled battery", batteryLevel: sample.level)
        samples.append(sample)

        if options.verbose {
            outputWriter("[\(Formatters.timestamp.string(from: sample.timestamp))] battery \(String(format: "%.1f%%", sample.level)) \(sample.powerSource)")
        }

        return sample
    }

    private func stopReasonToApply(latestSample: BatterySample, deadline: Date) -> WorkloadStopReason? {
        if stopToken.isStopRequested {
            return .signal
        }

        if Date() >= deadline {
            return .durationReached
        }

        if latestSample.level <= options.stopAtBatteryLevel {
            return .batteryThresholdReached
        }

        if !latestSample.isOnBattery && !options.allowPluggedIn {
            return .switchedToACPower
        }

        return nil
    }

    private func shouldRun(_ phase: WorkloadPhase) -> Bool {
        if phase.kind == .cachedNetwork && options.networkMode == .off {
            return false
        }

        return true
    }

    private func appendEvent(
        runID: UUID,
        kind: WorkloadEventKind,
        message: String,
        batteryLevel: Double?
    ) throws {
        try store.appendWorkloadEvent(
            WorkloadEvent(
                id: UUID(),
                runID: runID,
                timestamp: Date(),
                kind: kind,
                message: message,
                batteryLevel: batteryLevel
            )
        )
    }

    @discardableResult
    private func appendContext(
        runID: UUID,
        capturePoint: WorkloadContextCapturePoint,
        sample: BatterySample?
    ) throws -> WorkloadSystemContext {
        let context = systemContextReader(runID, capturePoint, Date(), sample)
        try store.appendWorkloadContext(context)
        return context
    }

    private func completedMessage(for result: WorkloadPrimitiveResult) -> String {
        let workParts = [
            result.recordsProcessed > 0 ? "\(result.recordsProcessed) records" : nil,
            result.bytesRead > 0 ? "\(result.bytesRead) bytes read" : nil,
            result.bytesWritten > 0 ? "\(result.bytesWritten) bytes written" : nil,
            result.bytesAllocated > 0 ? "\(result.bytesAllocated) bytes allocated" : nil
        ].compactMap { $0 }
        var allWorkParts = workParts
        if result.phaseKind == .cachedNetwork {
            allWorkParts.append("\(result.networkFailures) network failures")
        }

        let suffix = allWorkParts.isEmpty ? "" : " (\(allWorkParts.joined(separator: ", ")))"
        return "Completed phase: \(result.label) in \(formatDuration(result.elapsedDuration))\(suffix)"
    }

    private func makeFinalRun(
        id: UUID,
        startedAt: Date,
        endedAt: Date,
        status: WorkloadRunStatus,
        stopReason: WorkloadStopReason,
        samples: [BatterySample],
        latestSample: BatterySample
    ) -> WorkloadRun {
        let summary = WorkloadRunSummary.calculate(
            startedAt: startedAt,
            endedAt: endedAt,
            startBatteryLevel: samples.first?.level,
            endBatteryLevel: latestSample.level,
            sampleCount: samples.count
        )

        return WorkloadRun(
            id: id,
            profileName: options.profile.name,
            startedAt: startedAt,
            endedAt: endedAt,
            status: status,
            stopReason: stopReason,
            requestedDuration: options.requestedDuration,
            sampleInterval: options.sampleInterval,
            stopAtBatteryLevel: options.stopAtBatteryLevel,
            allowPluggedIn: options.allowPluggedIn,
            startBatteryLevel: samples.first?.level,
            endBatteryLevel: latestSample.level,
            summary: summary
        )
    }

    private func installSignalHandlers() {
        signal(SIGINT, SIG_IGN)
        signal(SIGTERM, SIG_IGN)

        for signalValue in [SIGINT, SIGTERM] {
            let source = DispatchSource.makeSignalSource(signal: signalValue, queue: DispatchQueue.global(qos: .userInitiated))
            source.setEventHandler { [weak self] in
                self?.stopToken.requestStop()
            }
            source.resume()
            signalSources.append(source)
        }
    }

    private func uninstallSignalHandlers() {
        signalSources.forEach { $0.cancel() }
        signalSources.removeAll()

        if shouldInstallSignalHandlers {
            signal(SIGINT, SIG_DFL)
            signal(SIGTERM, SIG_DFL)
        }
    }
}

enum WorkloadTestSummaryRenderer {
    static func render(result: WorkloadTestResult, dataDirectory: URL) -> String {
        let run = result.run
        var lines: [String] = []

        lines.append("BattLens workload test complete")
        lines.append("")
        lines.append("Profile: \(run.profileName)")
        lines.append("Started: \(Formatters.timestamp.string(from: run.startedAt))")

        if let endedAt = run.endedAt {
            lines.append("Ended: \(Formatters.timestamp.string(from: endedAt))")
        }

        if let summary = run.summary {
            lines.append("Duration: \(formatDuration(summary.elapsedDuration))")
        }

        if let start = run.startBatteryLevel, let end = run.endBatteryLevel {
            lines.append("Battery: \(String(format: "%.1f", start))% -> \(String(format: "%.1f", end))% (\(String(format: "-%.1f", max(0, start - end)))%)")
        }

        if let summary = run.summary {
            lines.append("Drain rate: \(summary.averageDrainPercentPerHour.map { String(format: "%.1f%% / hour", $0) } ?? "n/a")")
            lines.append("Estimated full-battery runtime: \(summary.estimatedFullBatteryRuntime.map(formatDuration) ?? "n/a")")
        }

        lines.append("Stop reason: \(run.stopReason?.displayText ?? "unknown")")
        lines.append("Data: \(dataDirectory.path)")

        return lines.joined(separator: "\n")
    }
}

private extension WorkloadPhase {
    func limited(to requestedDuration: TimeInterval) -> WorkloadPhase {
        WorkloadPhase(
            label: label,
            kind: kind,
            duration: max(0.001, min(duration, requestedDuration)),
            intensity: intensity,
            workerFraction: workerFraction,
            workerCount: workerCount,
            megabytes: megabytes,
            recordCount: recordCount
        )
    }
}
