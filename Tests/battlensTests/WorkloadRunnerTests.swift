import Foundation
import Testing
@testable import battlens

@Test
func workloadRunnerCompletesRunAndStoresEventsAndSamples() throws {
    let (store, rootURL) = try makeTemporaryRunnerStore()
    defer {
        try? FileManager.default.removeItem(at: rootURL)
    }

    var sampleIndex = 0
    let options = WorkloadTestOptions(
        profile: runnerTestProfile(),
        requestedDuration: 0.03,
        sampleInterval: 0.01,
        stopAtBatteryLevel: 5,
        allowPluggedIn: false,
        verbose: false
    )
    let runner = WorkloadRunner(
        store: store,
        options: options,
        batteryReader: { date in
            defer { sampleIndex += 1 }
            return runnerSample(level: 80 - Double(sampleIndex), timestamp: date, powerSource: "Battery Power")
        },
        systemContextReader: runnerTestContext,
        outputWriter: { _ in },
        installSignalHandlers: false
    )

    let result = try runner.run()
    let runs = try store.loadWorkloadRuns()
    let events = try store.loadWorkloadEvents()
    let contexts = try store.loadWorkloadContexts()
    let samples = try store.loadSamples()

    #expect(runs.count == 1)
    let storedRun = try #require(runs.first)
    #expect(storedRun.id == result.run.id)
    #expect(storedRun.profileName == result.run.profileName)
    #expect(storedRun.status == result.run.status)
    #expect(storedRun.stopReason == result.run.stopReason)
    #expect(result.run.status == .completed)
    #expect(result.run.stopReason == .durationReached)
    #expect(result.run.startBatteryLevel == 80)
    #expect((result.run.endBatteryLevel ?? 0) < 80)
    #expect(result.run.summary?.sampleCount == result.samples.count)
    #expect(samples.count == result.samples.count)
    #expect(events.contains { $0.kind == .runStarted })
    #expect(events.contains { $0.kind == .phaseStarted })
    #expect(events.contains { $0.kind == .phaseCompleted })
    #expect(events.contains { $0.kind == .runCompleted })
    #expect(contexts.map(\.capturePoint).contains(.start))
    #expect(contexts.map(\.capturePoint).contains(.end))
    #expect(!FileManager.default.fileExists(atPath: WorkloadPrimitives.tempDirectory(rootURL: rootURL).path))
}

@Test
func workloadRunnerStopsAtBatteryThreshold() throws {
    let (store, rootURL) = try makeTemporaryRunnerStore()
    defer {
        try? FileManager.default.removeItem(at: rootURL)
    }

    let levels = LockedLevelSequence([10.0, 4.0, 4.0])
    let runner = WorkloadRunner(
        store: store,
        options: WorkloadTestOptions(
            profile: runnerTestProfile(),
            requestedDuration: 5,
            sampleInterval: 0.01,
            stopAtBatteryLevel: 5,
            allowPluggedIn: false,
            verbose: false
        ),
        batteryReader: { date in
            runnerSample(level: levels.next(), timestamp: date, powerSource: "Battery Power")
        },
        systemContextReader: runnerTestContext,
        outputWriter: { _ in },
        installSignalHandlers: false
    )

    let result = try runner.run()

    #expect(result.run.status == .completed)
    #expect(result.run.stopReason == .batteryThresholdReached)
    #expect((result.run.endBatteryLevel ?? 100) <= 5)
}

@Test
func workloadRunnerRejectsPluggedInRunsByDefaultWithoutWritingRunRecords() throws {
    let (store, rootURL) = try makeTemporaryRunnerStore()
    defer {
        try? FileManager.default.removeItem(at: rootURL)
    }

    let runner = WorkloadRunner(
        store: store,
        options: WorkloadTestOptions(
            profile: runnerTestProfile(),
            requestedDuration: 0.01,
            sampleInterval: 0.01,
            stopAtBatteryLevel: 5,
            allowPluggedIn: false,
            verbose: false
        ),
        batteryReader: { date in
            runnerSample(level: 80, timestamp: date, powerSource: "AC Power")
        },
        systemContextReader: runnerTestContext,
        outputWriter: { _ in },
        installSignalHandlers: false
    )

    var didThrow = false

    do {
        _ = try runner.run()
    } catch {
        didThrow = true
        #expect(error.localizedDescription.contains("allow-plugged-in"))
    }

    #expect(didThrow)
    #expect(try store.loadWorkloadRuns().isEmpty)
    #expect(try store.loadWorkloadEvents().isEmpty)
    #expect(try store.loadSamples().isEmpty)
}

