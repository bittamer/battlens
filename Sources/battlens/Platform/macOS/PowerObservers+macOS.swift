#if os(macOS)
import Foundation
import IOKit
import IOKit.ps
import IOKit.pwr_mgt

private let ioMessageCanSystemSleep: natural_t = 0xE0000270
private let ioMessageSystemWillSleep: natural_t = 0xE0000280
private let ioMessageSystemHasPoweredOn: natural_t = 0xE0000300

final class SystemPowerObserver {
    private let onSleep: () -> Void
    private let onWake: () -> Void
    private var rootPort: io_connect_t = 0
    private var notifyPort: IONotificationPortRef?
    private var notifier: io_object_t = 0
    private var runLoopSource: CFRunLoopSource?

    init(onSleep: @escaping () -> Void, onWake: @escaping () -> Void) {
        self.onSleep = onSleep
        self.onWake = onWake
    }

    func start() throws {
        let selfPointer = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())

        rootPort = IORegisterForSystemPower(
            selfPointer,
            &notifyPort,
            { refCon, _, messageType, messageArgument in
                guard let refCon else {
                    return
                }

                let observer = Unmanaged<SystemPowerObserver>.fromOpaque(refCon).takeUnretainedValue()
                observer.handle(messageType: messageType, messageArgument: messageArgument)
            },
            &notifier
        )

        guard rootPort != 0 else {
            throw BattLensError.message("Failed to register for macOS power notifications.")
        }

        guard let notifyPort else {
            throw BattLensError.message("Failed to create macOS power notification port.")
        }

        let source = IONotificationPortGetRunLoopSource(notifyPort).takeUnretainedValue()
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .defaultMode)
    }

    func stop() {
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetCurrent(), runLoopSource, .defaultMode)
        }

        if notifier != 0 {
            IOObjectRelease(notifier)
            notifier = 0
        }

        if rootPort != 0 {
            IOServiceClose(rootPort)
            rootPort = 0
        }

        if let notifyPort {
            IONotificationPortDestroy(notifyPort)
            self.notifyPort = nil
        }
    }

    private func handle(messageType: natural_t, messageArgument: UnsafeMutableRawPointer?) {
        switch messageType {
        case ioMessageCanSystemSleep:
            allowPowerChange(messageArgument)
        case ioMessageSystemWillSleep:
            onSleep()
            allowPowerChange(messageArgument)
        case ioMessageSystemHasPoweredOn:
            onWake()
        default:
            break
        }
    }

    private func allowPowerChange(_ messageArgument: UnsafeMutableRawPointer?) {
        let token = Int(bitPattern: messageArgument)
        IOAllowPowerChange(rootPort, Int(token))
    }
}

final class PowerSourceObserver {
    private let onChange: () -> Void
    private var runLoopSource: CFRunLoopSource?

    init(onChange: @escaping () -> Void) {
        self.onChange = onChange
    }

    func start() throws {
        let selfPointer = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())

        guard let source = IOPSNotificationCreateRunLoopSource(
            { context in
                guard let context else {
                    return
                }

                let observer = Unmanaged<PowerSourceObserver>.fromOpaque(context).takeUnretainedValue()
                observer.onChange()
            },
            selfPointer
        )?.takeRetainedValue() else {
            throw BattLensError.message("Failed to create macOS power-source notification source.")
        }

        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .defaultMode)
    }

    func stop() {
        guard let runLoopSource else {
            return
        }

        CFRunLoopRemoveSource(CFRunLoopGetCurrent(), runLoopSource, .defaultMode)
        CFRunLoopSourceInvalidate(runLoopSource)
        self.runLoopSource = nil
    }
}
#endif
