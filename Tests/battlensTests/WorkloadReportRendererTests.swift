import Foundation
import Testing
@testable import battlens

@Test
func workloadReportShowsEmptyStateWhenNoRunsExist() {
    let renderer = WorkloadReportRenderer(runs: [], now: Date(timeIntervalSince1970: 10_000))

    let report = renderer.render(days: 7, limit: 5)

    #expect(report.contains("Recent workload tests"))
    #expect(report.contains("No workload tests recorded yet."))
}

@Test
func workloadReportShowsRecentRunsNewestFirstWithSummaryFields() {
    let now = Date(timeIntervalSince1970: 100_000)
    let older = workloadReportRun(
        profileName: "office",
        startedAt: now.addingTimeInterval(-3_600),
        status: .completed,
        stopReason: .durationReached,
        startBatteryLevel: 90,
        endBatteryLevel: 80
    )
    let newer = workloadReportRun(
        profileName: "developer",
        startedAt: now.addingTimeInterval(-1_800),
        status: .completed,
        stopReason: .batteryThresholdReached,
        startBatteryLevel: 80,
        endBatteryLevel: 60
    )
    let oldOutsideWindow = workloadReportRun(
        profileName: "old",
        startedAt: now.addingTimeInterval(-10 * 86_400),
        status: .completed,
        stopReason: .durationReached,
        startBatteryLevel: 100,
        endBatteryLevel: 90
    )

    let report = WorkloadReportRenderer(
        runs: [older, oldOutsideWindow, newer],
        contexts: [
            workloadReportContext(runID: newer.id, thermalState: "fair"),
            workloadReportContext(runID: older.id, thermalState: "nominal")
        ],
        now: now
    ).render(days: 7, limit: 5)

    let developerIndex = try! #require(report.range(of: "developer")?.lowerBound)
    let officeIndex = try! #require(report.range(of: "office")?.lowerBound)

    #expect(developerIndex < officeIndex)
    #expect(!report.contains("old"))
    #expect(report.contains("80.0->60.0"))
    #expect(report.contains("20.0%"))
    #expect(report.contains("5h 0m"))
    #expect(report.contains("battery"))
    #expect(report.contains("Thermal"))
    #expect(report.contains("fair"))
}

@Test
func workloadReportHonorsLimit() {
    let now = Date(timeIntervalSince1970: 100_000)
    let report = WorkloadReportRenderer(
        runs: [
            workloadReportRun(profileName: "first", startedAt: now.addingTimeInterval(-10), status: .completed),
            workloadReportRun(profileName: "second", startedAt: now.addingTimeInterval(-20), status: .completed),
            workloadReportRun(profileName: "third", startedAt: now.addingTimeInterval(-30), status: .completed)
        ],
        now: now
    ).render(days: 7, limit: 2)

    #expect(report.contains("first"))
    #expect(report.contains("second"))
    #expect(!report.contains("third"))
}

@Test
func workloadReportCanFilterByProfileAndIncludeRunIDs() {
    let now = Date(timeIntervalSince1970: 100_000)
    let office = workloadReportRun(profileName: "office", startedAt: now.addingTimeInterval(-10), status: .completed)
    let developer = workloadReportRun(profileName: "developer", startedAt: now.addingTimeInterval(-20), status: .completed)

    let report = WorkloadReportRenderer(runs: [office, developer], now: now)
        .render(days: 7, limit: 10, profileName: "developer", includeID: true)

    #expect(report.contains("ID"))
    #expect(report.contains(String(developer.id.uuidString.prefix(8)).lowercased()))
    #expect(report.contains("developer"))
    #expect(!report.contains("office"))
}

private func workloadReportRun(
    profileName: String,
    startedAt: Date,
    status: WorkloadRunStatus,
    stopReason: WorkloadStopReason? = .durationReached,
    startBatteryLevel: Double = 80,
    endBatteryLevel: Double = 60
) -> WorkloadRun {
    let endedAt = startedAt.addingTimeInterval(3_600)
    let summary = WorkloadRunSummary.calculate(
        startedAt: startedAt,
        endedAt: endedAt,
        startBatteryLevel: startBatteryLevel,
        endBatteryLevel: endBatteryLevel,
        sampleCount: 3
    )

    return WorkloadRun(
        id: UUID(),
        profileName: profileName,
        startedAt: startedAt,
        endedAt: endedAt,
        status: status,
        stopReason: stopReason,
        requestedDuration: 3_600,
        sampleInterval: 30,
        stopAtBatteryLevel: 20,
        allowPluggedIn: false,
        startBatteryLevel: startBatteryLevel,
        endBatteryLevel: endBatteryLevel,
        summary: summary
    )
}

private func workloadReportContext(runID: UUID, thermalState: String) -> WorkloadSystemContext {
    WorkloadSystemContext(
        id: UUID(),
        runID: runID,
        capturedAt: Date(timeIntervalSince1970: 2_000),
        capturePoint: .end,
        osVersion: "14.0.0",
        modelIdentifier: "MacBookProTest",
        processorCount: 10,
        activeProcessorCount: 8,
        thermalState: thermalState,
        lowPowerModeEnabled: false,
        powerSource: "Battery Power",
        batteryLevel: 60
    )
}
