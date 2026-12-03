import Foundation

private struct PowerStateSignature: Equatable {
    let powerSource: String
    let isCharging: Bool
    let isOnBattery: Bool

    init(sample: BatterySample) {
        self.powerSource = sample.powerSource
        self.isCharging = sample.isCharging
        self.isOnBattery = sample.isOnBattery
    }
}

final class TrackerService: @unchecked Sendable {
    private let store: BattLensStore
    private let interval: TimeInterval
    private let duration: TimeInterval?
    private let verbose: Bool
    private var powerObserver: SystemPowerObserver?
    private var powerSourceObserver: PowerSourceObserver?
    private var sampleTimer: Timer?
    private var durationTimer: Timer?
    private var signalSources: [DispatchSourceSignal] = []
    private var awakeStartedAt: Date?
    private var lastPowerState: PowerStateSignature?
    private var isStopping = false

    init(store: BattLensStore, interval: TimeInterval, duration: TimeInterval?, verbose: Bool) {
        self.store = store
        self.interval = interval
        self.duration = duration
        self.verbose = verbose
    }

    func run() throws {
        let now = Date()
        awakeStartedAt = now
        try sample(at: now)
        try persistState(at: now)

        #if os(Linux)
        powerObserver = SystemPowerObserver(
            onSleep: { [weak self] in self?.handleSleep() },
            onWake: { [weak self] in self?.handleWake() },
            onMissedSuspend: { [weak self] sleptAt, wokeAt in
                self?.handleMissedSuspend(sleptAt: sleptAt, wokeAt: wokeAt)
            },
            onTick: { [weak self] in self?.handlePowerSourceChange() }
        )
        #else
        powerObserver = SystemPowerObserver(
            onSleep: { [weak self] in self?.handleSleep() },
            onWake: { [weak self] in self?.handleWake() }
        )
        #endif
        try powerObserver?.start()

        powerSourceObserver = PowerSourceObserver(
            onChange: { [weak self] in self?.handlePowerSourceChange() }
        )
        try powerSourceObserver?.start()

        installSampleTimer()
        installDurationTimer()
        installSignalHandlers()

        if verbose {
            Console.info("Tracking to \(store.rootURL.path)")
        }

        RunLoop.current.run()
    }

    private func handleSleep() {
        let now = Date()

        do {
            try sample(at: now)
            try closeAwakeSpan(at: now)
            try persistState(at: now)
            if verbose {
                Console.info("[\(Formatters.timestamp.string(from: now))] system sleeping")
            }
        } catch {
            Console.error("battlens: \(error.localizedDescription)")
        }
    }

    private func handleWake() {
        let now = Date()

        do {
            awakeStartedAt = now
            try sample(at: now)
            try persistState(at: now)
            if verbose {
                Console.info("[\(Formatters.timestamp.string(from: now))] system woke")
            }
        } catch {
            Console.error("battlens: \(error.localizedDescription)")
        }
    }

    /// Handles a suspend found after the fact, with no sample from before it.
    /// The last periodic sample stands in for the pre-sleep level.
    private func handleMissedSuspend(sleptAt: Date, wokeAt: Date) {
        guard !isStopping else {
            return
        }

        do {
            var resumeAt = wokeAt
            if let start = awakeStartedAt {
                // Never end a span before it starts, even if the wall clock moved.
                let end = max(start, min(sleptAt, wokeAt))
                try closeAwakeSpan(at: end)
                resumeAt = max(wokeAt, end)
            }
            awakeStartedAt = resumeAt

            let now = Date()
            try sample(at: now)
            try persistState(at: now)
            if verbose {
                let sleptFor = Int(wokeAt.timeIntervalSince(sleptAt).rounded())
                Console.info("[\(Formatters.timestamp.string(from: now))] system woke (missed suspend, slept about \(sleptFor) s)")
            }
        } catch {
            Console.error("battlens: \(error.localizedDescription)")
        }
    }

    private func handlePowerSourceChange() {
        guard !isStopping else {
            return
        }

        let now = Date()

        do {
            let snapshot = try BatteryReader.readSnapshot(now: now)
            let powerState = PowerStateSignature(sample: snapshot)

            guard powerState != lastPowerState else {
                return
            }

            try store.appendSample(snapshot)
            lastPowerState = powerState
            try persistState(at: now)

            if verbose {
                let chargingState = snapshot.isCharging ? "charging" : "not charging"
                Console.info("[\(Formatters.timestamp.string(from: now))] power source changed to \(snapshot.powerSource) (\(chargingState))")
            }
        } catch {
            Console.error("battlens: \(error.localizedDescription)")
        }
    }

    private func installSampleTimer() {
        sampleTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            guard let self else { return }
            do {
                let now = Date()
                try self.sample(at: now)
                try self.persistState(at: now)
            } catch {
                Console.error("battlens: \(error.localizedDescription)")
            }
        }
    }

    private func installDurationTimer() {
        guard let duration else {
            return
        }

        durationTimer = Timer.scheduledTimer(withTimeInterval: duration, repeats: false) { [weak self] _ in
            self?.shutdown(reason: "duration reached")
        }
    }

    private func installSignalHandlers() {
        signal(SIGINT, SIG_IGN)
        signal(SIGTERM, SIG_IGN)

        for signalValue in [SIGINT, SIGTERM] {
            let source = DispatchSource.makeSignalSource(signal: signalValue, queue: DispatchQueue.main)
            source.setEventHandler { [weak self] in
                self?.shutdown(reason: "signal")
            }
            source.resume()
            signalSources.append(source)
        }
    }

    private func shutdown(reason: String) {
        guard !isStopping else {
            return
        }

        isStopping = true
        let now = Date()

        do {
            try sample(at: now)
            try closeAwakeSpan(at: now)
            try store.clearState()
        } catch {
            Console.error("battlens: \(error.localizedDescription)")
        }

        if verbose {
            Console.info("[\(Formatters.timestamp.string(from: now))] stopping (\(reason))")
        }

        sampleTimer?.invalidate()
        sampleTimer = nil
        durationTimer?.invalidate()
        durationTimer = nil
        signalSources.forEach { $0.cancel() }
        signalSources.removeAll()
        powerObserver?.stop()
        powerObserver = nil
        powerSourceObserver?.stop()
        powerSourceObserver = nil
        exit(EXIT_SUCCESS)
    }

    @discardableResult
    private func sample(at date: Date) throws -> BatterySample {
        let snapshot = try BatteryReader.readSnapshot(now: date)
        try store.appendSample(snapshot)
        lastPowerState = PowerStateSignature(sample: snapshot)
        return snapshot
    }

    private func closeAwakeSpan(at end: Date) throws {
        guard let awakeStartedAt else {
            return
        }

        try store.appendAwakeSpan(AwakeSpan(start: awakeStartedAt, end: end))
        self.awakeStartedAt = nil
    }

    private func persistState(at date: Date) throws {
        let state = TrackerState(
            activeAwakeStart: awakeStartedAt,
            lastSampleAt: date,
            sampleInterval: interval,
            trackerPID: getpid(),
            updatedAt: date
        )
        try store.saveState(state)
    }
}
