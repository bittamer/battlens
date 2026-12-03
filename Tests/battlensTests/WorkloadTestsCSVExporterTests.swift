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

@Test
func workloadTestsCSVExporterAppendsLinuxContextColumnsLast() throws {
    let runID = UUID(uuidString: "4A0A8C55-9C0E-4F69-9A43-8D7A8A1D2E10")!
    let startedAt = Date(timeIntervalSince1970: 1_000)
    let run = WorkloadRun(
        id: runID,
        profileName: "office",
        startedAt: startedAt,
        endedAt: nil,
        status: .started,
        stopReason: nil,
        requestedDuration: 60,
        sampleInterval: 30,
        stopAtBatteryLevel: 20,
        allowPluggedIn: true,
        startBatteryLevel: nil,
        endBatteryLevel: nil,
        summary: nil
    )
    let event = WorkloadEvent(
        id: UUID(),
        runID: runID,
        timestamp: startedAt,
        kind: .runStarted,
        message: "started",
        batteryLevel: nil
    )
    let macContext = WorkloadSystemContext(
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
    let linuxContext = WorkloadSystemContext(
        id: UUID(),
        runID: runID,
        capturedAt: startedAt.addingTimeInterval(1),
        capturePoint: .end,
        osVersion: "7.2.15-4-omarchy",
        modelIdentifier: "Dell Inc. XPS 15 9520",
        processorCount: 20,
        activeProcessorCount: 20,
        thermalState: "n/a",
        lowPowerModeEnabled: false,
        powerSource: "Battery Power",
        batteryLevel: 89,
        osName: "Omarchy, rolling",
        powerProfile: "balanced",
        cpuTemperatureCelsius: 52.5
    )

    let csv = WorkloadTestsCSVExporter.render(runs: [run], events: [event], contexts: [macContext, linuxContext])
    let lines = csv.split(separator: "\n").map(String.init)

    #expect(lines.count == 5)
    #expect(lines[0].hasSuffix(",power_source,os_name,power_profile,cpu_temperature_celsius"))

    let columnCount = lines[0].split(separator: ",", omittingEmptySubsequences: false).count
    #expect(columnCount == 29)
    // The last row quotes an OS name that contains a comma, so a plain split would miscount it.
    for line in lines.dropLast() {
        #expect(line.split(separator: ",", omittingEmptySubsequences: false).count == columnCount, "\(line)")
    }
    #expect(lines[1].hasPrefix("workload_run,"))
    #expect(lines[1].hasSuffix(",,,,"))
    #expect(lines[2].hasPrefix("workload_event,"))
    #expect(lines[2].hasSuffix(",,,,"))
    #expect(lines[3].hasSuffix("nominal,false,Battery Power,,,"))
    #expect(lines[4].hasSuffix("n/a,false,Battery Power,\"Omarchy, rolling\",balanced,52.5"))
}
