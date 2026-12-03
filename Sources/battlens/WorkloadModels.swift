import Foundation
import Darwin

struct WorkloadRun: Codable, Equatable, Identifiable {
    let id: UUID
    let profileName: String
    let startedAt: Date
    let endedAt: Date?
    let status: WorkloadRunStatus
    let stopReason: WorkloadStopReason?
    let requestedDuration: TimeInterval
    let sampleInterval: TimeInterval
    let stopAtBatteryLevel: Double
    let allowPluggedIn: Bool
    let startBatteryLevel: Double?
    let endBatteryLevel: Double?
    let summary: WorkloadRunSummary?
}

enum WorkloadRunStatus: String, Codable, Equatable {
    case started
    case completed
    case interrupted
    case failed
}

enum WorkloadStopReason: String, Codable, Equatable {
    case durationReached
    case batteryThresholdReached
    case switchedToACPower
    case signal
    case error
}

struct WorkloadRunSummary: Codable, Equatable {
    let elapsedDuration: TimeInterval
    let consumedPercent: Double
    let averageDrainPercentPerHour: Double?
    let estimatedFullBatteryRuntime: TimeInterval?
    let sampleCount: Int

    static func calculate(
        startedAt: Date,
        endedAt: Date,
        startBatteryLevel: Double?,
        endBatteryLevel: Double?,
        sampleCount: Int
    ) -> WorkloadRunSummary {
        let elapsedDuration = max(0, endedAt.timeIntervalSince(startedAt))
        let consumedPercent: Double

        if let startBatteryLevel, let endBatteryLevel {
            consumedPercent = max(0, startBatteryLevel - endBatteryLevel)
        } else {
            consumedPercent = 0
        }

        let hasMeaningfulDrain = elapsedDuration > 0 && consumedPercent >= 1
        let averageDrainPercentPerHour = hasMeaningfulDrain
            ? consumedPercent / elapsedDuration * 3_600
            : nil
        let estimatedFullBatteryRuntime = hasMeaningfulDrain
            ? elapsedDuration / consumedPercent * 100
            : nil

        return WorkloadRunSummary(
            elapsedDuration: elapsedDuration,
            consumedPercent: consumedPercent,
            averageDrainPercentPerHour: averageDrainPercentPerHour,
            estimatedFullBatteryRuntime: estimatedFullBatteryRuntime,
            sampleCount: max(0, sampleCount)
        )
    }

    static func calculate(startedAt: Date, endedAt: Date, samples: [BatterySample]) -> WorkloadRunSummary {
        let runSamples = samples
            .filter { $0.timestamp >= startedAt && $0.timestamp <= endedAt }
            .sorted { $0.timestamp < $1.timestamp }

        return calculate(
            startedAt: startedAt,
            endedAt: endedAt,
            startBatteryLevel: runSamples.first?.level,
            endBatteryLevel: runSamples.last?.level,
            sampleCount: runSamples.count
        )
    }
}

struct WorkloadEvent: Codable, Equatable, Identifiable {
    let id: UUID
    let runID: UUID
    let timestamp: Date
    let kind: WorkloadEventKind
    let message: String
    let batteryLevel: Double?
}

enum WorkloadEventKind: String, Codable, Equatable {
    case runStarted
    case runCompleted
    case phaseStarted
    case phaseCompleted
    case sample
    case warning
    case error
}

struct WorkloadSystemContext: Codable, Equatable, Identifiable {
    let id: UUID
    let runID: UUID
    let capturedAt: Date
    let capturePoint: WorkloadContextCapturePoint
    let osVersion: String
    let modelIdentifier: String?
    let processorCount: Int
    let activeProcessorCount: Int
    let thermalState: String
    let lowPowerModeEnabled: Bool?
    let powerSource: String?
    let batteryLevel: Double?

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

enum WorkloadContextCapturePoint: String, Codable, Equatable {
    case start
    case phase
    case end
    case failed
}

extension WorkloadStopReason {
    var displayText: String {
        switch self {
        case .durationReached:
            return "duration reached"
        case .batteryThresholdReached:
            return "battery threshold reached"
        case .switchedToACPower:
            return "switched to AC power"
        case .signal:
            return "signal"
        case .error:
            return "error"
        }
    }
}

extension WorkloadRunStatus {
    var displayText: String {
        switch self {
        case .started:
            return "started"
        case .completed:
            return "completed"
        case .interrupted:
            return "interrupted"
        case .failed:
            return "failed"
        }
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
