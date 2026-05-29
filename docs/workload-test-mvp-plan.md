# BattLens Workload Test MVP Implementation Plan

## Goal

Add an optional `battlens test` command that runs a controlled, repeatable, real-world-style battery rundown workload while BattLens records battery samples. The MVP should answer one question well:

> Under a known workload profile, how quickly does this Mac discharge, and what full-battery runtime does that imply?

The MVP should be safe, terminal-native, dependency-light, and aligned with the existing BattLens architecture:

- native Swift CLI
- local NDJSON storage
- battery sampling through `BatteryReader`
- reports rendered in the terminal
- no background stress behavior unless the user explicitly starts it

## MVP Scope

### Included

- New `test` CLI command.
- Two built-in profiles:
  - `office`
  - `developer`
- Controlled workload primitives:
  - idle gaps
  - CPU bursts
  - file I/O
  - memory touch/scan
  - lightweight local parsing/compression-like work
- Frequent battery sampling during the run.
- Automatic stop conditions:
  - elapsed duration reached
  - battery level reaches `--stop-at`
  - user sends Ctrl-C or SIGTERM
  - system switches to AC power, unless explicitly allowed
- Workload run metadata stored separately from ordinary samples.
- Basic per-run summary printed when the test ends.
- Basic test history in `report`.
- Tests for parsing, workload models, storage, and summary calculations.

### Excluded From MVP

- Browser automation.
- GPU workload.
- Video playback simulation.
- Audio/video call simulation.
- External network traffic.
- Charts beyond the current terminal report style.
- LaunchAgent integration for running tests unattended.
- Thermal sensor/private API integration.
- A full benchmark scoring system.

## User Experience

### Primary Commands

```bash
battlens test --profile office --duration 1h --stop-at 20
battlens test --profile developer --duration 90m --interval 30 --verbose
battlens test --list-profiles
battlens report --days 7 --sessions 8 --tests
```

### Defaults

- `--profile office`
- `--duration 1h`
- `--interval 30`
- `--stop-at 20`
- stop if AC power is connected
- store all test records under the existing BattLens data directory

### CLI Options

| Option | Default | Description |
| --- | ---: | --- |
| `--profile` | `office` | Built-in workload profile to run. |
| `--duration` | `1h` | Maximum test duration. Supports `s`, `m`, and `h`. |
| `--interval` | `30` | Battery sample interval in seconds. |
| `--stop-at` | `20` | Stop when battery percentage is at or below this level. |
| `--allow-plugged-in` | `false` | Continue even if AC power is connected. Mostly for development. |
| `--verbose` | `false` | Print phase changes and sample updates. |
| `--list-profiles` | `false` | Print available profiles and exit. |

### Example Completion Output

```text
BattLens workload test complete

Profile: developer
Started: 2026-05-29 14:10:05
Ended: 2026-05-29 15:40:08
Duration: 1h 30m
Battery: 82.1% -> 48.4% (-33.7%)
Drain rate: 22.5% / hour
Estimated full-battery runtime: 4h 27m
Stop reason: duration reached
Data: ~/Library/Application Support/battlens
```

## Architecture

### New Source Files

Add these files under `Sources/`:

| File | Purpose |
| --- | --- |
| `WorkloadModels.swift` | Codable models for profiles, runs, events, summaries, stop reasons, and phase kinds. |
| `WorkloadProfiles.swift` | Built-in `office` and `developer` profile definitions. |
| `WorkloadRunner.swift` | Runs workload phases, samples battery, checks stop conditions, handles signals, and writes records. |
| `WorkloadPrimitives.swift` | CPU, file I/O, memory, idle, and parsing primitives. |
| `WorkloadReportRenderer.swift` | Renders recent workload runs for `report --tests`. |
| `DurationParser.swift` | Shared parser for duration values like `30m`, `1h`, and `90s`. |

Keep the implementation in the executable target. The current package has one target, so this is consistent with the existing codebase.

### Storage Additions

Extend `BattLensStore` with two new URLs:

```swift
let workloadRunsURL: URL
let workloadEventsURL: URL
```

Stored files:

