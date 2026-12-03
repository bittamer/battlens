#if os(Linux)
import CBattLensLinux
import Foundation
import Glibc

/// Follows logind's `PrepareForSleep` signal and holds a `sleep` delay
/// inhibitor, so the tracker can record a sample before the machine sleeps.
///
/// Every sd-bus call here is non-variadic. All callbacks run on the main
/// queue, from a Dispatch read source on the bus descriptor.
final class LogindSleepMonitor {
    /// Connects to this D-Bus address instead of the system bus. For testing
    /// against a fake logind on a private bus; leave unset in normal use.
    static let busAddressVariable = "BATTLENS_LOGIND_BUS_ADDRESS"

    private static let destination = "org.freedesktop.login1"
    private static let objectPath = "/org/freedesktop/login1"
    private static let interface = "org.freedesktop.login1.Manager"
    private static let matchRule =
        "type='signal',sender='org.freedesktop.login1',path='/org/freedesktop/login1',"
        + "interface='org.freedesktop.login1.Manager',member='PrepareForSleep'"
    private static let inhibitArguments = ["sleep", "battlens", "Record a battery sample before sleep", "delay"]
    /// Upper bound on the blocking `Inhibit` call, in microseconds.
    private static let inhibitTimeout: UInt64 = 5_000_000

    private let busAddress: String?
    private let onSleep: () -> Void
    private let onWake: () -> Void
    private let onDisconnect: () -> Void

    private var bus: OpaquePointer?
    private var slot: OpaquePointer?
    private var source: DispatchSourceRead?
    private var lockDescriptor: Int32 = -1
    private var hasReportedInhibitFailure = false

    /// True between `PrepareForSleep(true)` and `PrepareForSleep(false)`.
    private(set) var sleepAnnounced = false

    init(
        busAddress: String? = LogindSleepMonitor.configuredBusAddress(),
        onSleep: @escaping () -> Void,
        onWake: @escaping () -> Void,
        onDisconnect: @escaping () -> Void
    ) {
        self.busAddress = busAddress
        self.onSleep = onSleep
        self.onWake = onWake
        self.onDisconnect = onDisconnect
    }

    deinit {
        stop()
    }

    static func configuredBusAddress(environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        guard let address = environment[busAddressVariable], !address.isEmpty else {
            return nil
        }
        return address
    }

    /// Connects, subscribes, and takes the delay lock. Throws if there is no
    /// bus or the subscription fails. A refused lock is not an error.
    func start() throws {
        guard bus == nil else {
            return
        }

        var newBus: OpaquePointer?
        var result: Int32
        if let busAddress {
            result = sd_bus_new(&newBus)
            if result >= 0 { result = sd_bus_set_address(newBus, busAddress) }
            if result >= 0 { result = sd_bus_set_bus_client(newBus, 1) }
            if result >= 0 { result = sd_bus_start(newBus) }
        } else {
            result = sd_bus_open_system(&newBus)
        }
        guard result >= 0, let newBus else {
            _ = sd_bus_flush_close_unref(newBus)
            let target = busAddress.map { "the bus at \($0)" } ?? "the system bus"
            throw BattLensError.message("cannot connect to \(target): \(Self.describe(result))")
        }

        var newSlot: OpaquePointer?
        result = sd_bus_add_match(
            newBus,
            &newSlot,
            Self.matchRule,
            { message, userdata, _ in
                guard let message, let userdata else {
                    return 0
                }
                let monitor = Unmanaged<LogindSleepMonitor>.fromOpaque(userdata).takeUnretainedValue()
                monitor.handlePrepareForSleep(message)
                return 0
            },
            Unmanaged.passUnretained(self).toOpaque()
        )
        guard result >= 0 else {
            _ = sd_bus_flush_close_unref(newBus)
            throw BattLensError.message("cannot subscribe to PrepareForSleep: \(Self.describe(result))")
        }

        // Watch a duplicate of the bus socket, so the bus can be freed at once
        // in stop() while Dispatch closes its own descriptor when it is done.
        let busDescriptor = sd_bus_get_fd(newBus)
        let watchedDescriptor = busDescriptor >= 0 ? fcntl(busDescriptor, F_DUPFD_CLOEXEC, 3) : -1
        guard watchedDescriptor >= 0 else {
            _ = sd_bus_slot_unref(newSlot)
            _ = sd_bus_flush_close_unref(newBus)
            throw BattLensError.message("cannot watch the bus socket: \(String(cString: strerror(errno)))")
        }

        bus = newBus
        slot = newSlot

        let readSource = DispatchSource.makeReadSource(fileDescriptor: watchedDescriptor, queue: .main)
        readSource.setEventHandler { [weak self] in
            self?.processPending()
        }
        readSource.setCancelHandler {
            close(watchedDescriptor)
        }
        source = readSource
        readSource.resume()

        DebugLog.log("logind: subscribed to PrepareForSleep\(busAddress.map { " on \($0)" } ?? "")")
        takeLock()
        // sd_bus_call may have queued messages without the socket staying
        // readable, so run them now rather than at the next unrelated event.
        processPending()
    }

