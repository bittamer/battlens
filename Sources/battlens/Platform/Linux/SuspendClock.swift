import Foundation
#if os(Linux)
import Glibc
#endif

/// Detects suspends from the gap between two kernel clocks.
///
/// `CLOCK_MONOTONIC` stops while the machine is suspended and `CLOCK_BOOTTIME`
/// keeps counting, so their difference grows by the length of every suspend,
/// whether or not logind announced it. The arithmetic is unguarded so its
/// tests run on macOS too. Only the clock reads are Linux-specific.
enum SuspendClock {
    /// A growth smaller than this is clock jitter, not a suspend.
    static let threshold: TimeInterval = 1

    /// Works out the sleep and wake edges from two readings of the suspended
    /// total.
    ///
    /// - Parameters:
    ///   - previousSuspended: `suspendedSeconds()` at the last check.
    ///   - currentSuspended: `suspendedSeconds()` now.
    ///   - now: wall time of the current check.
    ///   - lastKnownAwake: the last wall time the caller knows it was awake.
    ///     `sleptAt` never goes earlier than this.
    /// - Returns: nil when the machine did not sleep since the last check.
    ///   Otherwise `wokeAt` is `now` and `sleptAt` is `now` minus the time
    ///   spent suspended, clamped to `lastKnownAwake...now`.
    static func detectSuspend(
        previousSuspended: TimeInterval,
        currentSuspended: TimeInterval,
        now: Date,
        lastKnownAwake: Date?
    ) -> (sleptAt: Date, wokeAt: Date)? {
        let delta = currentSuspended - previousSuspended
        guard delta.isFinite, delta >= threshold else {
            return nil
        }

        var sleptAt = now.addingTimeInterval(-delta)
        if let lastKnownAwake, sleptAt < lastKnownAwake {
            sleptAt = lastKnownAwake
        }
        // A wall clock that stepped backwards can put lastKnownAwake after now.
        if sleptAt > now {
            sleptAt = now
        }
        return (sleptAt, now)
    }

    /// The observer's running state: the suspended total at the last check
    /// and the wall time it was last known to be awake.
    ///
    /// logind and the clock both see every announced suspend. The rule that
    /// keeps them from reporting it twice lives here so it can be tested:
    /// while logind has announced a sleep the clock stays quiet, and logind's
    /// wake moves the baseline past the suspend.
    struct Baseline {
        private(set) var lastSuspended: TimeInterval
        private(set) var lastAwakeAt: Date

        init(suspended: TimeInterval, now: Date) {
            lastSuspended = suspended
            lastAwakeAt = now
        }

        /// Call on logind's wake signal.
        mutating func reset(suspended: TimeInterval, now: Date) {
            self = Baseline(suspended: suspended, now: now)
        }

        /// Call on every tick. Returns the edges of a suspend nobody reported.
        mutating func check(
            suspended: TimeInterval,
            now: Date,
            sleepAnnounced: Bool
        ) -> (sleptAt: Date, wokeAt: Date)? {
            guard !sleepAnnounced else {
                return nil
            }
            let edges = SuspendClock.detectSuspend(
                previousSuspended: lastSuspended,
                currentSuspended: suspended,
                now: now,
                lastKnownAwake: lastAwakeAt
            )
            reset(suspended: suspended, now: now)
            return edges
        }
    }

    #if os(Linux)
    /// Seconds this boot has spent suspended: `CLOCK_BOOTTIME - CLOCK_MONOTONIC`.
    static func suspendedSeconds() -> TimeInterval {
        // Read monotonic on both sides of boottime so a suspend between the
        // two reads cannot be counted, then use the midpoint.
        let monotonicBefore = read(CLOCK_MONOTONIC)
        let boottime = read(CLOCK_BOOTTIME)
        let monotonicAfter = read(CLOCK_MONOTONIC)
        return boottime - (monotonicBefore + monotonicAfter) / 2
    }

    private static func read(_ clock: clockid_t) -> TimeInterval {
        var spec = timespec()
        clock_gettime(clock, &spec)
        return TimeInterval(spec.tv_sec) + TimeInterval(spec.tv_nsec) / 1_000_000_000
    }
    #endif
}