```text
workload-runs.ndjson
workload-events.ndjson
```

Add methods:

```swift
func appendWorkloadRun(_ run: WorkloadRun) throws
func updateWorkloadRun(_ run: WorkloadRun) throws
func appendWorkloadEvent(_ event: WorkloadEvent) throws
func loadWorkloadRuns() throws -> [WorkloadRun]
func loadWorkloadEvents() throws -> [WorkloadEvent]
```

Because existing storage is append-oriented NDJSON, prefer immutable event records and append a final run record at completion. For MVP, avoid in-place mutation. A run can have `status: .started` and a later `status: .completed` record with the same `id`; loaders should keep the newest record per ID.

## Data Models

### WorkloadRun

```swift
struct WorkloadRun: Codable, Identifiable {
    let id: UUID
    let profileName: String
    let startedAt: Date
    let endedAt: Date?
    let status: WorkloadRunStatus
    let stopReason: WorkloadStopReason?
    let requestedDuration: TimeInterval
    let sampleInterval: TimeInterval
    let stopAtBatteryLevel: Double
    let allowPluggedIn: Bool
    let startBatteryLevel: Double?
    let endBatteryLevel: Double?
    let summary: WorkloadRunSummary?
}
```

### WorkloadRunStatus

```swift
enum WorkloadRunStatus: String, Codable {
    case started
    case completed
    case interrupted
    case failed
}
```

### WorkloadStopReason

```swift
enum WorkloadStopReason: String, Codable {
    case durationReached
    case batteryThresholdReached
    case switchedToACPower
    case signal
    case error
}
```

### WorkloadRunSummary

```swift
struct WorkloadRunSummary: Codable {
    let elapsedDuration: TimeInterval
    let consumedPercent: Double
    let averageDrainPercentPerHour: Double?
    let estimatedFullBatteryRuntime: TimeInterval?
    let sampleCount: Int
}
```

### WorkloadEvent

```swift
struct WorkloadEvent: Codable, Identifiable {
    let id: UUID
    let runID: UUID
    let timestamp: Date
    let kind: WorkloadEventKind
    let message: String
    let batteryLevel: Double?
}
```

### WorkloadEventKind

```swift
enum WorkloadEventKind: String, Codable {
    case runStarted
    case runCompleted
    case phaseStarted
    case phaseCompleted
    case sample
    case warning
    case error
}
```

## Built-In Profiles

### Office Profile

Intent: approximate document work, messaging, browsing pauses, and light multitasking without external apps.

Loop shape:

| Phase | Duration | Behavior |
| --- | ---: | --- |
| Idle | 20s | Sleep the runner while the Mac remains awake. |
| Text processing | 10s | Generate, tokenize, sort, and scan strings in memory. |
| Light CPU burst | 8s | Hash/checksum loops at moderate intensity. |
| File I/O | 8s | Write/read small temp files, then delete or reuse. |
| Idle | 25s | Another quiet period. |

Target: mostly low-to-moderate load, with short spikes.

### Developer Profile

Intent: approximate builds, indexing, test runs, and file-heavy project work.

Loop shape:

| Phase | Duration | Behavior |
| --- | ---: | --- |
| CPU burst | 20s | Deterministic compute loop across available cores, capped below all-out stress. |
| File tree simulation | 15s | Create nested temp files, scan metadata, read content, delete batch. |
| JSON parsing | 10s | Generate and decode arrays/dictionaries with `JSONEncoder` and `JSONDecoder`. |
| Memory touch | 10s | Allocate bounded buffers and stride through them. |
| Idle | 15s | Cooling/think time. |

Target: moderate-to-heavy but not a thermal torture test.

## Workload Primitive Design

### CPU Burst

Use deterministic math/checksum loops that are hard for the optimizer to eliminate.

Implementation notes:

- Use `DispatchQueue.concurrentPerform` or a fixed number of worker tasks.
- Default worker count should be conservative:
  - office: `max(1, activeProcessorCount / 4)`
  - developer: `max(1, activeProcessorCount / 2)`
