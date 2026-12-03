import Foundation

struct WorkloadProfile: Codable, Equatable {
    let name: String
    let description: String
    let phases: [WorkloadPhase]

    var cycleDuration: TimeInterval {
        phases.reduce(0) { $0 + $1.duration }
    }

    var validationErrors: [String] {
        var errors: [String] = []

        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            errors.append("Profile name cannot be empty.")
        }

        if phases.isEmpty {
            errors.append("Profile must contain at least one phase.")
        }

        for (index, phase) in phases.enumerated() {
            errors.append(contentsOf: phase.validationErrors.map { "Phase \(index + 1): \($0)" })
        }

        return errors
    }

    var isValid: Bool {
        validationErrors.isEmpty
    }
}

struct WorkloadPhase: Codable, Equatable {
    let label: String
    let kind: WorkloadPhaseKind
    let duration: TimeInterval
    let intensity: Double
    let workerFraction: Double?
    let workerCount: Int?
    let megabytes: Int?
    let recordCount: Int?

    init(
        label: String,
        kind: WorkloadPhaseKind,
        duration: TimeInterval,
        intensity: Double = 0.5,
        workerFraction: Double? = nil,
        workerCount: Int? = nil,
        megabytes: Int? = nil,
        recordCount: Int? = nil
    ) {
        self.label = label
        self.kind = kind
        self.duration = duration
        self.intensity = intensity
        self.workerFraction = workerFraction
        self.workerCount = workerCount
        self.megabytes = megabytes
        self.recordCount = recordCount
    }

    var validationErrors: [String] {
        var errors: [String] = []

        if label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            errors.append("Label cannot be empty.")
        }

        if duration <= 0 {
            errors.append("Duration must be greater than 0.")
        } else if duration > WorkloadProfileLimits.maxPhaseDuration {
            errors.append("Duration must be \(Int(WorkloadProfileLimits.maxPhaseDuration)) seconds or less.")
        }

        if intensity <= 0 || intensity > 1 {
            errors.append("Intensity must be greater than 0 and no more than 1.")
        }

        if let workerFraction, workerFraction <= 0 || workerFraction > 1 {
            errors.append("Worker fraction must be greater than 0 and no more than 1.")
        }

        if let workerCount, workerCount <= 0 {
            errors.append("Worker count must be greater than 0.")
        }

        if let megabytes {
            if megabytes <= 0 {
                errors.append("Megabytes must be greater than 0.")
            } else if kind == .fileIO, megabytes > WorkloadProfileLimits.maxFileIOMegabytes {
                errors.append("File I/O phases are limited to \(WorkloadProfileLimits.maxFileIOMegabytes) MB.")
            } else if kind == .memoryTouch, megabytes > WorkloadProfileLimits.maxMemoryMegabytes {
                errors.append("Memory phases are limited to \(WorkloadProfileLimits.maxMemoryMegabytes) MB.")
            } else if kind == .cachedNetwork, megabytes > WorkloadProfileLimits.maxCachedNetworkMegabytes {
                errors.append("Cached network phases are limited to \(WorkloadProfileLimits.maxCachedNetworkMegabytes) MB.")
            }
        }

        if let recordCount, recordCount <= 0 {
            errors.append("Record count must be greater than 0.")
        }

        return errors
    }
}

enum WorkloadPhaseKind: String, Codable, Equatable {
    case idle
    case cpuBurst
    case fileIO
    case memoryTouch
    case textProcessing
    case jsonParsing
    case htmlProcessing
    case imageProcessing
    case cachedNetwork
}

enum WorkloadProfileLimits {
    static let maxPhaseDuration: TimeInterval = 300
    static let maxFileIOMegabytes = 64
    static let maxMemoryMegabytes = 256
    static let maxCachedNetworkMegabytes = 16
    static let defaultTextRecordCount = 250
    static let defaultJSONRecordCount = 500
    static let defaultHTMLDocumentCount = 24
    static let defaultImageCount = 4
    static let defaultCachedNetworkRequestCount = 6
}

enum WorkloadProfileCatalog {
    static let office = WorkloadProfile(
        name: "office",
        description: "Light document-style work, short compute bursts, small file activity, and realistic idle gaps.",
        phases: [
            WorkloadPhase(label: "Idle", kind: .idle, duration: 20, intensity: 0.1),
            WorkloadPhase(label: "Text processing", kind: .textProcessing, duration: 10, intensity: 0.25, recordCount: 200),
            WorkloadPhase(label: "Light CPU burst", kind: .cpuBurst, duration: 8, intensity: 0.35, workerFraction: 0.25),
            WorkloadPhase(label: "Small file I/O", kind: .fileIO, duration: 8, intensity: 0.25, megabytes: 16),
            WorkloadPhase(label: "Idle", kind: .idle, duration: 25, intensity: 0.1)
        ]
    )

    static let developer = WorkloadProfile(
        name: "developer",
        description: "Build-like CPU work, file scanning, JSON parsing, bounded memory touch, and cooling gaps.",
        phases: [
            WorkloadPhase(label: "Compile-like CPU burst", kind: .cpuBurst, duration: 20, intensity: 0.65, workerFraction: 0.5),
            WorkloadPhase(label: "File tree simulation", kind: .fileIO, duration: 15, intensity: 0.55, megabytes: 64),
            WorkloadPhase(label: "JSON parsing", kind: .jsonParsing, duration: 10, intensity: 0.5, recordCount: 750),
            WorkloadPhase(label: "Memory touch", kind: .memoryTouch, duration: 10, intensity: 0.45, megabytes: 256),
            WorkloadPhase(label: "Idle", kind: .idle, duration: 15, intensity: 0.1)
        ]
    )

    static let browserMedia = WorkloadProfile(
        name: "browser-media",
        description: "Generated web pages, image decode/transform work, media-like cadence, and optional cached network replay.",
        phases: [
            WorkloadPhase(label: "Cached network replay", kind: .cachedNetwork, duration: 8, intensity: 0.25, megabytes: 4, recordCount: 6),
            WorkloadPhase(label: "Generated page parsing", kind: .htmlProcessing, duration: 14, intensity: 0.35, recordCount: 24),
            WorkloadPhase(label: "Image decode and transform", kind: .imageProcessing, duration: 12, intensity: 0.45, recordCount: 4),
            WorkloadPhase(label: "Media cadence parsing", kind: .jsonParsing, duration: 8, intensity: 0.35, recordCount: 300),
            WorkloadPhase(label: "Reading pause", kind: .idle, duration: 18, intensity: 0.1)
        ]
    )

    static let all: [WorkloadProfile] = [
        office,
        developer,
        browserMedia
    ]

    static func profile(named name: String) -> WorkloadProfile? {
        let normalizedName = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return all.first { $0.name.lowercased() == normalizedName }
    }
}
