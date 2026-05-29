import Foundation
import Testing
@testable import battlens

@Test
func workloadSummaryCalculatesDrainRateAndRuntimeEstimate() throws {
    let startedAt = Date(timeIntervalSince1970: 0)
    let endedAt = Date(timeIntervalSince1970: 3_600)

    let summary = WorkloadRunSummary.calculate(
        startedAt: startedAt,
        endedAt: endedAt,
        startBatteryLevel: 80,
        endBatteryLevel: 60,
        sampleCount: 4
    )

    #expect(abs(summary.elapsedDuration - 3_600) < 0.001)
    #expect(abs(summary.consumedPercent - 20) < 0.001)
    #expect(abs((summary.averageDrainPercentPerHour ?? 0) - 20) < 0.001)
    #expect(abs((summary.estimatedFullBatteryRuntime ?? 0) - 18_000) < 0.001)
    #expect(summary.sampleCount == 4)
}

@Test
func workloadSummaryUsesSamplesWithinRunWindow() throws {
    let startedAt = Date(timeIntervalSince1970: 1_000)
    let endedAt = Date(timeIntervalSince1970: 4_600)
    let samples = [
        batterySample(level: 10, timestamp: 100),
        batterySample(level: 70, timestamp: 4_600),
        batterySample(level: 85, timestamp: 2_800),
        batterySample(level: 90, timestamp: 1_000),
        batterySample(level: 50, timestamp: 5_000)
    ]

    let summary = WorkloadRunSummary.calculate(startedAt: startedAt, endedAt: endedAt, samples: samples)

    #expect(summary.sampleCount == 3)
    #expect(abs(summary.consumedPercent - 20) < 0.001)
    #expect(abs((summary.averageDrainPercentPerHour ?? 0) - 20) < 0.001)
}

@Test
func workloadSummarySuppressesEstimatesForInsufficientDrain() throws {
    let summary = WorkloadRunSummary.calculate(
        startedAt: Date(timeIntervalSince1970: 0),
        endedAt: Date(timeIntervalSince1970: 3_600),
        startBatteryLevel: 80,
        endBatteryLevel: 79.5,
        sampleCount: 2
    )

    #expect(abs(summary.consumedPercent - 0.5) < 0.001)
    #expect(summary.averageDrainPercentPerHour == nil)
    #expect(summary.estimatedFullBatteryRuntime == nil)
}

@Test
func workloadSummaryClampsChargingOrInvalidInputs() throws {
    let summary = WorkloadRunSummary.calculate(
        startedAt: Date(timeIntervalSince1970: 3_600),
        endedAt: Date(timeIntervalSince1970: 0),
        startBatteryLevel: 40,
        endBatteryLevel: 45,
        sampleCount: -1
    )

    #expect(summary.elapsedDuration == 0)
    #expect(summary.consumedPercent == 0)
    #expect(summary.averageDrainPercentPerHour == nil)
    #expect(summary.estimatedFullBatteryRuntime == nil)
    #expect(summary.sampleCount == 0)
}

private func batterySample(level: Double, timestamp: TimeInterval) -> BatterySample {
    BatterySample(
        timestamp: Date(timeIntervalSince1970: timestamp),
        level: level,
        currentCapacity: Int(level),
        maxCapacity: 100,
        isCharging: false,
        powerSource: "Battery Power",
        timeRemainingMinutes: 120
    )
}