- Keep a shared atomic-ish stop flag. Swift Atomics is not currently a dependency, so for MVP use a `DispatchQueue`-protected boolean or `NSLock`.
- Use `Date()` checks to end on time.
- Store final checksum in a local variable that is read after the loop.

### File I/O

Use only a BattLens-owned temp directory:

```text
~/Library/Application Support/battlens/workload-temp/
```

Implementation notes:

- Create files with deterministic pseudo-random content.
- Keep total temp data bounded, for example 64 MB for MVP.
- Delete files after each phase or at the end of the run.
- Always clean up in `defer`.

### Memory Touch

Implementation notes:

- Keep allocations bounded:
  - office: 64 MB
  - developer: 256 MB
- Touch memory using stride writes and reads so pages are actually used.
- Release buffers after each phase.
- Avoid intentionally triggering swap in MVP.

### Idle

Use `RunLoop.current.run(until:)` or `Thread.sleep(forTimeInterval:)`.

### Local Parsing

Use Foundation-only work:

- JSON encode/decode generated records.
- String tokenization and sorting.
- Date formatting/parsing loops if useful.

## Runner Flow

1. Parse CLI options.
2. Validate duration, interval, and battery threshold.
3. Resolve profile.
4. Read initial battery snapshot.
5. Unless `--allow-plugged-in` is set, fail fast if the Mac is not on battery.
6. Create a `WorkloadRun` with `status: .started`.
7. Append `runStarted` event.
8. Install SIGINT/SIGTERM handlers.
9. Start a repeating sample timer or sample opportunistically between phases.
10. Loop through profile phases until a stop condition is reached.
11. On each phase:
    - append `phaseStarted`
    - execute primitive
    - append `phaseCompleted`
    - sample battery
    - check stop conditions
12. On completion:
    - read final battery snapshot
    - compute summary
    - append completed/interrupted/failed run record
    - append `runCompleted` event
    - clean temp files
    - print completion summary

## Sampling Strategy

MVP should sample:

- at run start
- at every `--interval`
- after each phase
- at run end

Implementation options:

1. Use a `Timer` on the main run loop.
2. Use a dedicated sampling queue.
3. Keep the MVP simpler: before and after each phase, check whether the sample interval has elapsed.

Recommended MVP choice: option 3. The phases are short and bounded, so sampling stays close enough without adding concurrency complexity.

## Stop Conditions

Check after every phase and before starting the next one:

- `Date() >= startedAt + requestedDuration`
- latest sample level `<= stopAtBatteryLevel`
- latest sample is not on battery and `allowPluggedIn == false`
- signal flag is set

Validate `--stop-at`:

- allow `5...95`
- default to `20`
- reject lower than 5 unless a future `--force-low-battery` option is added

## Reporting

### Completion Summary

Compute from samples whose timestamps fall within the run interval:

- start level
- end level
- consumed percent
- elapsed duration
- average drain percent/hour
- estimated full-battery runtime
- sample count

Formula:

```text
drain %/hour = consumedPercent / elapsedSeconds * 3600
estimated full runtime = elapsedSeconds / consumedPercent * 100
```

Only show estimates when:

- consumed percent is at least `1.0`
- elapsed duration is greater than zero

### `report --tests`

Extend `report` with `--tests`.

Initial output:

```text
Recent workload tests

Profile      When                 Duration   Battery        Drain/hr   Est. runtime   Stop
developer    2026-05-29 14:10     1h 30m     82.1 -> 48.4   22.5%      4h 27m         duration
office       2026-05-28 09:15     1h 00m     91.0 -> 78.8   12.2%      8h 12m         duration
```

Keep the existing normal report unchanged unless `--tests` is passed.

## CLI Integration

Update `Sources/main.swift`:

- Add `case "test":`.
- Add `--list-profiles` handling.
- Add duration parsing using `DurationParser`.
- Add help text examples.
- Add `--tests` to report handling.

Suggested help additions:

```text
  test                      Run a controlled battery workload test

Key options:
  battlens test --profile office --duration 1h --stop-at 20
  battlens test --profile developer --duration 90m --interval 30 --verbose
  battlens test --list-profiles
  battlens report --tests
```

