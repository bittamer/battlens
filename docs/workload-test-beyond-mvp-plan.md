# BattLens Workload Test Beyond-MVP Implementation Plan

## Goal

Evolve the MVP workload test into a full battery benchmarking and real-world simulation suite. The expanded feature should let a user compare battery life across realistic usage modes, OS/app changes, hardware aging, and personal workflows.

The larger version should answer broader questions:

- How long does this Mac last under office, developer, browser/media, video-call, and heavy mixed use?
- How consistent are results across repeated runs?
- Did battery runtime change after an OS update or configuration change?
- Which workload profile drains the battery fastest?
- Are thermal pressure, power source changes, or user interruptions affecting the result?

## Product Shape

### Command Family

```bash
battlens test --profile office --duration 2h --stop-at 20
battlens test --profile browser-media --duration 2h --network on
battlens test --profile video-call --duration 1h --camera off --microphone off
battlens test --profile heavy-mixed --duration 45m --confirm-heavy
battlens test --suite daily-realworld --stop-at 20
battlens tests list
battlens tests show <run-id>
battlens tests compare --profile developer --last 5
battlens tests export --output battlens-tests.csv
battlens report --tests --profile developer --days 30
```

### Profile Catalog

| Profile | Purpose | Intrusiveness |
| --- | --- | --- |
| `office` | Documents, messaging-style pauses, light file work. | Low |
| `developer` | Build-like CPU, file scans, JSON parsing, memory touch. | Medium |
| `browser-media` | Web browsing, image decode, media-like playback simulation. | Medium |
| `video-call` | Sustained encode/decode-like CPU, network cadence, display-on assumptions. | Medium to high |
| `heavy-mixed` | Worst-case-ish CPU, memory, disk, and optional network. | High |
| `custom` | User-authored phase sequence. | Depends on config |

## Guiding Principles

- Realistic enough to compare battery life, repeatable enough to trend over time.
- Safe by default, explicit for heavy or privacy-sensitive actions.
- Prefer public macOS APIs and local simulation before controlling external apps.
- Keep data portable: NDJSON plus CSV export.
- Make every result explainable: profile, phases, stop reason, battery range, duration, samples, warnings.

## Major Capability Areas

## 1. Richer Workload Profiles

### Browser And Media Profile

Intent: approximate browsing, reading, scrolling, image-heavy pages, and media consumption.

Implementation layers:

1. **Local simulation layer**
   - Generate HTML-like documents.
   - Parse strings and JSON.
   - Decode bundled or generated images through AppKit/CoreGraphics.
   - Simulate scrolling by repeatedly processing viewport slices.
   - Simulate media cadence with timed decode/transform loops.

2. **Optional network layer**
   - Fetch a small allowlisted set of URLs.
   - Cache responses in BattLens data directory.
   - Record network bytes and failures.
   - Allow `--network off`, `--network cached`, and `--network live`.

3. **Optional external browser layer**
   - Open a local test page in the user's browser.
   - Drive it through AppleScript or a future app/browser automation integration only when explicitly requested.
   - Keep it out of the default path because it is intrusive and less deterministic.

Recommended first beyond-MVP implementation: local simulation plus cached network mode.

### Video-Call Profile

Intent: approximate the battery impact of video meetings without secretly using camera or microphone.

MVP-plus implementation:

- CPU encode/decode-like loops.
- Image frame transform pipeline:
  - generate synthetic frames
  - scale/crop/color-convert
  - compress/decompress using public frameworks when available
- Regular network packet simulation using local buffers by default.
- Optional live network pings/fetches when enabled.
- Optional camera/microphone participation only as a clearly labeled future feature, requiring user confirmation and macOS permissions.

Safety stance:

- Default `--camera off`.
- Default `--microphone off`.
- If camera/microphone support is ever added, require an explicit option and a visible preflight warning.

### Heavy Mixed Profile

Intent: provide a high-load comparison point without pretending it is normal use.

Components:

- CPU across most cores.
- Bounded memory pressure.
- Larger file I/O.
- Optional network activity.
- Optional GPU-ish graphics workload.

