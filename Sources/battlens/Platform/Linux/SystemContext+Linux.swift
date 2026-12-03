#if os(Linux)
import Foundation

/// Placeholder until the DMI, os-release, and thermal zone readers land.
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
            osVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            modelIdentifier: nil,
            processorCount: ProcessInfo.processInfo.processorCount,
            activeProcessorCount: ProcessInfo.processInfo.activeProcessorCount,
            thermalState: "n/a",
            lowPowerModeEnabled: nil,
            powerSource: sample?.powerSource,
            batteryLevel: sample?.level
        )
    }
}
#endif
