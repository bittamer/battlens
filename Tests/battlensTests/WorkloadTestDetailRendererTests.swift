import Foundation
import Testing
@testable import battlens

@Test
func workloadTestDetailRendererShowsRunContextAndEvents() {
    let run = detailRun()
    let event = WorkloadEvent(
        id: UUID(),
        runID: run.id,
        timestamp: run.startedAt.addingTimeInterval(10),
        kind: .phaseCompleted,
        message: "Completed phase: Idle",
        batteryLevel: 79.5
    )
    let context = WorkloadSystemContext(
        id: UUID(),
        runID: run.id,
        capturedAt: run.startedAt,
        capturePoint: .start,
        osVersion: "14.0.0",
        modelIdentifier: "MacBookProTest",
        processorCount: 10,
        activeProcessorCount: 8,
        thermalState: "nominal",
        lowPowerModeEnabled: false,
        powerSource: "Battery Power",
        batteryLevel: 80
    )

    let report = WorkloadTestDetailRenderer(events: [event], contexts: [context]).render(run: run)

    #expect(report.contains("Workload test"))
    #expect(report.contains("Profile: developer"))
    #expect(report.contains("System Context"))
    #expect(report.contains("thermal nominal"))
    #expect(report.contains("Events"))
    #expect(report.contains("phaseCompleted"))
}

private func detailRun() -> WorkloadRun {
    let startedAt = Date(timeIntervalSince1970: 1_000)
    let endedAt = startedAt.addingTimeInterval(3_600)
    let summary = WorkloadRunSummary.calculate(
        startedAt: startedAt,
        endedAt: endedAt,
        startBatteryLevel: 80,
        endBatteryLevel: 60,
        sampleCount: 3
    )

    return WorkloadRun(
        id: UUID(),
        profileName: "developer",
        startedAt: startedAt,
        endedAt: endedAt,
        status: .completed,
        stopReason: .durationReached,
        requestedDuration: 3_600,
        sampleInterval: 30,
        stopAtBatteryLevel: 20,
        allowPluggedIn: false,
        startBatteryLevel: 80,
        endBatteryLevel: 60,
        summary: summary
    )
}
