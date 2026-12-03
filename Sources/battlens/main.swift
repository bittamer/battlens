import Foundation

struct ParsedArguments {
    let command: String?
    let positionals: [String]
    let options: [String: String]
    let flags: Set<String>

    init(arguments: [String]) throws {
        command = arguments.first

        var options: [String: String] = [:]
        var flags: Set<String> = []
        var positionals: [String] = []
        var index = 1

        while index < arguments.count {
            let argument = arguments[index]
            guard argument.hasPrefix("--") else {
                positionals.append(argument)
                index += 1
                continue
            }

            let name = String(argument.dropFirst(2))
            let nextIndex = index + 1
            if nextIndex < arguments.count, !arguments[nextIndex].hasPrefix("--") {
                let value = arguments[nextIndex]
                options[name] = value
                index += 2
            } else {
                flags.insert(name)
                index += 1
            }
        }

        self.options = options
        self.flags = flags
        self.positionals = positionals
    }

    func int(_ key: String, default defaultValue: Int) throws -> Int {
        guard let rawValue = options[key] else {
            return defaultValue
        }

        guard let value = Int(rawValue) else {
            throw BattLensError.message("Option --\(key) expects an integer.")
        }

        return value
    }

    func double(_ key: String, default defaultValue: Double) throws -> Double {
        guard let rawValue = options[key] else {
            return defaultValue
        }

        guard let value = Double(rawValue) else {
            throw BattLensError.message("Option --\(key) expects a number.")
        }

        return value
    }

    func string(_ key: String) -> String? {
        options[key]
    }

    func hasFlag(_ key: String) -> Bool {
        flags.contains(key)
    }

