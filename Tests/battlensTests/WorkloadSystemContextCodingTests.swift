import Foundation
import Testing
@testable import battlens

@Test
func workloadContextWithoutLinuxFieldsEncodesWithoutTheirKeys() throws {
    let context = WorkloadSystemContext(
        id: UUID(uuidString: "0E5C4C1B-1E3B-4D0B-8F3F-3B9F1A4E2C11")!,
        runID: UUID(uuidString: "6B0B6A5E-5D8C-4E25-9D52-0C7B1E4F9A20")!,
        capturedAt: Date(timeIntervalSince1970: 1_000),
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

    let data = try contextEncoder().encode(context)
    let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])

    #expect(object["osName"] == nil)
    #expect(object["powerProfile"] == nil)
    #expect(object["cpuTemperatureCelsius"] == nil)
    #expect(Set(object.keys) == [
        "id", "runID", "capturedAt", "capturePoint", "osVersion", "modelIdentifier",
        "processorCount", "activeProcessorCount", "thermalState", "lowPowerModeEnabled",
        "powerSource", "batteryLevel",
    ])
    #expect(try contextDecoder().decode(WorkloadSystemContext.self, from: data) == context)
}

@Test
func workloadContextWithLinuxFieldsRoundTrips() throws {
    let context = WorkloadSystemContext(
        id: UUID(),
        runID: UUID(),
        capturedAt: Date(timeIntervalSince1970: 2_000),
        capturePoint: .end,
        osVersion: "7.2.15-4-omarchy",
        modelIdentifier: "Dell Inc. XPS 15 9520",
        processorCount: 20,
        activeProcessorCount: 20,
        thermalState: "n/a",
        lowPowerModeEnabled: nil,
        powerSource: nil,
        batteryLevel: nil,
        osName: "Omarchy",
        powerProfile: "balanced",
        cpuTemperatureCelsius: 52.5
    )

    let data = try contextEncoder().encode(context)
    let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])

    #expect(object["osName"] as? String == "Omarchy")
    #expect(object["powerProfile"] as? String == "balanced")
    #expect(object["cpuTemperatureCelsius"] as? Double == 52.5)
    #expect(try contextDecoder().decode(WorkloadSystemContext.self, from: data) == context)
}

@Test
func workloadContextRecordWrittenBeforeLinuxFieldsStillLoads() throws {
    let rootURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("battlens-context-compat-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: rootURL) }
    let store = try BattLensStore(rootURL: rootURL)

    // A line in the format macOS builds wrote before the port.
    let line = #"{"id":"0E5C4C1B-1E3B-4D0B-8F3F-3B9F1A4E2C11","runID":"6B0B6A5E-5D8C-4E25-9D52-0C7B1E4F9A20","capturedAt":1000000,"capturePoint":"start","osVersion":"14.0.0","modelIdentifier":"Mac15,7","processorCount":12,"activeProcessorCount":12,"thermalState":"nominal","lowPowerModeEnabled":false,"powerSource":"Battery Power","batteryLevel":80}"#
    try Data((line + "\n").utf8).write(to: store.workloadContextsURL)

    let contexts = try store.loadWorkloadContexts()

    #expect(contexts.count == 1)
    let context = try #require(contexts.first)
    #expect(context.modelIdentifier == "Mac15,7")
    #expect(context.capturedAt == Date(timeIntervalSince1970: 1_000))
    #expect(context.osName == nil)
    #expect(context.powerProfile == nil)
    #expect(context.cpuTemperatureCelsius == nil)
}

private func contextEncoder() -> JSONEncoder {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .millisecondsSince1970
    return encoder
}

private func contextDecoder() -> JSONDecoder {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .millisecondsSince1970
    return decoder
}
