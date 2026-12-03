import Foundation
#if os(Linux)
import CBattLensLinux
import Glibc
#endif

/// One kernel uevent, parsed from a `NETLINK_KOBJECT_UEVENT` datagram.
struct Uevent: Equatable {
    let action: String
    let properties: [String: String]

    var subsystem: String? {
        properties["SUBSYSTEM"]
    }

    /// Parses `action@devpath\0KEY=value\0KEY=value\0...`.
    ///
    /// Unguarded and allocation-only so it runs in tests on both platforms.
    /// Returns nil for anything that is not a kernel uevent, including empty
    /// input and the `libudev` messages udevd multicasts on group 2.
    static func parse(_ datagram: Data) -> Uevent? {
        let fields = datagram.split(separator: 0, omittingEmptySubsequences: true)
        guard let header = fields.first else {
            return nil
        }

        let headerText = String(decoding: header, as: UTF8.self)
        guard let at = headerText.firstIndex(of: "@") else {
            return nil
        }

        var properties: [String: String] = [:]
        for field in fields.dropFirst() {
            let text = String(decoding: field, as: UTF8.self)
            guard let equals = text.firstIndex(of: "="), equals != text.startIndex else {
                continue
            }
            properties[String(text[..<equals])] = String(text[text.index(after: equals)...])
        }

        let headerAction = String(headerText[..<at])
        let action = properties["ACTION"] ?? headerAction
        guard !action.isEmpty else {
            return nil
        }
        return Uevent(action: action, properties: properties)
    }
}

#if os(Linux)
/// Listens for kernel uevents and calls `onChange` once per burst that
/// touches the `power_supply` subsystem.
final class UeventMonitor {
    private static let bufferSize = 16 * 1024

    private let onChange: () -> Void
    private var source: DispatchSourceRead?
    private var buffer = [UInt8](repeating: 0, count: bufferSize)

    init(onChange: @escaping () -> Void) {
        self.onChange = onChange
    }

    deinit {
        stop()
    }

    func start() throws {
        guard source == nil else {
            return
        }

        let fd = socket(
            AF_NETLINK,
            Int32(SOCK_DGRAM.rawValue) | Int32(SOCK_CLOEXEC.rawValue) | Int32(SOCK_NONBLOCK.rawValue),
            NETLINK_KOBJECT_UEVENT
        )
        guard fd >= 0 else {
            throw BattLensError.message("netlink uevent socket failed: \(String(cString: strerror(errno)))")
        }

        var address = sockaddr_nl()
        address.nl_family = sa_family_t(AF_NETLINK)
        address.nl_pid = 0
        address.nl_groups = 1 // group 1 carries the kernel's own uevents
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_nl>.size))
            }
        }
        guard bound == 0 else {
            let message = String(cString: strerror(errno))
            close(fd)
            throw BattLensError.message("netlink uevent bind failed: \(message)")
        }

        let readSource = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        readSource.setEventHandler { [weak self] in
            self?.drain(fd)
        }
        readSource.setCancelHandler {
            close(fd)
        }
        source = readSource
        readSource.resume()
    }

    func stop() {
        source?.cancel()
        source = nil
    }

    /// Reads every queued datagram, then reports the burst at most once.
    private func drain(_ fd: Int32) {
        var sawPowerSupply = false
        var count = 0

        while true {
            var sender = sockaddr_nl()
            var flags: Int32 = 0
            let received: Int = buffer.withUnsafeMutableBytes { bytes in
                withUnsafeMutablePointer(to: &sender) { senderPointer in
                    var vector = iovec(iov_base: bytes.baseAddress, iov_len: bytes.count)
                    return withUnsafeMutablePointer(to: &vector) { vectorPointer in
                        var header = msghdr()
                        header.msg_name = UnsafeMutableRawPointer(senderPointer)
                        header.msg_namelen = socklen_t(MemoryLayout<sockaddr_nl>.size)
                        header.msg_iov = vectorPointer
                        header.msg_iovlen = 1
                        let result = recvmsg(fd, &header, 0)
                        flags = header.msg_flags
                        return result
                    }
                }
            }

            if received < 0 {
                let error = errno
                if error == EINTR {
                    continue
                }
                if error == ENOBUFS {
                    // The kernel dropped events because the queue overflowed.
                    // Any of them could have been a charger change.
                    sawPowerSupply = true
                    continue
                }
                if error != EAGAIN && error != EWOULDBLOCK {
                    DebugLog.log("uevent recvmsg failed: \(String(cString: strerror(error)))")
                }
                break
            }

            // Only the kernel sends with pid 0. Anything else is spoofable.
            guard sender.nl_pid == 0 else {
                DebugLog.log("uevent dropped: sent by port \(sender.nl_pid), not the kernel")
                continue
            }
            guard flags & Int32(MSG_TRUNC) == 0 else {
                DebugLog.log("uevent dropped: truncated")
                continue
            }

            let datagram = Data(buffer[0..<received])
            guard let event = Uevent.parse(datagram), event.subsystem == "power_supply" else {
                continue
            }
            count += 1
            sawPowerSupply = true
            DebugLog.log("uevent \(event.action) \(event.properties["POWER_SUPPLY_NAME"] ?? event.properties["DEVPATH"] ?? "?")")
        }

        if sawPowerSupply {
            DebugLog.log("power_supply uevent burst (\(count) event\(count == 1 ? "" : "s"))")
            onChange()
        }
    }
}
#endif