Required guardrails:

- Require `--confirm-heavy`.
- Default shorter duration, for example `30m`.
- Higher default battery floor, for example `--stop-at 30`.
- Print an up-front warning about heat, fans, and reduced interactivity.

## 2. Custom Profiles

Allow users to define their own profiles in a config file:

```text
~/Library/Application Support/battlens/profiles/
```

Example:

```json
{
  "name": "writing-and-builds",
  "description": "Personal morning workflow",
  "loop": true,
  "phases": [
    { "kind": "idle", "duration": "2m" },
    { "kind": "text-processing", "duration": "30s", "intensity": 0.3 },
    { "kind": "cpu", "duration": "45s", "intensity": 0.6 },
    { "kind": "file-io", "duration": "20s", "megabytes": 128 }
  ]
}
```

Commands:

```bash
battlens profiles list
battlens profiles validate ~/profile.json
battlens test --profile ./profile.json --duration 2h
```

Validation rules:

- reject unknown phase kinds
- reject negative or zero durations
- enforce max phase duration
- enforce max memory and file I/O sizes unless `--allow-large-workload` is used
- show the expanded phase plan before running with `--dry-run`

## 3. Test Suites

Add named suites that run several profiles in sequence or over multiple days.

Example:

```bash
battlens test --suite daily-realworld --stop-at 20
```

Suite examples:

| Suite | Sequence |
| --- | --- |
| `daily-realworld` | office -> browser-media -> developer |
| `dev-comparison` | developer repeated 3 times with cooldown gaps |
| `baseline` | office only, fixed duration, low intensity |

Suite records should link individual `WorkloadRun` records under a `WorkloadSuiteRun`.

New models:

```swift
struct WorkloadSuiteRun: Codable, Identifiable {
    let id: UUID
    let suiteName: String
    let startedAt: Date
    let endedAt: Date?
    let runIDs: [UUID]
    let status: WorkloadRunStatus
    let summary: WorkloadSuiteSummary?
}
```

## 4. Advanced Metrics

### Battery Metrics

Add richer per-run metrics:

- percent consumed
- mAh consumed if reliable from IOKit fields
- average drain percent/hour
- median drain percent/hour across intervals
- min/max drain interval
- estimated full-battery runtime
- confidence/variance across repeated runs
- time spent on battery vs AC
- time spent charging if a run is accidentally plugged in

### System Context Metrics

Use public APIs where possible:

- `ProcessInfo.processInfo.thermalState`
- `ProcessInfo.processInfo.isLowPowerModeEnabled` if available
- processor count
- OS version
- model identifier if available through `sysctl`
- screen brightness only if available through safe public means or documented command fallback
- active power source

Store a context snapshot at run start and end:

```swift
struct WorkloadSystemContext: Codable {
    let osVersion: String
    let modelIdentifier: String?
    let processorCount: Int
    let activeProcessorCount: Int
    let thermalState: String
    let lowPowerModeEnabled: Bool?
}
```

### Workload Metrics

Track the amount of work performed:

- CPU iterations or checksum units
- bytes read and written
- bytes allocated/touched
- JSON records parsed
- network bytes transferred
- image frames decoded/transformed
- phase duration accuracy

This makes runs easier to compare. A result should not only say "battery dropped by 20%" but also "this amount of work was completed."

## 5. Reporting And Analysis

### Expanded Terminal Reports

Add commands:

```bash
battlens tests list
battlens tests show <run-id>
battlens tests compare --profile office --last 10
battlens report --tests --days 30
```

Report views:

- recent runs table
- per-profile averages
- repeated-run variance
- best/worst runtime by profile
- trend over time
- run detail with phase breakdown
- warnings and interruptions

Example compare output:

```text
Developer profile, last 5 completed runs

Average runtime estimate: 4h 18m
Best: 4h 34m on 2026-05-20
Worst: 3h 58m on 2026-05-28
Variance: moderate

Date          Duration   Battery        Drain/hr   Thermal   Stop
2026-05-28    1h 30m     88.0 -> 50.1   25.3%      serious   duration
2026-05-25    1h 30m     91.2 -> 56.0   23.5%      nominal   duration
```