@Test
func workloadRunnerStoresFailedRunWhenStartedRunErrors() throws {
    let (store, rootURL) = try makeTemporaryRunnerStore()
    defer {
        try? FileManager.default.removeItem(at: rootURL)
    }

    var sampleCount = 0
    let runner = WorkloadRunner(
        store: store,
        options: WorkloadTestOptions(
            profile: runnerTestProfile(),
            requestedDuration: 0.03,
            sampleInterval: 0.01,
            stopAtBatteryLevel: 5,
            allowPluggedIn: false,
            verbose: false
        ),
        batteryReader: { date in
            defer { sampleCount += 1 }
            if sampleCount > 0 {
                throw BattLensError.message("sample failed")
            }

            return runnerSample(level: 80, timestamp: date, powerSource: "Battery Power")
        },
        systemContextReader: runnerTestContext,
        outputWriter: { _ in },
        installSignalHandlers: false
    )

    var didThrow = false

    do {
        _ = try runner.run()
    } catch {
        didThrow = true
        #expect(error.localizedDescription.contains("sample failed"))
    }

    let run = try #require(try store.loadWorkloadRuns().first)

    #expect(didThrow)
    #expect(run.status == .failed)
    #expect(run.stopReason == .error)
    #expect(try store.loadWorkloadContexts().contains { $0.capturePoint == .failed })
    #expect(try store.loadWorkloadEvents().contains { $0.kind == .error })
}

@Test
func workloadRunnerRunsCachedNetworkPhaseWhenEnabled() throws {
    let (store, rootURL) = try makeTemporaryRunnerStore()
    defer {
        try? FileManager.default.removeItem(at: rootURL)
    }

    var sampleIndex = 0
    let runner = WorkloadRunner(
        store: store,
        options: WorkloadTestOptions(
            profile: cachedNetworkTestProfile(),
            requestedDuration: 0.03,
            sampleInterval: 0.01,
            stopAtBatteryLevel: 5,
            allowPluggedIn: false,
            verbose: false,
            networkMode: .cached
        ),
        batteryReader: { date in
            defer { sampleIndex += 1 }
            return runnerSample(level: 80 - Double(sampleIndex), timestamp: date, powerSource: "Battery Power")
        },
        systemContextReader: runnerTestContext,
        outputWriter: { _ in },
        installSignalHandlers: false
    )

    let result = try runner.run()
    let events = try store.loadWorkloadEvents()
    let cacheDirectory = WorkloadPrimitives.cacheDirectory(rootURL: rootURL)

    #expect(result.run.status == .completed)
    #expect(events.contains { $0.message.contains("network failures") })
    #expect(FileManager.default.fileExists(atPath: cacheDirectory.path))
    #expect(try FileManager.default.contentsOfDirectory(atPath: cacheDirectory.path).count == 2)
}

private func makeTemporaryRunnerStore() throws -> (BattLensStore, URL) {
    let rootURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("battlens-runner-tests-\(UUID().uuidString)", isDirectory: true)
    let store = try BattLensStore(rootURL: rootURL)
    return (store, rootURL)
}

private func runnerTestProfile() -> WorkloadProfile {
    WorkloadProfile(
        name: "test",
        description: "Tiny runner test profile",
        phases: [
            WorkloadPhase(label: "Idle", kind: .idle, duration: 0.01)
        ]
    )
}

private func cachedNetworkTestProfile() -> WorkloadProfile {
    WorkloadProfile(
        name: "cached-network-test",
        description: "Tiny cached network test profile",
        phases: [
            WorkloadPhase(label: "Cached Network", kind: .cachedNetwork, duration: 0.01, megabytes: 1, recordCount: 2)
        ]
    )
}

/// A fixed context, so runner tests never read the host's sysctl or sysfs.
/// The real capture is slow enough under a parallel test run to use up the
/// 30 ms these tests give a whole workload run.
private func runnerTestContext(
    runID: UUID,
    capturePoint: WorkloadContextCapturePoint,
    date: Date,
    sample: BatterySample?
) -> WorkloadSystemContext {
    WorkloadSystemContext(
        id: UUID(),
        runID: runID,
        capturedAt: date,
        capturePoint: capturePoint,
        osVersion: "test",
        modelIdentifier: nil,
        processorCount: 1,
        activeProcessorCount: 1,
        thermalState: "nominal",
        lowPowerModeEnabled: nil,
        powerSource: sample?.powerSource,
        batteryLevel: sample?.level
    )
}

private func runnerSample(level: Double, timestamp: Date, powerSource: String) -> BatterySample {
    BatterySample(
        timestamp: timestamp,
        level: level,
        currentCapacity: Int(level),
        maxCapacity: 100,
        isCharging: powerSource == "AC Power",
        powerSource: powerSource,
        timeRemainingMinutes: 120
    )
}

private final class LockedLevelSequence: @unchecked Sendable {
    private let lock = NSLock()
    private var levels: [Double]

    init(_ levels: [Double]) {
        self.levels = levels
    }

    func next() -> Double {
        lock.withLock {
            guard !levels.isEmpty else {
                return 4
            }

            return levels.removeFirst()
        }
    }
}
