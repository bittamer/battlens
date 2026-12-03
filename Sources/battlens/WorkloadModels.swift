import Foundation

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
    /// Distribution name, such as `PRETTY_NAME` from `/etc/os-release`.
    /// Nil on macOS and in records written before the Linux port.
    let osName: String?
    /// Raw ACPI platform profile, such as `balanced`. Nil on macOS.
    let powerProfile: String?
    /// CPU package temperature. Nil on macOS.
    let cpuTemperatureCelsius: Double?

    init(
        id: UUID,
        runID: UUID,
        capturedAt: Date,
        capturePoint: WorkloadContextCapturePoint,
        osVersion: String,
        modelIdentifier: String?,
        processorCount: Int,
        activeProcessorCount: Int,
        thermalState: String,
        lowPowerModeEnabled: Bool?,
        powerSource: String?,
        batteryLevel: Double?,
        osName: String? = nil,
        powerProfile: String? = nil,
        cpuTemperatureCelsius: Double? = nil
    ) {
        self.id = id
        self.runID = runID
        self.capturedAt = capturedAt
        self.capturePoint = capturePoint
        self.osVersion = osVersion
        self.modelIdentifier = modelIdentifier
        self.processorCount = processorCount
        self.activeProcessorCount = activeProcessorCount
        self.thermalState = thermalState
        self.lowPowerModeEnabled = lowPowerModeEnabled
        self.powerSource = powerSource
        self.batteryLevel = batteryLevel
        self.osName = osName
        self.powerProfile = powerProfile
        self.cpuTemperatureCelsius = cpuTemperatureCelsius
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