### CSV Export

Extend export:

```bash
battlens tests export --output battlens-workload-runs.csv
battlens export --include-tests --output battlens-raw.csv
```

CSV files:

- run summaries
- phase events
- battery samples during runs
- system context snapshots

### Optional HTML Report

Later, add:

```bash
battlens tests html --output battlens-tests.html
```

Keep this as optional because the current app is terminal-first.

## 6. Data Model Expansion

### New Files

```text
workload-runs.ndjson
workload-events.ndjson
workload-suite-runs.ndjson
workload-context.ndjson
workload-phase-metrics.ndjson
custom-profiles/*.json
workload-cache/
workload-temp/
```

### WorkloadPhaseMetric

```swift
struct WorkloadPhaseMetric: Codable, Identifiable {
    let id: UUID
    let runID: UUID
    let phaseID: UUID
    let profileName: String
    let phaseKind: String
    let startedAt: Date
    let endedAt: Date
    let requestedDuration: TimeInterval
    let actualDuration: TimeInterval
    let cpuUnits: UInt64?
    let bytesRead: UInt64?
    let bytesWritten: UInt64?
    let bytesAllocated: UInt64?
    let networkBytesReceived: UInt64?
    let framesProcessed: UInt64?
    let warnings: [String]
}
```

### Run Loader Behavior

As data grows, add loader helpers:

- load by date range
- load by profile
- load most recent N runs
- load events for run ID
- load samples between run start/end

Avoid loading every historical record for common report commands once files become large.

## 7. Optional Network Workloads

Network workloads should be explicit and controllable.

Modes:

| Mode | Behavior |
| --- | --- |
| `off` | No live network. Default for deterministic local tests. |
| `cached` | Use cached responses, fetch only if cache is missing and user permits. |
| `live` | Perform live requests to configured URLs. |

CLI:

```bash
battlens test --profile browser-media --network cached
battlens test --profile browser-media --network live --network-url https://example.com
```

Rules:

- Use a small default allowlist.
- Set timeouts.
- Record bytes and failures.
- Never upload local data.
- Avoid login-required or personalized websites.
- Make live network runs less comparable unless the same cache/URLs are used.

## 8. Optional Browser Automation

Browser automation can make tests feel more realistic, but it is less stable and more intrusive.

Possible approaches:

1. Generate a local HTML workload page and ask the user to open it.
2. Open the local page automatically with the default browser.
3. Drive scrolling and interaction through AppleScript where available.
4. Integrate a browser automation plugin/tool in development workflows, but keep the shipped CLI independent.

Recommended sequence:

- First ship local simulation.
- Then ship local HTML page generation.
- Only then consider browser control.

CLI:

```bash
battlens test --profile browser-media --browser-page
battlens test --profile browser-media --browser-control --confirm-external-apps
```

Guardrails:

- clear prompt before opening or controlling apps
- stop control on Ctrl-C
- do not inspect personal browser contents
- prefer a local test page over real websites

## 9. Optional Graphics Or GPU-Like Workloads

True GPU benchmarking is outside the current CLI's simple Foundation/IOKit shape, but a useful graphics workload can be added.

Options:

- CoreGraphics image transforms.
- CoreImage filters if linking the framework is acceptable.
- Metal compute/render workload as a future advanced path.

Recommended path:

1. Add CoreGraphics/CoreImage image processing to `browser-media` and `video-call`.
2. Add an explicit `graphics` phase kind.
3. Consider Metal only after the rest of the workload framework is stable.

Guardrails:

- require explicit profile or phase
- record framework used
- keep fallback path for systems where graphics workload cannot run

## 10. Thermal And Power Context

Add public thermal context first:

```swift
ProcessInfo.processInfo.thermalState
```

Record:

- at run start
- after each phase
- at run end
- whenever thermal state changes between samples

Report:

