import Foundation
import Testing
@testable import battlens

@Test
func builtInWorkloadProfilesMatchMVPPhasePlan() throws {
    #expect(WorkloadProfileCatalog.all.map(\.name) == ["office", "developer", "browser-media"])

    let office = try #require(WorkloadProfileCatalog.profile(named: "office"))
    #expect(office.phases.map(\.kind) == [.idle, .textProcessing, .cpuBurst, .fileIO, .idle])
    #expect(abs(office.cycleDuration - 71) < 0.001)

    let developer = try #require(WorkloadProfileCatalog.profile(named: "developer"))
    #expect(developer.phases.map(\.kind) == [.cpuBurst, .fileIO, .jsonParsing, .memoryTouch, .idle])
    #expect(abs(developer.cycleDuration - 70) < 0.001)

    let browserMedia = try #require(WorkloadProfileCatalog.profile(named: "browser-media"))
    #expect(browserMedia.phases.map(\.kind) == [.cachedNetwork, .htmlProcessing, .imageProcessing, .jsonParsing, .idle])
    #expect(abs(browserMedia.cycleDuration - 60) < 0.001)
}

@Test
func builtInWorkloadProfilesStayWithinSafetyBounds() {
    for profile in WorkloadProfileCatalog.all {
        #expect(profile.isValid)
        #expect(profile.validationErrors.isEmpty)

        for phase in profile.phases {
            #expect(phase.duration > 0)
            #expect(phase.duration <= WorkloadProfileLimits.maxPhaseDuration)
            #expect(phase.intensity > 0)
            #expect(phase.intensity <= 1)

            if phase.kind == .fileIO, let megabytes = phase.megabytes {
                #expect(megabytes <= WorkloadProfileLimits.maxFileIOMegabytes)
            }

            if phase.kind == .memoryTouch, let megabytes = phase.megabytes {
                #expect(megabytes <= WorkloadProfileLimits.maxMemoryMegabytes)
            }

            if phase.kind == .cachedNetwork, let megabytes = phase.megabytes {
                #expect(megabytes <= WorkloadProfileLimits.maxCachedNetworkMegabytes)
            }
        }
    }
}

@Test
func workloadProfileValidationReportsUnsafePhaseValues() {
    let invalid = WorkloadProfile(
        name: " ",
        description: "Invalid profile",
        phases: [
            WorkloadPhase(
                label: "",
                kind: .fileIO,
                duration: 0,
                intensity: 1.5,
                workerFraction: 2,
                workerCount: 0,
                megabytes: WorkloadProfileLimits.maxFileIOMegabytes + 1,
                recordCount: 0
            )
        ]
    )

    let errors = invalid.validationErrors

    #expect(!invalid.isValid)
    #expect(errors.contains("Profile name cannot be empty."))
    #expect(errors.contains { $0.contains("Label cannot be empty.") })
    #expect(errors.contains { $0.contains("Duration must be greater than 0.") })
    #expect(errors.contains { $0.contains("Intensity must be greater than 0") })
    #expect(errors.contains { $0.contains("File I/O phases are limited") })
}

@Test
func workloadProfileLookupIsCaseAndWhitespaceInsensitive() throws {
    let profile = try #require(WorkloadProfileCatalog.profile(named: "  DeVeLoPeR "))
    #expect(profile.name == "developer")
}
