#if os(Linux)
import CBattLensLinux
import Foundation
import Glibc

/// Reports sleep and wake on Linux from two sources.
///
/// logind's `PrepareForSleep` gives exact edges and, through the delay lock,
/// time to record a sample before the machine sleeps. A 30-second check of
/// the suspend clock catches suspends logind never announced, such as
/// `rtcwake`, and carries the job alone when there is no logind.
///
/// The same check calls `onTick`, which the tracker uses to re-read the power
/// state in case firmware changed it without a uevent.
final class SystemPowerObserver {
    static let tickInterval: Int = 30

    private let onSleep: () -> Void
    private let onWake: () -> Void
    private let onMissedSuspend: (Date, Date) -> Void
    private let onTick: () -> Void

    private var logind: LogindSleepMonitor?
    private var tickSource: DispatchSourceRead?
    private var baseline = SuspendClock.Baseline(suspended: 0, now: Date())

    init(
        onSleep: @escaping () -> Void,
        onWake: @escaping () -> Void,
        onMissedSuspend: @escaping (Date, Date) -> Void = { _, _ in },
        onTick: @escaping () -> Void = {}
    ) {
        self.onSleep = onSleep
        self.onWake = onWake
        self.onMissedSuspend = onMissedSuspend
        self.onTick = onTick
    }

    deinit {
        stop()
    }

    func start() throws {
        resetSuspendClock()

        do {
            try startTicking()
        } catch {
            Console.error("battlens: \(error.localizedDescription); suspends logind does not announce will go unnoticed")
        }

        let monitor = LogindSleepMonitor(
            onSleep: { [weak self] in self?.onSleep() },
            onWake: { [weak self] in self?.handleLogindWake() },
            onDisconnect: { [weak self] in self?.logind = nil }
        )
        do {
            try monitor.start()
            logind = monitor
        } catch {
            Console.error("battlens: logind unavailable (\(error.localizedDescription)); detecting sleep from the suspend clock only")
        }
    }

    func stop() {
        logind?.stop()
        logind = nil
        tickSource?.cancel()
        tickSource = nil
    }

    private func handleLogindWake() {
        // logind already reported this suspend. Move the baseline past it so
        // the next clock check does not report it again.
        resetSuspendClock()
        onWake()
    }

    private func resetSuspendClock() {
        baseline.reset(suspended: SuspendClock.suspendedSeconds(), now: Date())
    }

    // MARK: - Suspend clock

    /// One `timerfd` on `CLOCK_BOOTTIME`. A deadline that passes during
    /// suspend fires as soon as the kernel resumes, so the check runs at wake.
    private func startTicking() throws {
        let descriptor = timerfd_create(CLOCK_BOOTTIME, Int32(TFD_CLOEXEC) | Int32(TFD_NONBLOCK))
        guard descriptor >= 0 else {
            throw BattLensError.message("timerfd_create failed: \(String(cString: strerror(errno)))")
        }

        var schedule = itimerspec()
        schedule.it_value.tv_sec = Self.tickInterval
        schedule.it_interval.tv_sec = Self.tickInterval
        guard timerfd_settime(descriptor, 0, &schedule, nil) == 0 else {
            let message = String(cString: strerror(errno))
            close(descriptor)
            throw BattLensError.message("timerfd_settime failed: \(message)")
        }

        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: .main)
        source.setEventHandler { [weak self] in
            var expirations: UInt64 = 0
            let count = read(descriptor, &expirations, MemoryLayout<UInt64>.size)
            guard count == MemoryLayout<UInt64>.size else {
                return
            }
            self?.tick()
        }
        source.setCancelHandler {
            close(descriptor)
        }
        tickSource = source
        source.resume()
    }

    private func tick() {
        let now = Date()
        let suspended = SuspendClock.suspendedSeconds()

        let sleepAnnounced = logind?.sleepAnnounced == true
        let delta = suspended - baseline.lastSuspended
        let edges = baseline.check(suspended: suspended, now: now, sleepAnnounced: sleepAnnounced)

        if sleepAnnounced {
            // Between PrepareForSleep(true) and (false). The wake signal resets
            // the baseline, so the clock leaves this suspend to logind.
            DebugLog.log("tick: suspended total \(Self.format(suspended)) s, sleep announced by logind, clock check skipped")
        } else {
            DebugLog.log("tick: suspended total \(Self.format(suspended)) s, \(Self.format(delta)) s since last check")
        }

        if let edges {
            DebugLog.log(
                "suspend clock: missed suspend of \(Self.format(delta)) s, "
                    + "slept \(Formatters.timestamp.string(from: edges.sleptAt)), woke \(Formatters.timestamp.string(from: edges.wokeAt))"
            )
            onMissedSuspend(edges.sleptAt, edges.wokeAt)
        }

        onTick()
    }

    private static func format(_ seconds: TimeInterval) -> String {
        String(format: "%.3f", seconds)
    }
}

/// Calls `onChange` when the kernel reports a `power_supply` uevent, such as
/// the charger connecting. If the netlink socket is unavailable, the
/// 30-second tick in `SystemPowerObserver` still catches the change.
final class PowerSourceObserver {
    private let onChange: () -> Void
    private var monitor: UeventMonitor?

    init(onChange: @escaping () -> Void) {
        self.onChange = onChange
    }

    func start() throws {
        let monitor = UeventMonitor(onChange: { [weak self] in self?.onChange() })
        do {
            try monitor.start()
            self.monitor = monitor
        } catch {
            Console.error("battlens: \(error.localizedDescription); power-source changes will show up within 30 seconds instead")
        }
    }

    func stop() {
        monitor?.stop()
        monitor = nil
    }
}
#endif