    /// Releases the lock and frees the bus. Safe to call more than once.
    func stop() {
        releaseLock()
        teardownBus()
        sleepAnnounced = false
    }

    // MARK: - Bus events

    private func processPending() {
        while let bus {
            let result = sd_bus_process(bus, nil)
            if result < 0 {
                handleDisconnect(reason: Self.describe(result))
                return
            }
            if result == 0 {
                break
            }
        }

        if let bus, sd_bus_is_open(bus) <= 0 {
            handleDisconnect(reason: "connection closed")
        }
    }

    private func handlePrepareForSleep(_ message: OpaquePointer) {
        var value: Int32 = 0
        let result = sd_bus_message_read_basic(message, Self.typeCode("b"), &value)
        guard result > 0 else {
            DebugLog.log("logind: unreadable PrepareForSleep argument: \(Self.describe(result))")
            return
        }

        if value != 0 {
            DebugLog.log("logind: PrepareForSleep(true)")
            sleepAnnounced = true
            onSleep()
            releaseLock()
        } else {
            DebugLog.log("logind: PrepareForSleep(false)")
            sleepAnnounced = false
            onWake()
            takeLock()
        }
    }

    private func handleDisconnect(reason: String) {
        Console.error("battlens: lost the logind connection (\(reason)); detecting sleep from the suspend clock only")
        stop()
        onDisconnect()
    }

    // MARK: - Delay lock

    private func takeLock() {
        guard lockDescriptor < 0, let bus else {
            return
        }

        var call: OpaquePointer?
        var reply: OpaquePointer?
        var error = sd_bus_error()
        defer {
            _ = sd_bus_message_unref(call)
            _ = sd_bus_message_unref(reply)
            sd_bus_error_free(&error)
        }

        var result = sd_bus_message_new_method_call(
            bus, &call, Self.destination, Self.objectPath, Self.interface, "Inhibit"
        )
        for argument in Self.inhibitArguments where result >= 0 {
            result = argument.withCString { sd_bus_message_append_basic(call, Self.typeCode("s"), $0) }
        }
        if result >= 0 {
            result = sd_bus_call(bus, call, Self.inhibitTimeout, &error, &reply)
        }

        var replyDescriptor: Int32 = -1
        if result >= 0 {
            result = sd_bus_message_read_basic(reply, Self.typeCode("h"), &replyDescriptor)
            if result == 0 {
                result = -EBADMSG
            }
        }

        // The reply owns replyDescriptor and closes it when freed. Keep a copy.
        let duplicate = result >= 0 ? fcntl(replyDescriptor, F_DUPFD_CLOEXEC, 3) : -1
        guard duplicate >= 0 else {
            let reason: String
            if let name = error.name {
                reason = String(cString: name) + (error.message.map { ": " + String(cString: $0) } ?? "")
            } else if result < 0 {
                reason = Self.describe(result)
            } else {
                reason = String(cString: strerror(errno))
            }
            if !hasReportedInhibitFailure {
                hasReportedInhibitFailure = true
                Console.error("battlens: logind refused the sleep delay lock (\(reason)); sleep samples may be late")
            }
            DebugLog.log("logind: delay lock not taken: \(reason)")
            return
        }

        lockDescriptor = duplicate
        DebugLog.log("logind: delay lock acquired (fd \(duplicate))")
    }

    private func releaseLock() {
        guard lockDescriptor >= 0 else {
            return
        }
        close(lockDescriptor)
        DebugLog.log("logind: delay lock released (fd \(lockDescriptor))")
        lockDescriptor = -1
    }

    private func teardownBus() {
        source?.cancel()
        source = nil
        _ = sd_bus_slot_unref(slot)
        slot = nil
        _ = sd_bus_flush_close_unref(bus)
        bus = nil
    }

    // MARK: - Helpers

    private static func typeCode(_ code: Unicode.Scalar) -> CChar {
        CChar(UInt8(ascii: code))
    }

    private static func describe(_ negativeErrno: Int32) -> String {
        String(cString: strerror(-negativeErrno))
    }
}
#endif
