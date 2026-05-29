import Foundation
import Testing
@testable import battlens

@Test
func workloadRunsLoadLatestRecordForEachRunID() throws {
    let (store, rootURL) = try makeTemporaryWorkloadStore()
    defer {
        try? FileManager.default.removeItem(at: rootURL)
    }

    let runID = UUID(uuidString: "E2940191-8572-40A3-96D7-24AC7980C74F")!
    let otherRunID = UUID(uuidString: "8C3185EE-B8CF-49DA-BFA6-6CEBC1A48C31")!
    let startedAt = Date(timeIntervalSince1970: 1_000)
    let endedAt = Date(timeIntervalSince1970: 4_600)
    let started = workloadRun(
        id: runID,
        profileName: "developer",
        startedAt: startedAt,
        endedAt: nil,
        status: .started,
        stopReason: nil,
        summary: nil
    )
    let summary = WorkloadRunSummary.calculate(
        startedAt: startedAt,
        endedAt: endedAt,
        startBatteryLevel: 80,
        endBatteryLevel: 60,
        sampleCount: 3
    )
    let completed = workloadRun(
        id: runID,
        profileName: "developer",
        startedAt: startedAt,
        endedAt: endedAt,
        status: .completed,
        stopReason: .durationReached,
        startBatteryLevel: 80,
        endBatteryLevel: 60,
        summary: summary
    )
    let other = workloadRun(
        id: otherRunID,
        profileName: "office",
        startedAt: Date(timeIntervalSince1970: 7_200),
        endedAt: nil,
        status: .started,
        stopReason: nil,
        summary: nil
    )

    try store.appendWorkloadRun(started)
    try store.updateWorkloadRun(completed)
    try store.appendWorkloadRun(other)

    let loaded = try store.loadWorkloadRuns()

    #expect(loaded.count == 2)
    #expect(loaded.first == completed)
    #expect(loaded.last == other)
}

@Test
func workloadEventsRoundTripThroughStorage() throws {
    let (store, rootURL) = try makeTemporaryWorkloadStore()
    defer {
        try? FileManager.default.removeItem(at: rootURL)
    }

    let runID = UUID(uuidString: "CF9A63E7-F5E7-44AD-91EB-2F11E2C1F6B0")!
    let first = WorkloadEvent(
        id: UUID(uuidString: "E7D09B47-BC34-4FA5-8E38-69660184F7A3")!,
        runID: runID,
        timestamp: Date(timeIntervalSince1970: 1_000),
        kind: .runStarted,
        message: "Started developer workload",
        batteryLevel: 80.5
    )
    let second = WorkloadEvent(
        id: UUID(uuidString: "90C4B506-823F-42F0-A5E6-5F26EA8E0CE8")!,
        runID: runID,
        timestamp: Date(timeIntervalSince1970: 1_030),
        kind: .sample,
        message: "Sampled battery",
        batteryLevel: 79.8
    )

    try store.appendWorkloadEvent(first)
    try store.appendWorkloadEvent(second)

    #expect(try store.loadWorkloadEvents() == [first, second])
}

@Test
func workloadContextsRoundTripThroughStorage() throws {
    let (store, rootURL) = try makeTemporaryWorkloadStore()
    defer {
        try? FileManager.default.removeItem(at: rootURL)
    }

    let runID = UUID(uuidString: "D93D0E4B-A98A-4DCF-8424-8FD29E56F4C4")!
    let start = workloadContext(runID: runID, capturePoint: .start, thermalState: "nominal")
    let end = workloadContext(runID: runID, capturePoint: .end, thermalState: "fair")

    try store.appendWorkloadContext(start)
    try store.appendWorkloadContext(end)

    #expect(try store.loadWorkloadContexts() == [start, end])
}

private func makeTemporaryWorkloadStore() throws -> (BattLensStore, URL) {
    let rootURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("battlens-workload-tests-\(UUID().uuidString)", isDirectory: true)
    let store = try BattLensStore(rootURL: rootURL)
    return (store, rootURL)
}

private func workloadRun(
    id: UUID,
    profileName: String,
    startedAt: Date,
    endedAt: Date?,
    status: WorkloadRunStatus,
    stopReason: WorkloadStopReason?,
    startBatteryLevel: Double? = nil,
    endBatteryLevel: Double? = nil,
    summary: WorkloadRunSummary?
) -> WorkloadRun {
    WorkloadRun(
        id: id,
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

private func workloadContext(
    runID: UUID,
    capturePoint: WorkloadContextCapturePoint,
    thermalState: String
) -> WorkloadSystemContext {
    WorkloadSystemContext(
        id: UUID(),
        runID: runID,
        capturedAt: Date(timeIntervalSince1970: capturePoint == .start ? 1_000 : 2_000),
        capturePoint: capturePoint,
        osVersion: "14.0.0",
        modelIdentifier: "MacBookProTest",
        processorCount: 10,
        activeProcessorCount: 8,
        thermalState: thermalState,
        lowPowerModeEnabled: false,
        powerSource: "Battery Power",
        batteryLevel: 80
    )
}