- nominal/fair/serious/critical state counts
- whether serious/critical occurred
- note that thermal pressure can reduce repeatability

Avoid private fan speed or temperature APIs unless the project explicitly decides to support privileged/unsupported integrations.

## 11. Documentation

Update `README.md` with:

- what workload tests do
- how to run a short test
- how to run a meaningful unplugged test
- profile descriptions
- safety behavior
- result interpretation
- repeatability tips

Add a dedicated guide:

```text
docs/workload-tests.md
```

Suggested sections:

- Choosing a profile
- Preparing for a repeatable test
- Understanding drain rate
- Comparing runs
- Network/browser caveats
- Heavy profile warnings
- Privacy notes

## 12. Testing Strategy

### Unit Tests

- duration parsing
- profile validation
- custom profile decoding
- summary calculations
- suite aggregation
- context capture serialization
- CSV export formatting
- report formatting

### Integration Tests

Use short synthetic runs with `--allow-plugged-in` and tiny durations:

```bash
.build/debug/battlens test --profile office --duration 10s --interval 5 --allow-plugged-in
.build/debug/battlens test --profile developer --duration 10s --interval 5 --allow-plugged-in
.build/debug/battlens tests list
.build/debug/battlens tests compare --profile office --last 2
```

### Manual Real-World Tests

For each release:

- one 30-minute office run
- one 30-minute developer run
- one interruption test with Ctrl-C
- one AC-plug stop test
- one threshold stop test, using a high threshold during development

## 13. Phased Roadmap

### Phase A: Harden MVP

- Improve report tables.
- Add `tests list` and `tests show`.
- Add CSV export for workload runs.
- Add public thermal state recording.
- Add system context snapshot.

Exit criteria:

- Users can browse and export workload history without reading raw files.

### Phase B: Browser-Media Local Simulation

- Add image decode/transform primitive.
- Add generated local HTML/data workload.
- Add cached network mode.
- Add `browser-media` profile.

Exit criteria:

- `battlens test --profile browser-media --network off` runs with no external dependencies.
- Cached mode works and records bytes/failures.

### Phase C: Custom Profiles

- Add JSON custom profile schema.
- Add validation command.
- Add `--dry-run`.
- Add profile directory lookup.

Exit criteria:

- A user can author a safe custom profile and run it.

### Phase D: Test Suites And Comparison

- Add suite records.
- Add built-in suites.
- Add compare command.
- Add trend summaries.

Exit criteria:

- Users can compare repeated runs and profile averages.

### Phase E: Video-Call And Heavy Mixed

- Add video-call simulation without camera/microphone.
- Add heavy mixed profile with confirmation.
- Add graphics/image pipeline primitives.

Exit criteria:

- The app supports realistic medium/high workload classes with clear safety warnings.

### Phase F: Optional External App Integration

- Add local browser page generation.
- Add optional browser opening.
- Consider controlled scrolling only behind explicit confirmation.

Exit criteria:

- External app usage is opt-in, transparent, and does not inspect user browsing data.

## 14. Safety, Privacy, And Trust

Expanded features need stronger trust boundaries:

- Do not use camera or microphone by default.
- Do not open or control external apps by default.
- Do not use live network by default.
- Do not upload local data.
- Do not run heavy profiles without explicit confirmation.
- Keep all generated temp/cache data under BattLens data directory.
- Print clear stop reasons and warnings.
- Make every profile inspectable with `--dry-run`.

## 15. Beyond-MVP Done Definition

The larger feature set is complete when:

- Built-in profiles include `office`, `developer`, `browser-media`, `video-call`, and `heavy-mixed`.
- Workload runs have durable run, event, phase metric, and context records.
- Users can list, inspect, compare, and export test runs.
- Custom JSON profiles are supported with validation and dry-run preview.
- Network behavior supports `off`, `cached`, and `live` modes.
- Heavy profiles require explicit confirmation.
- Browser/external app behavior, if added, is opt-in and privacy-preserving.
- Reports can show per-profile trends and repeated-run variance.
- Documentation explains how to run meaningful, repeatable battery tests.
