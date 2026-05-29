import Foundation
import Testing
@testable import battlens

@Test
func workloadTestsCSVExporterIncludesRunsEventsAndContexts() {
    let runID = UUID(uuidString: "B02D4E74-03ED-47AF-8C49-239C20FD20DF")!
    let startedAt = Date(timeIntervalSince1970: 1_000)
    let endedAt = Date(timeIntervalSince1970: 4_600)
    let run = WorkloadRun(
        id: runID,
        profileName: "office",
        startedAt: startedAt,
        endedAt: endedAt,
        status: .completed,
        stopReason: .durationReached,
        requestedDuration: 3_600,
        sampleInterval: 30,
        stopAtBatteryLevel: 20,
        allowPluggedIn: false,
        startBatteryLevel: 90,
        endBatteryLevel: 70,
        summary: WorkloadRunSummary.calculate(
            startedAt: startedAt,
            endedAt: endedAt,
            startBatteryLevel: 90,
            endBatteryLevel: 70,
            sampleCount: 3
        )
    )
    let event = WorkloadEvent(
        id: UUID(),
        runID: runID,
        timestamp: startedAt.addingTimeInterval(10),
        kind: .warning,
        message: "quoted, \"message\"",
        batteryLevel: 89
    )
    let context = WorkloadSystemContext(
        id: UUID(),
        runID: runID,
        capturedAt: startedAt,
        capturePoint: .start,
        osVersion: "14.0.0",
        modelIdentifier: "MacBookProTest",
        processorCount: 10,
        activeProcessorCount: 8,
        thermalState: "nominal",
        lowPowerModeEnabled: false,
        powerSource: "Battery Power",
        batteryLevel: 90
    )

    let csv = WorkloadTestsCSVExporter.render(runs: [run], events: [event], contexts: [context])

    #expect(csv.contains("record_type,run_id,profile,status,stop_reason"))
    #expect(csv.contains("workload_run,\(runID.uuidString),office,completed,durationReached"))
    #expect(csv.contains("workload_event,\(runID.uuidString),,,,"))
    #expect(csv.contains("\"quoted, \"\"message\"\"\""))
    #expect(csv.contains("workload_context,\(runID.uuidString),,,,"))
    #expect(csv.contains("nominal,false,Battery Power"))
}
