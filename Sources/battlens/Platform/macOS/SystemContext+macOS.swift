#if os(macOS)
import Foundation

extension WorkloadSystemContext {
    static func capture(
        runID: UUID,
        capturePoint: WorkloadContextCapturePoint,
        now: Date = Date(),
        sample: BatterySample? = nil
    ) -> WorkloadSystemContext {
        WorkloadSystemContext(
            id: UUID(),
            runID: runID,
            capturedAt: now,
            capturePoint: capturePoint,
            osVersion: operatingSystemVersionString(),
            modelIdentifier: sysctlString("hw.model"),
            processorCount: ProcessInfo.processInfo.processorCount,
            activeProcessorCount: ProcessInfo.processInfo.activeProcessorCount,
            thermalState: ProcessInfo.processInfo.thermalState.displayText,
            lowPowerModeEnabled: lowPowerModeEnabled(),
            powerSource: sample?.powerSource,
            batteryLevel: sample?.level
        )
    }

    private static func operatingSystemVersionString() -> String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }

    private static func lowPowerModeEnabled() -> Bool? {
        if #available(macOS 12.0, *) {
            return ProcessInfo.processInfo.isLowPowerModeEnabled
        }

        return nil
    }

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else {
            return nil
        }

        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else {
            return nil
        }

        if let terminatorIndex = buffer.firstIndex(of: 0) {
            buffer.removeSubrange(terminatorIndex..<buffer.endIndex)
        }

        return String(decoding: buffer.map(UInt8.init(bitPattern:)), as: UTF8.self)
    }
}

private extension ProcessInfo.ThermalState {
    var displayText: String {
        switch self {
        case .nominal:
            return "nominal"
        case .fair:
            return "fair"
        case .serious:
            return "serious"
        case .critical:
            return "critical"
        @unknown default:
            return "unknown"
        }
    }
}
#endif