    func positional(_ index: Int) -> String? {
        guard positionals.indices.contains(index) else {
            return nil
        }

        return positionals[index]
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())

do {
    let parsed = try ParsedArguments(arguments: arguments)
    let store = try BattLensStore()

    switch parsed.command {
    case nil, "help", "--help":
        printHelp()

    case "where":
        print(store.rootURL.path)

    case "snapshot":
        let snapshot = try BatteryReader.readSnapshot()
        try store.appendSample(snapshot)
        print("Logged \(String(format: "%.1f%%", snapshot.level)) at \(Formatters.timestamp.string(from: snapshot.timestamp)) (\(snapshot.powerSource)).")

    case "test":
        if parsed.hasFlag("list-profiles") {
            printWorkloadProfiles()
            break
        }

        let profileName = parsed.string("profile") ?? "office"
        guard let profile = WorkloadProfileCatalog.profile(named: profileName) else {
            throw BattLensError.message(
                "Unknown workload profile: \(profileName). Run `battlens test --list-profiles` to see available profiles."
            )
        }

        let duration = try DurationParser.parse(parsed.string("duration") ?? "1h")
        let interval = TimeInterval(try parsed.int("interval", default: 30))
        let stopAt = try parsed.double("stop-at", default: 20)
        let networkMode = try WorkloadNetworkMode.parse(parsed.string("network"))

        let options = WorkloadTestOptions(
            profile: profile,
            requestedDuration: duration,
            sampleInterval: interval,
            stopAtBatteryLevel: stopAt,
            allowPluggedIn: parsed.hasFlag("allow-plugged-in"),
            verbose: parsed.hasFlag("verbose"),
            networkMode: networkMode
        )
        let runner = WorkloadRunner(store: store, options: options)
        let result = try runner.run()
        // The runner writes progress with Console.info. Use it here too so
        // the summary cannot overtake those lines when stdout is a pipe.
        Console.info(WorkloadTestSummaryRenderer.render(result: result, dataDirectory: store.rootURL))

    case "track":
        let interval = try parsed.int("interval", default: 300)
        guard interval > 0 else {
            throw BattLensError.message("Option --interval must be greater than 0.")
        }

        let duration = parsed.string("duration").flatMap(TimeInterval.init)
        if let duration, duration <= 0 {
            throw BattLensError.message("Option --duration must be greater than 0.")
        }

        if let existingState = try store.loadState(),
           existingState.isFresh(at: Date()),
           processIsRunning(existingState.trackerPID) {
            // A distinct status, without the help text, so the systemd unit's
            // RestartPreventExitStatus= stops relaunching while another
            // tracker runs.
            Console.error(
                "battlens: BattLens is already tracking with PID \(existingState.trackerPID). Stop the existing tracker before starting another one."
            )
            exit(SystemdUserUnit.alreadyTrackingExitStatus)
        }

        let verbose = parsed.hasFlag("verbose")
        let service = TrackerService(store: store, interval: TimeInterval(interval), duration: duration, verbose: verbose)
        try service.run()

    case "report":
        let days = try parsed.int("days", default: 7)
        let sessionLimit = try parsed.int("sessions", default: 6)
        guard days > 0 else {
            throw BattLensError.message("Option --days must be greater than 0.")
        }

        guard sessionLimit > 0 else {
            throw BattLensError.message("Option --sessions must be greater than 0.")
        }

        if parsed.hasFlag("tests") {
            let renderer = WorkloadReportRenderer(
                runs: try store.loadWorkloadRuns(),
                contexts: try store.loadWorkloadContexts(),
                now: Date()
            )
            print(renderer.render(days: days, limit: sessionLimit, profileName: parsed.string("profile")))
            break
        }

        let plain = parsed.hasFlag("plain") || ProcessInfo.processInfo.environment["NO_COLOR"] != nil || isatty(STDOUT_FILENO) == 0
        let now = Date()
        let liveSample = try? BatteryReader.readSnapshot(now: now)
        let renderer = ReportRenderer(
            samples: try store.loadSamples(),
            awakeSpans: try store.loadAwakeSpans(),
            state: try store.loadState(),
            useColor: !plain,
            now: now,
            liveSample: liveSample
        )
        print(renderer.render(days: days, sessionLimit: sessionLimit))

    case "tests":
        let action = parsed.positional(0) ?? "list"

        switch action {
        case "list":
            let days = try parsed.int("days", default: 30)
            let limit = try parsed.int("sessions", default: 20)
            guard days > 0 else {
                throw BattLensError.message("Option --days must be greater than 0.")
            }
            guard limit > 0 else {
                throw BattLensError.message("Option --sessions must be greater than 0.")
            }

            let renderer = WorkloadReportRenderer(
                runs: try store.loadWorkloadRuns(),
                contexts: try store.loadWorkloadContexts(),
                now: Date()
            )
            print(renderer.render(days: days, limit: limit, profileName: parsed.string("profile"), includeID: true))

        case "show":
            guard let runID = parsed.positional(1) else {
                throw BattLensError.message("Usage: battlens tests show <run-id>")
            }

            let runs = try store.loadWorkloadRuns()
            let run = try resolveWorkloadRun(idPrefix: runID, runs: runs)
            let renderer = WorkloadTestDetailRenderer(
                events: try store.loadWorkloadEvents(),
                contexts: try store.loadWorkloadContexts()
            )
            print(renderer.render(run: run))

        case "export":
            let csv = try WorkloadTestsCSVExporter.render(store: store)
            if let outputPath = parsed.string("output"), outputPath != "-" {
                let outputURL = URL(
                    fileURLWithPath: outputPath,
                    relativeTo: URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
                ).standardizedFileURL
                try WorkloadTestsCSVExporter.write(csv, to: outputURL)
                print("Exported workload test CSV to \(outputURL.path)")
            } else {
                FileHandle.standardOutput.write(Data(csv.utf8))
            }

        default:
            throw BattLensError.message("Unknown tests action: \(action)")
        }

    case "export":
        let csv = try RawDataCSVExporter.render(store: store)
        if let outputPath = parsed.string("output"), outputPath != "-" {
            let outputURL = URL(
                fileURLWithPath: outputPath,
                relativeTo: URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
            ).standardizedFileURL
            try RawDataCSVExporter.write(csv, to: outputURL)
            print("Exported raw data CSV to \(outputURL.path)")
        } else {
            FileHandle.standardOutput.write(Data(csv.utf8))
        }

    case "tui", "dashboard":
        let refresh = try parsed.int("refresh", default: 5)
        let days = try parsed.int("days", default: 7)
        let sessionLimit = try parsed.int("sessions", default: 8)
        guard refresh > 0 else {
            throw BattLensError.message("Option --refresh must be greater than 0.")
        }

        guard days >= 0 else {
            throw BattLensError.message("Option --days must be 0 or greater.")
        }

        guard sessionLimit > 0 else {
            throw BattLensError.message("Option --sessions must be greater than 0.")
        }

        let dashboard = TerminalDashboard(
            store: store,
            options: DashboardOptions(
                refreshInterval: TimeInterval(refresh),
                days: days,
                sessionLimit: sessionLimit
            )
        )
        try dashboard.run()

    case "install-agent":
        let interval = try parsed.int("interval", default: 300)
        guard interval > 0 else {
            throw BattLensError.message("Option --interval must be greater than 0.")
        }

        let executablePath = PlatformInfo.absolutePath(
            parsed.string("executable")
                ?? PlatformInfo.runningExecutablePath()
                ?? CommandLine.arguments[0]
        )
        try BackgroundAgent.install(store: store, executablePath: executablePath, interval: interval)
        print("Installed \(PlatformInfo.agentNoun) at \(try BackgroundAgent.displayPath())")
        #if os(Linux)
        if executablePath.contains("/.build/") {
            print("""
                Note: \(executablePath) is inside a SwiftPM build directory.
                `swift package clean` or a rebuild will remove or replace it and break the service.
                Install the binary somewhere stable first, then install the service from there:
                  install -Dm755 \(PlatformInfo.shellQuoted(executablePath)) ~/.local/bin/battlens
                  ~/.local/bin/battlens install-agent
                """)
        }
        print(BackgroundAgent.lingerNote())
        #endif

    case "uninstall-agent":
        try BackgroundAgent.uninstall()
        print("Removed BattLens \(PlatformInfo.agentNoun).")

    default:
        throw BattLensError.message("Unknown command: \(parsed.command ?? "")")
    }
} catch {
    Console.error("battlens: \(error.localizedDescription)")
    printHelp(to: .standardError)
    exit(1)
}

func printHelp(to stream: FileHandle = .standardOutput) {
    let text = """
    battlens

    A \(PlatformInfo.osName) CLI that logs battery level, charge states, and laptop awake time over time.

    Commands:
      help                      Show this help text
      where                     Print the data directory
      snapshot                  Record a single battery sample now
      test                      Run a controlled battery workload test
      track                     Run the tracker in the foreground
      report                    Render charts plus charge and discharge estimates
      tests                     Browse and export workload test history
      export                    Export all raw stored data as CSV
      tui                       Open the interactive terminal dashboard
      dashboard                 Alias for tui
      install-agent             \(PlatformInfo.installAgentHelp)
      uninstall-agent           \(PlatformInfo.uninstallAgentHelp)

    Key options:
      battlens test --profile office --duration 1h --stop-at 20
      battlens test --profile developer --duration 90m --interval 30 --verbose
      battlens test --profile browser-media --duration 2h --network off
      battlens test --profile browser-media --duration 2h --network cached
      battlens test --list-profiles
      battlens track --interval 300 --verbose
      battlens track --interval 60 --duration 180
      battlens report --days 7 --sessions 8
      battlens report --tests
      battlens tests list
      battlens tests show <run-id>
      battlens tests export --output battlens-workload-runs.csv
      battlens export --output battlens-raw.csv
      battlens tui --refresh 5 --days 7 --sessions 8
      battlens dashboard --refresh 5 --days 7
      battlens install-agent --interval 300 --executable /path/to/battlens

    Environment:
      BATTLENS_DATA_DIR         Override the default data directory
    """ + PlatformInfo.extraEnvironmentHelp.map { "\n  " + $0 }.joined()

    stream.write(Data((text + "\n").utf8))
}

func printWorkloadProfiles() {
    var lines = ["Available workload profiles:"]

    for profile in WorkloadProfileCatalog.all {
        let duration = formatDuration(profile.cycleDuration)
        lines.append("  \(profile.name.padding(toLength: 14, withPad: " ", startingAt: 0)) \(duration.padding(toLength: 7, withPad: " ", startingAt: 0)) \(profile.description)")
    }

    print(lines.joined(separator: "\n"))
}

func resolveWorkloadRun(idPrefix: String, runs: [WorkloadRun]) throws -> WorkloadRun {
    let normalizedPrefix = idPrefix.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !normalizedPrefix.isEmpty else {
        throw BattLensError.message("Run ID cannot be empty.")
    }

    let matches = runs.filter { $0.id.uuidString.lowercased().hasPrefix(normalizedPrefix) }

    if matches.count == 1, let run = matches.first {
        return run
    }

    if matches.isEmpty {
        throw BattLensError.message("No workload test run matched ID prefix \(idPrefix).")
    }

    throw BattLensError.message("Run ID prefix \(idPrefix) is ambiguous. Use more characters.")
}
