#if os(Linux)
import Foundation

extension WorkloadSystemContext {
    static func capture(
        runID: UUID,
        capturePoint: WorkloadContextCapturePoint,
        now: Date = Date(),
        sample: BatterySample? = nil
    ) -> WorkloadSystemContext {
        let power = LinuxSystemInfo.powerSettings()

        return WorkloadSystemContext(
            id: UUID(),
            runID: runID,
            capturedAt: now,
            capturePoint: capturePoint,
            osVersion: kernelRelease(),
            modelIdentifier: LinuxSystemInfo.modelIdentifier(),
            processorCount: ProcessInfo.processInfo.processorCount,
            activeProcessorCount: ProcessInfo.processInfo.activeProcessorCount,
            thermalState: "n/a",
            lowPowerModeEnabled: power.lowPowerModeEnabled,
            powerSource: sample?.powerSource,
            batteryLevel: sample?.level,
            osName: LinuxSystemInfo.osName(),
            powerProfile: power.platformProfile,
            cpuTemperatureCelsius: LinuxSystemInfo.cpuTemperatureCelsius()
        )
    }

    /// The kernel release, such as `7.2.15-4-omarchy`.
    private static func kernelRelease() -> String {
        var name = utsname()
        guard uname(&name) == 0 else {
            return "unknown"
        }

        return withUnsafeBytes(of: &name.release) { buffer in
            let bytes = buffer.prefix { $0 != 0 }
            return String(decoding: bytes, as: UTF8.self)
        }
    }
}
#endif
