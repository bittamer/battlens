#if os(Linux)
import Foundation

/// Placeholder until the logind and suspend-clock monitors land.
/// `start()` does nothing so `track` still runs its timer loop.
final class SystemPowerObserver {
    private let onSleep: () -> Void
    private let onWake: () -> Void

    init(onSleep: @escaping () -> Void, onWake: @escaping () -> Void) {
        self.onSleep = onSleep
        self.onWake = onWake
    }

    func start() throws {}

    func stop() {}
}

/// Placeholder until the netlink uevent monitor lands.
/// `start()` does nothing so `track` still runs its timer loop.
final class PowerSourceObserver {
    private let onChange: () -> Void

    init(onChange: @escaping () -> Void) {
        self.onChange = onChange
    }

    func start() throws {}

    func stop() {}
}
#endif