## Tests

Add or extend tests under `Tests/battlensTests/`.

### New Test Files

| File | Coverage |
| --- | --- |
| `DurationParserTests.swift` | `30s`, `10m`, `1h`, bare seconds, invalid values. |
| `WorkloadProfileTests.swift` | Built-in profile names, phase order, bounded durations/intensities. |
| `WorkloadSummaryTests.swift` | Drain rate and estimated runtime calculations. |
| `WorkloadStorageTests.swift` | Append/load run records and events, newest run record per ID. |

### Manual Verification

Use short runs:

```bash
swift build
.build/debug/battlens test --profile office --duration 2m --interval 15 --stop-at 5 --allow-plugged-in --verbose
.build/debug/battlens test --profile developer --duration 2m --interval 15 --stop-at 5 --allow-plugged-in --verbose
.build/debug/battlens report --tests
swift test
```

Use a real unplugged run only after the short plugged-in development run behaves correctly:

```bash
.build/debug/battlens test --profile office --duration 30m --interval 30 --stop-at 20 --verbose
```

## Safety And User Trust

The MVP should be intentionally boring and predictable:

- No hidden persistence.
- No LaunchAgent for tests.
- No external network traffic.
- No private thermal APIs.
- No writing outside BattLens data/temp directories.
- No continuing after the user plugs into AC unless `--allow-plugged-in` is set.
- Always print why the test stopped.
- Always clean temporary files.
- Warn that results are more meaningful when screen brightness, foreground apps, and ambient conditions are similar across runs.

## Implementation Phases

### Phase 1: Models And Storage

1. Add workload run/event models.
2. Add storage URLs and append/load methods.
3. Add summary calculation helper.
4. Add storage and summary tests.

Acceptance criteria:

- `swift test` passes.
- Workload runs/events round-trip through NDJSON.
- Summary math handles low/zero drain without bogus estimates.

### Phase 2: Profiles And Primitives

1. Add profile definitions.
2. Implement CPU, file I/O, memory, idle, and parsing primitives.
3. Add bounded temp directory cleanup.
4. Add profile tests.

Acceptance criteria:

- Built-in profiles are discoverable.
- Primitives can run for very short durations in tests or manual commands.
- Temp files are cleaned after normal completion and interruption.

### Phase 3: Runner And CLI

1. Add `WorkloadRunner`.
2. Add signal handling.
3. Add `battlens test` command.
4. Add help text.
5. Add manual short-run verification.

Acceptance criteria:

- `battlens test --list-profiles` works.
- A 2-minute plugged-in development run works with `--allow-plugged-in`.
- Ctrl-C records an interrupted run and prints a summary if possible.
- Unplugged run stops at duration or threshold.

### Phase 4: Report Integration

1. Add `WorkloadReportRenderer`.
2. Add `report --tests`.
3. Include recent runs in a compact table.
4. Add tests for formatting if practical.

Acceptance criteria:

- `battlens report --tests` shows recent workload runs.
- Normal `battlens report` behavior remains unchanged.

## Risks And Mitigations

| Risk | Mitigation |
| --- | --- |
| Workload is too synthetic to be useful. | Name profiles honestly and keep them repeatable; add richer profiles later. |
| CPU loop gets optimized away. | Use checksum state that is read after the loop. |
| Test drains battery too far. | Default `--stop-at 20`; reject thresholds below 5. |
| Duplicate samples if background tracking is active. | Summaries use run time windows; duplicate samples near the same timestamp are acceptable for MVP. |
| Temp files remain after a crash. | Use a fixed temp directory and clean it at the start and end of each run. |
| Results vary with screen brightness and foreground apps. | Print a note in docs/help; repeatability improves when user controls conditions. |

## MVP Done Definition

The MVP is done when:

- `battlens test --profile office --duration 2m --allow-plugged-in` completes.
- `battlens test --profile developer --duration 2m --allow-plugged-in` completes.
- Ctrl-C produces an interrupted run record.
- `battlens report --tests` shows completed test summaries.
- `swift test` passes.
- README documents the new command, profiles, and safety behavior.
