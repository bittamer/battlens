# BattLens Linux amd64 port implementation plan

Status: implemented on 2026-12-03. The body below is the plan as written before the work. [Implementation notes](#implementation-notes) lists where the code differs and what is still unverified.

## Goal

Make `battlens` build and run on Linux x86_64 from the same Swift package that builds the macOS binary. Every command should work on Linux: `snapshot`, `track`, `report`, `export`, `tui`, `test`, `tests`, `install-agent`, and `uninstall-agent`.

The port is done when a laptop running a systemd-based distro can run the tracker as a user service for a week, and the report shows sane unplugged sessions, charging sessions, and awake time. The reference machine is the Dell XPS 15 9520 running Omarchy.

## Short version

About 5,000 of the 5,561 source lines are already portable. They need import cleanup and nothing else. The macOS-only code sits in six places, and each has a direct Linux counterpart.

| macOS today | Linux replacement |
| --- | --- |
| `IOKit.ps` battery read | Parse `/sys/class/power_supply/*/uevent` |
| `IORegisterForSystemPower` sleep and wake | logind `PrepareForSleep` over sd-bus, backed by a suspend-clock check |
| `IOPSNotificationCreateRunLoopSource` | Kernel uevents on a netlink socket |
| launchd agent plist and `launchctl` | systemd user unit and `systemctl --user` |
| CoreGraphics and ImageIO image phase | Pure Swift pixel work |
| `sysctl`, `thermalState`, low power mode | DMI, `/etc/os-release`, thermal zones, platform profile |

The data files do not change shape. A data directory copied from the Mac renders the same report on Linux.

## Where the code stands today

Line counts come from `wc -l Sources/*.swift`.

| File | Lines | Status on Linux |
| --- | --- | --- |
| `DurationParser.swift` | 35 | Compiles as is |
| `ReportData.swift` | 154 | Compiles as is |
| `RawDataCSVExporter.swift` | 127 | Compiles as is |
| `WorkloadProfiles.swift` | 181 | Compiles as is |
| `WorkloadReportRenderer.swift` | 190 | Compiles as is |
| `WorkloadTestsCSVExporter.swift` | 176 | Compiles as is |
| `WorkloadTestDetailRenderer.swift` | 78 | Compiles, prints a hard-coded "macOS" |
| `ProcessSupport.swift` | 13 | Imports `Darwin` only |
| `Storage.swift` | 328 | `import Darwin`, Application Support path |
| `ReportRenderer.swift` | 691 | `import Darwin`, `ioctl` request type, macOS wording |
| `TerminalDashboard.swift` | 971 | `import Darwin`, `Darwin.read`, `Darwin.write`, `ioctl`, agent calls |
| `main.swift` | 376 | `import Darwin`, `stderr` and `stdout` globals, help text |
| `WorkloadRunner.swift` | 468 | `import Darwin`, "Unplug the Mac" message |
| `Models.swift` | 228 | `import IOKit.ps` for two string constants |
| `WorkloadModels.swift` | 231 | `sysctlbyname`, `thermalState`, `isLowPowerModeEnabled` |
| `WorkloadPrimitives.swift` | 745 | About 80 lines of CoreGraphics, ImageIO, UniformTypeIdentifiers |
| `BatteryReader.swift` | 142 | All IOKit. Needs a Linux implementation |
| `Tracker.swift` | 352 | Two IOKit observer classes of 130 lines. `TrackerService` is portable apart from one `CFRunLoopStop` call |
| `LaunchAgent.swift` | 75 | All launchd. Needs a Linux implementation |

The tests use Swift Testing, which ships with the Linux toolchain. One test file, `CalculationLogicTests.swift`, imports `IOKit.ps` for a single test of `BatteryReader.sample(from:)`.

## Decisions

These are the choices the rest of the plan assumes. The five at the end of this section are yours to overrule before work starts.

### Stay in Swift, one package for both platforms

A rewrite in Rust or Go would throw away 5,000 working lines and nearly 2,000 lines of tests, then leave two codebases to keep in step. Swift on Linux has Foundation, Dispatch, and Swift Testing, which covers everything the portable code uses.

The cost is the toolchain. Swift has no package in the Arch repos, so setup takes a few extra steps. Phase 0 covers that.

### Same type names, one implementation file per platform

Call sites already use `BatteryReader.readSnapshot(now:)`, `SystemPowerObserver`, `PowerSourceObserver`, and `LaunchAgentManager`. Keep those names and give each a macOS file and a Linux file, each wrapped in `#if os(macOS)` or `#if os(Linux)`. The compiler then checks that both platforms offer what the call sites use. No protocols are needed, and `TrackerService` barely changes.

SwiftPM compiles every file in a target on every platform, so the whole-file `#if` guard is required. A subdirectory alone does not exclude anything.

Parsers and formatters that touch no system API stay unguarded so their tests run on both platforms. That covers the sysfs parser, the unit file renderer, the suspend-clock arithmetic, and the uevent parser. You can then work on Linux logic from the Mac and the reverse.

### Read the battery from sysfs

`/sys/class/power_supply` needs no daemon, no library, and no privileges. UPower reads the same files and adds smoothing, but it would add a D-Bus dependency for a number BattLens already estimates itself from sessions.

### Detect sleep two ways

logind's `PrepareForSleep` signal is exact and lets the tracker record a sample before the machine sleeps. It misses suspends that bypass logind, such as `rtcwake` or a direct write to `/sys/power/state`.

The kernel keeps two clocks that differ only by time spent suspended. `CLOCK_MONOTONIC` stops during suspend and `CLOCK_BOOTTIME` keeps counting. Their difference grows by exactly the length of each suspend. Checking that difference on a timer catches every suspend, including s2idle and hibernate, with no dependency at all.

Use both. logind gives precise edges when it is there. The clock check catches whatever logind missed and carries the whole job on a system without logind.

### Watch power-source changes with kernel uevents

The kernel sends a `change` uevent for the `power_supply` subsystem when the charger connects or the battery status flips. Any process can listen on a `NETLINK_KOBJECT_UEVENT` socket. This is the mechanism udev is built on. It needs no library.

### Run in the background as a systemd user service

A unit in `~/.config/systemd/user/` is the Linux equivalent of a per-user launchd agent. It needs no root. journald replaces the two log files the plist points at.

### Link libsystemd, and nothing else

sd-bus is part of `libsystemd.so.0`, which every systemd distro has loaded already. Its non-variadic functions can be called from Swift directly through a module map, so no C source file is needed. The headers are already on the reference machine at `/usr/include/systemd/sd-bus.h`.

The price is that the binary only starts on systems with libsystemd. Supported targets are therefore glibc distros with systemd. Alpine, Void, and Artix are out of scope for now. See the open questions for a fully static variant.

### Decisions to confirm

1. Move sources to the standard SwiftPM layout, `Sources/battlens/`. The system library target needs its own directory, and it cannot sit inside the executable target's path. Recommended. The alternative keeps `path: "Sources"` and puts the module map in a directory outside `Sources/`.
2. Store the battery level with fractions on Linux, for example 94.77 where the kernel's own `capacity` file says 95. Recommended, because session estimates need at least a 1 percent drop and fractions make short sessions measurable sooner.
3. Keep the commands named `install-agent` and `uninstall-agent` on Linux. Recommended, so scripts and muscle memory work on both systems. The help text says what they do per platform.
4. Put data in `$XDG_DATA_HOME/battlens`, which defaults to `~/.local/share/battlens`. Recommended. `BATTLENS_DATA_DIR` still overrides it.
5. Keep CoreGraphics for the image phase on macOS and use new pure Swift code on Linux only. Recommended, so existing macOS test runs stay comparable with future ones.

## Non-goals

- Windows, the BSDs, and non-systemd Linux.
- A GUI or tray applet.
- Comparing workload test results between macOS and Linux. Drain rates are only comparable on the same machine and OS.
- Root-level features such as RAPL energy counters or system-sleep hooks.
- aarch64 Linux. Nothing in the plan is x86-specific except one thermal zone name, so it should work, but nobody will test it.

## Target platform and toolchain

| Item | Requirement |
| --- | --- |
| Architecture | x86_64, triple `x86_64-unknown-linux-gnu` |
| C library | glibc |
| Init | systemd with logind, user manager running |
| Swift | 6.1 or newer. The manifest stays at tools version 6.1 |
| Build packages | pkg-config and the libsystemd headers |
| Runtime libraries | `libsystemd.so.0`, glibc |

Header packages by distro: `systemd-libs` on Arch, `libsystemd-dev` on Debian and Ubuntu, `systemd-devel` on Fedora.

## Package layout after the port

```text
Package.swift
Sources/
  battlens/
    main.swift                      existing files, moved
    Models.swift
    Storage.swift
    ...
    Platform/
      Console.swift                 stderr writer
      PlatformInfo.swift            wording and data directory per OS
      PortableImageWorkload.swift   pure Swift image phase
      macOS/
        BatteryReader+macOS.swift
        PowerObservers+macOS.swift
        BackgroundAgent+macOS.swift
        SystemContext+macOS.swift
        ImageWorkload+macOS.swift
      Linux/
        PowerSupplySysfs.swift      pure parser, unguarded
        BatteryReader+Linux.swift
        SuspendClock.swift          arithmetic unguarded, clock reads guarded
        UeventMonitor.swift
        LogindSleepMonitor.swift
        PowerObservers+Linux.swift
        SystemdUserUnit.swift       pure renderer, unguarded
        BackgroundAgent+Linux.swift
        SystemContext+Linux.swift
  CBattLensLinux/
    module.modulemap
    shim.h
Tests/
  battlensTests/
```

Target manifest:

```swift
// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "battlens",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "battlens", targets: ["battlens"])],
    targets: [
        .systemLibrary(
            name: "CBattLensLinux",
            pkgConfig: "libsystemd",
            providers: [.apt(["libsystemd-dev"]), .yum(["systemd-devel"])]
        ),
        .executableTarget(
            name: "battlens",
            dependencies: [
                .target(name: "CBattLensLinux", condition: .when(platforms: [.linux]))
            ]
        ),
        .testTarget(name: "battlensTests", dependencies: ["battlens"]),
    ]
)
```

The `platforms` line only sets a minimum version for Apple systems. It does not stop a Linux build.

`Sources/CBattLensLinux/module.modulemap`:

```text
module CBattLensLinux [system] {
    header "shim.h"
    link "systemd"
    export *
}
```

`shim.h` includes `<systemd/sd-bus.h>`. Add `<sys/timerfd.h>` and `<linux/netlink.h>` there too if the compiler reports that Foundation's glibc module does not expose them.

Check on the Mac that `swift build` stays free of pkg-config warnings after this change. If SwiftPM complains about `libsystemd` there, drop the `pkgConfig:` argument. The module map's `link` line is enough on Linux because the headers and library are in default search paths.

## Phase 0: toolchain and baseline

Nothing in this phase changes behaviour.

### Install Swift on Omarchy

Swift.org publishes no Arch build. There are three workable routes.

1. `swiftly-bin` from the AUR. swiftly is Swift.org's own toolchain manager. The AUR package adds the compatibility pieces an Arch system lacks, such as `libncurses.so.6`. After installing it, `swiftly install latest` downloads a toolchain into your home directory and `swiftly use` selects it. This gives you `swift`, `sourcekit-lsp` for your editor, and easy version switching. Recommended for daily work.
2. The official Docker image. `docker run --rm -v "$PWD":/src -w /src swift:6.1-jammy swift build` builds inside Ubuntu 22.04 with nothing installed on the host. The image needs `apt-get install -y libsystemd-dev pkg-config` first, so a three-line Dockerfile is worth keeping in the repo. Recommended for release binaries, because a binary linked against Ubuntu 22.04's glibc 2.35 also runs on newer distros. A binary built on Arch against glibc 2.44 will refuse to start on anything older.
3. mise. `mise ls-remote swift` lists versions up to 6.4.3 on the reference machine. Whether mise picks a working tarball on Arch is untested.

To undo route 1, run `swiftly uninstall` for each toolchain, remove the AUR package, and delete `~/.local/share/swiftly`.

### Record the starting point

Run `swift build` on Linux before changing anything and save the error output. It is the checklist for phase 1. The first error will be `no such module 'Darwin'` or `'IOKit'`.

### Move to the standard layout

In one commit with no content changes, run `git mv` to move every file from `Sources/` into `Sources/battlens/`, then remove both `path:` arguments from `Package.swift`. Git follows renames, so `git log --follow` and `git blame` keep working. Verify on the Mac with `swift build && swift test`.

### Done when

- `swift --version` works on the Linux machine.
- The Mac build and tests still pass after the move.

## Phase 1: make the portable code compile on Linux

At the end of this phase the Linux binary reads no battery, but it compiles, and `report`, `export`, `tests list`, and `tui` work against a data directory copied from the Mac.

### 1.1 Remove `import Darwin`

Foundation re-exports the C library on both platforms, so every file that imports Foundation can drop its `import Darwin` line. That covers `Storage`, `ReportRenderer`, `TerminalDashboard`, `WorkloadRunner`, `WorkloadModels`, `WorkloadPrimitives`, `main`, and `Tracker`. `ProcessSupport.swift` imports only `Darwin`, so change it to `import Foundation`.

Two calls are qualified with the module name. `Darwin.read` at `TerminalDashboard.swift:811` and `Darwin.write` at `TerminalDashboard.swift:952` become plain `read` and `write`. Neither enclosing type has a member with those names, so the unqualified call resolves to the C function.

If the compiler cannot find a C symbol in some file after this, add a conditional import there: `#if canImport(Glibc)`, `import Glibc`, `#endif`.

### 1.2 Stop using the `stderr` and `stdout` globals

On Linux, glibc exposes `stderr` to Swift as a mutable global variable. In Swift 6 language mode the compiler rejects any reference to it with "reference to var 'stderr' is not concurrency-safe". This is a known open issue, swiftlang/swift #75601, and it does not happen on macOS.

There are six `fputs(..., stderr)` calls, one in `main.swift` and five in `Tracker.swift`. `printHelp(to:)` also takes an `UnsafeMutablePointer<FILE>` that defaults to `stdout`, and the error path passes it `stderr`.

Add a small helper and use it everywhere:

```swift
enum Console {
    static func error(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }
}
```

Change `printHelp` to take a `FileHandle`.

### 1.3 Fix the `ioctl` request type

`ioctl(STDOUT_FILENO, TIOCGWINSZ, &windowSize)` appears at `ReportRenderer.swift:386` and `TerminalDashboard.swift:844`. On glibc the request parameter is `UInt` and `TIOCGWINSZ` imports as a signed integer, so the call needs `UInt(TIOCGWINSZ)`. That form compiles on macOS too.

Both sites duplicate the same logic. Fold them into the existing `TerminalSize.current()` and make it internal so `ReportRenderer` can call it.

### 1.4 Replace the IOKit string constants

`Models.swift` imports `IOKit.ps` only to read `kIOPSACPowerValue` and `kIOPSBatteryPowerValue`. Their values are the strings `"AC Power"` and `"Battery Power"`. Define them once:

```swift
enum PowerSourceName {
    static let ac = "AC Power"
    static let battery = "Battery Power"
    static let offline = "Off Line"
}
```

The Linux reader emits the same strings, so `powerSourceState`, the session analyzer, the CSV export, and the 60 test fixtures that say `"Battery Power"` or `"AC Power"` keep working unchanged.

### 1.5 Resolve the data directory per platform

`BattLensStore.defaultRootURL()` asks `FileManager` for the Application Support directory. On Linux, follow the XDG Base Directory spec explicitly:

1. `BATTLENS_DATA_DIR` if set.
2. `$XDG_DATA_HOME/battlens` if the variable holds an absolute path.
3. `~/.local/share/battlens`.

Put this in `PlatformInfo.swift` as a pure function that takes the environment dictionary and home directory as arguments, so a test can cover all three branches.

The store creates a `logs` directory on every start. Only the launchd plist uses it. Move that `createDirectory` call into the macOS agent installer.

### 1.6 Split out the platform files

Move code without changing it:

- `BatteryReader.swift` becomes `Platform/macOS/BatteryReader+macOS.swift`, wrapped in `#if os(macOS)`.
- `SystemPowerObserver` and `PowerSourceObserver` move from `Tracker.swift` to `Platform/macOS/PowerObservers+macOS.swift`.
- `LaunchAgent.swift` becomes `Platform/macOS/BackgroundAgent+macOS.swift`.
- `WorkloadSystemContext.capture`, `sysctlString`, and the `ThermalState` extension move to `Platform/macOS/SystemContext+macOS.swift`.
- `syntheticPNGData`, `transformedImage`, and the decode loop body move to `Platform/macOS/ImageWorkload+macOS.swift`.

Add Linux files with the same names and signatures whose bodies throw `BattLensError.message("Not implemented on Linux yet.")`. Later phases fill them in.

In `TrackerService.shutdown`, delete the `CFRunLoopStop(CFRunLoopGetMain())` line. The next statement is `exit(EXIT_SUCCESS)`, so the call does nothing useful, and on Linux it would need a CoreFoundation import.

### 1.7 Tests

`CalculationLogicTests.swift` imports `IOKit.ps` for one test that feeds a dictionary to `BatteryReader.sample(from:)`. Move that test to a new `BatteryReaderMacOSTests.swift` wrapped in `#if os(macOS)` and remove the import from the main file.

### Things that should work untouched, to verify by compiling

`flock`, `pread`, `fstat`, `open` with a mode, `termios`, `cfmakeraw`, `signal`, `kill`, `getpid`, `usleep`, `POSIXError`, `DispatchSource.makeSignalSource`, `Timer`, `RunLoop.current.run()`, `NSLock.withLock`, `String(format:)`, `DateFormatter`, `JSONEncoder`, `String.padding(toLength:withPad:startingAt:)`.

### Done when

- `swift build` succeeds on Linux and macOS.
- `swift test` passes on both. On Linux the image phase test in `WorkloadPrimitiveTests` fails until phase 6, so mark it `.disabled` on Linux with a note.
- Copy `~/Library/Application Support/battlens` from the Mac to the Linux machine, point `BATTLENS_DATA_DIR` at it, and compare `battlens report --plain --days 30` on both. The session tables should match. The "current sample" line will differ.

## Phase 2: battery reading from sysfs

### What the kernel exposes

Each power supply is a directory under `/sys/class/power_supply/`. Its `uevent` file lists every property as `KEY=value` lines in one read. This is the reference machine's battery:

```text
POWER_SUPPLY_NAME=BAT0
POWER_SUPPLY_TYPE=Battery
POWER_SUPPLY_STATUS=Discharging
POWER_SUPPLY_PRESENT=1
POWER_SUPPLY_VOLTAGE_MIN_DESIGN=11400000
POWER_SUPPLY_VOLTAGE_NOW=12177000
POWER_SUPPLY_CURRENT_NOW=643000
POWER_SUPPLY_CHARGE_FULL_DESIGN=7393000
POWER_SUPPLY_CHARGE_FULL=5603000
POWER_SUPPLY_CHARGE_NOW=5310000
POWER_SUPPLY_CAPACITY=95
```

Firmware reports capacity in one of two unit families, never both. The XPS uses charge, in µAh, with `CHARGE_*` and `CURRENT_NOW`. ThinkPads and many others use energy, in µWh, with `ENERGY_*` and `POWER_NOW`. The reader must handle both.

Other entries in that directory on the same machine are `AC` with `TYPE=Mains` and three `ucsi-source-psy-*` entries with `TYPE=USB`, one per USB-C port. Wireless mice and keyboards also show up as `TYPE=Battery`, marked `POWER_SUPPLY_SCOPE=Device`.

### `PowerSupplySysfs.swift`, unguarded

A pure layer with no Linux-only API:

```swift
struct PowerSupply {
    let name: String
    let properties: [String: String]   // keys without the POWER_SUPPLY_ prefix
}

enum PowerSupplySysfs {
    static func parseUevent(_ text: String) -> [String: String]
    static func loadAll(root: URL) throws -> [PowerSupply]
    static func sample(from supplies: [PowerSupply], now: Date) throws -> BatterySample
}
```

`root` defaults to `/sys/class/power_supply`. The environment variable `BATTLENS_POWER_SUPPLY_DIR` overrides it. With that override you can run the whole CLI against a fake battery in a temp directory, in a container, or on CI, where there is no real one.

### Rules for building a sample

Selecting batteries:

- Keep supplies where `TYPE` is `Battery`, `SCOPE` is absent or `System`, and `PRESENT` is absent or `1`.
- If none remain, throw `"No system battery was found under /sys/class/power_supply."`.
- With several batteries in the same unit family, sum their `NOW` and `FULL` values. With mixed families, use the first battery by name and ignore the rest.

Level:

- `level = NOW / FULL * 100`, clamped to 0 through 100 and rounded to two decimals. Some firmware reports `CHARGE_NOW` slightly above `CHARGE_FULL`, so the clamp matters.
- If `NOW` or `FULL` is missing or `FULL` is zero, fall back to `CAPACITY`.
- If that is missing too, throw the same style of validation error the macOS reader throws.

`currentCapacity` and `maxCapacity`:

- Store `NOW / 1000` and `FULL / 1000`, giving mAh or mWh, with `currentCapacity` clamped to `maxCapacity`. In the `CAPACITY` fallback store the percentage and 100, as macOS does.
- Add one optional field to `BatterySample`, `capacityUnit: String?`, holding `"mAh"`, `"mWh"`, or `"percent"`. It is nil in records written on macOS and in all existing data.

Charging and power source:

| Battery `STATUS` | `isCharging` | `powerSource` |
| --- | --- | --- |
| `Charging` | true | `AC Power` |
| `Discharging` | false | `Battery Power` |
| `Full`, `Not charging`, `Unknown` | false | `AC Power` if any `Mains` or `USB` supply with system scope has `ONLINE=1`. Otherwise `AC Power` for `Full` and `Not charging`, and `Battery Power` for `Unknown` |

Battery status comes first because it is the most reliable signal across machines. USB-C laptops often have no `Mains` entry at all, and UCSI `ONLINE` values lag on some firmware.

With several batteries, the pack is charging if any battery is charging, and discharging if any is discharging and none is charging.

Time remaining:

- Take the rate from `POWER_NOW` in the energy family or `CURRENT_NOW` in the charge family. Use the absolute value, because some drivers report a negative current while discharging.
- Discharging: `NOW / rate` hours. Charging: `(FULL - NOW) / rate` hours. Convert to whole minutes.
- Return nil when the rate is zero, which is normal for a second or two after plugging in, or when the result is over 48 hours.

On the sample above this gives 5310000 / 643000 = 8.26 hours. The number is instantaneous and jumps around more than the macOS figure, which the OS smooths. The report's own session-based estimates do not use it.

### `BatteryReader+Linux.swift`

Three lines: resolve the root, call `loadAll`, call `sample`. The existing call sites do not change.

### Charge limits

The XPS has `charge_control_end_threshold`, and many laptops have something similar. With a limit of 80 percent, the battery sits at 80 on AC and reports `Not charging`. The table above maps that to plugged in and idle, which is correct. The charging session's "time to full" still extrapolates to 100. Leave that alone in this phase and note it in the README.

### Tests

All run on both platforms because the parser is unguarded. Build fixture directories in a temp location from inline strings.

- The XPS fixture above gives level 94.77, not charging, `Battery Power`, 5310 of 5603 mAh, 495 minutes remaining.
- Energy-family fixture from a ThinkPad.
- Two batteries, summed.
- `Full` with `AC` online, and `Not charging` with only a UCSI port online.
- A mouse battery with `SCOPE=Device` is ignored.
- No battery throws.
- `CHARGE_NOW` above `CHARGE_FULL` clamps to 100.
- Only `CAPACITY` present.
- Zero `CURRENT_NOW` gives nil time remaining.

### Done when

- `battlens snapshot` prints a level within 1 point of `cat /sys/class/power_supply/BAT0/capacity`.
- `battlens report` and `battlens tui` show a live sample.
- Plugging and unplugging the charger and running `snapshot` each time records the right power source.

## Phase 3: tracking, with power events and suspend-clock sleep detection

After this phase `battlens track` records correct data on Linux with no D-Bus involved.

### Event loop

`TrackerService.run()` ends in `RunLoop.current.run()` and schedules `Timer` objects and Dispatch signal sources on the main queue. Foundation on Linux supports this arrangement. The Linux observers below attach `DispatchSource` read sources to `DispatchQueue.main`, so they fire on the same thread as the timers and need no locking.

First check on Linux: start `battlens track --verbose`, press Ctrl-C, and confirm the tracker logs "stopping (signal)". That proves main-queue Dispatch sources fire under `RunLoop.current.run()`.

### `UeventMonitor`: power-source changes

```swift
let fd = socket(AF_NETLINK,
                Int32(SOCK_DGRAM.rawValue) | SOCK_CLOEXEC | SOCK_NONBLOCK,
                NETLINK_KOBJECT_UEVENT)
var address = sockaddr_nl()
address.nl_family = sa_family_t(AF_NETLINK)
address.nl_groups = 1          // group 1 carries raw kernel uevents
// bind(fd, &address, ...) then wrap fd in DispatchSource.makeReadSource
```

Each datagram is a header line followed by NUL-separated `KEY=value` pairs:

```text
change@/devices/.../power_supply/BAT0\0ACTION=change\0SUBSYSTEM=power_supply\0...
```

Handling:

- Read with `recvmsg` so the sender address is available. Drop any message whose `nl_pid` is not 0. Only the kernel sends with pid 0.
- Drain the socket until `EAGAIN`, since events arrive in bursts of three or four when a USB-C charger connects.
- If any message in the burst has `SUBSYSTEM=power_supply`, call `onChange` once.

`TrackerService.handlePowerSourceChange` already reads a fresh sample and compares a `PowerStateSignature`, so duplicate events record nothing.

`PowerSourceObserver` on Linux wraps this monitor. If the socket or bind fails, which can happen in a restricted container, log one warning and carry on. The tick described next covers the gap.

To watch the same events by hand, run `udevadm monitor --kernel --subsystem-match=power_supply` and plug the charger in.

Keep the datagram parser as a pure, unguarded function that takes `Data` and returns the action and a dictionary, with a test fed a captured datagram.

### `SuspendClock`: sleep and wake without logind

```swift
// suspended = CLOCK_BOOTTIME - CLOCK_MONOTONIC, in seconds
static func suspendedSeconds() -> TimeInterval
```

The observer keeps `lastSuspended`. On each check it computes `delta = suspendedSeconds() - lastSuspended`. A delta of one second or more means the machine slept for `delta` seconds since the last check.

Drive the check from a `timerfd` created with `CLOCK_BOOTTIME`, repeating every 30 seconds, wrapped in a Dispatch read source. The clock choice matters. A boot-time timer whose deadline passed during suspend fires as soon as the kernel resumes, so the check runs at the moment of waking.

Working out the edges:

- Sleep longer than the time left on the timer, which is the usual case: `wokeAt = now` and `sleptAt = now - delta`. Both are accurate to well under a second.
- Sleep shorter than the time left on the timer: the check runs up to 30 seconds after waking. Use the same formulas. Both edges are late by at most one tick.
- Clamp `sleptAt` so it is never earlier than the last moment the tracker knows it was awake, which is the later of the last sample and the last tick.

Put the edge arithmetic in a pure function that takes the two clock readings, the previous readings, and the wall time. Test it with invented numbers on both platforms.

The same tick also calls `handlePowerSourceChange`. That is one battery read every 30 seconds, and it catches firmware that changes charging status without sending a uevent.

### Changes to `TrackerService`

Add one method for a suspend discovered after the fact:

```swift
private func handleMissedSuspend(sleptAt: Date, wokeAt: Date) {
    // close the open awake span at sleptAt
    // set awakeStartedAt = wokeAt
    // record a sample now and persist state
}
```

`SystemPowerObserver` gains a third callback, `onMissedSuspend: (Date, Date) -> Void`. The macOS implementation never calls it.

There is no pre-sleep sample on this path, so the last periodic sample stands in. With the default 300-second interval, a discharge session's end level can be up to five minutes stale at the moment of sleep. Phase 4 removes that gap.

### Done when

- `battlens track --interval 60 --verbose` logs periodic samples.
- Plugging the charger in logs "power source changed" within a second or two.
- `sudo rtcwake -m freeze -s 90` suspends for 90 seconds, bypassing logind. After waking, `awake-spans.ndjson` has a span that ends about 90 seconds before the next one starts, and the tracker logged a sample on wake.
- Ctrl-C closes the open span and removes `tracker-state.json`.

## Phase 4: logind sleep signals and the delay lock

This phase gives exact sleep edges and a battery sample taken just before sleep.

### How logind handles sleep

Before suspending, logind broadcasts `PrepareForSleep(true)` on the system bus. After resume it sends `PrepareForSleep(false)`. A process that holds a delay inhibitor lock gets time to finish work before the suspend proceeds. logind waits until every delay lock is released or until `InhibitDelayMaxSec` passes. The default is 5 seconds, and the reference machine is configured for 15.

Without the lock the signal still arrives, but the kernel may freeze the process before the handler finishes.

The interface, as `busctl introspect org.freedesktop.login1 /org/freedesktop/login1` shows it:

```text
.Inhibit           method   ssss   h
.PrepareForSleep   signal   b
```

`Inhibit` takes what, who, why, and mode, and returns a file descriptor. Closing the descriptor releases the lock.

### `LogindSleepMonitor`

sd-bus calls, all non-variadic, so Swift can call them directly:

| Step | Function |
| --- | --- |
| Connect to the system bus | `sd_bus_open_system` |
| Subscribe to the signal | `sd_bus_add_match` with a C callback and a context pointer |
| Read the boolean argument | `sd_bus_message_read_basic` with type `b` into an `Int32` |
| Build the `Inhibit` call | `sd_bus_message_new_method_call`, then four `sd_bus_message_append_basic` calls with type `s` |
| Send it and wait | `sd_bus_call` |
| Read the returned descriptor | `sd_bus_message_read_basic` with type `h` |
| Feed the event loop | `sd_bus_get_fd` wrapped in a Dispatch read source, calling `sd_bus_process` until it returns 0 |

The match rule:

```text
type='signal',sender='org.freedesktop.login1',path='/org/freedesktop/login1',interface='org.freedesktop.login1.Manager',member='PrepareForSleep'
```

The inhibit arguments are `"sleep"`, `"battlens"`, `"Record a battery sample before sleep"`, and `"delay"`.

The descriptor that `sd_bus_message_read_basic` hands back belongs to the reply message. Duplicate it with `fcntl(fd, F_DUPFD_CLOEXEC, 3)` before releasing the reply, and keep the duplicate.

The callback uses the same `Unmanaged.passUnretained(self).toOpaque()` pattern the macOS observers already use.

### Sequence

1. `start()` connects, subscribes, and takes the delay lock.
2. `PrepareForSleep(true)` arrives. Call `onSleep`, which samples the battery, closes the awake span, and saves state. Then close the lock descriptor. The suspend proceeds.
3. `PrepareForSleep(false)` arrives. Call `onWake`, then take a new lock.
4. `stop()` closes the lock and the bus.

### Combining with the suspend clock

Both mechanisms see the same suspend. To keep them from double-handling it, the logind wake handler sets `lastSuspended` to the current `suspendedSeconds()` reading. The next clock check then sees a delta of zero and does nothing. A suspend that logind never announced still shows a delta and takes the `onMissedSuspend` path.

`SystemPowerObserver` on Linux owns both the logind monitor and the suspend clock. If the bus connection or the subscription fails, it logs one line and runs on the clock alone. If only the `Inhibit` call fails, for example because a polkit rule denies it, it keeps the signal subscription and skips the lock.

### Done when

- `systemd-inhibit --list` shows a `battlens` row with `sleep` and `delay` while the tracker runs.
- After `systemctl suspend` and a wake, `battery-samples.ndjson` has a sample stamped within a second of the suspend, and `awake-spans.ndjson` has a span ending at that same time.
- Closing and opening the lid produces the same result.
- `sudo rtcwake -m freeze -s 90` still produces a correct span through the clock path, with no duplicate.
- Suspend is not noticeably slower. If it is, the lock is not being released.

To watch the signals yourself while testing, run `gdbus monitor --system --dest org.freedesktop.login1 --object-path /org/freedesktop/login1` in another terminal.

## Phase 5: systemd user service

### Unit file

Written to `${XDG_CONFIG_HOME:-~/.config}/systemd/user/battlens.service`:

```ini
[Unit]
Description=BattLens battery and awake-time tracker

[Service]
Type=simple
ExecStart="/home/hubbi/.local/bin/battlens" track --interval 300
Restart=always
RestartSec=10
RestartPreventExitStatus=3

[Install]
WantedBy=default.target
```

How this maps to the launchd plist:

| launchd key | systemd equivalent |
| --- | --- |
| `ProgramArguments` | `ExecStart=` |
| `RunAtLoad` | `WantedBy=default.target` plus `enable` |
| `KeepAlive` | `Restart=always` |
| `EnvironmentVariables` | `Environment=BATTLENS_DATA_DIR=...`, written only when the variable is set |
| `StandardOutPath`, `StandardErrorPath` | journald. Read with `journalctl --user -u battlens` |
| `WorkingDirectory` | Not needed |

`RestartPreventExitStatus=3` stops a restart loop. Today the "already tracking with PID" error exits with status 1, like every other error. Give that one case exit status 3 in `main.swift`, so systemd does not relaunch the service every 10 seconds while a foreground tracker is running.

### `SystemdUserUnit.swift`, unguarded

A pure function from executable path, interval, and optional data directory to the unit text. It must quote the executable path and double any `%` in it, because systemd expands `%` specifiers in `ExecStart`. Test paths with spaces and percent signs.

### `BackgroundAgent+Linux.swift`

Install:

1. Write the unit file atomically.
2. `systemctl --user daemon-reload`, which makes the manager reread unit files.
3. `systemctl --user enable battlens.service`, which creates the symlink that starts it at login.
4. `systemctl --user restart battlens.service`, which starts it now, or restarts it if an older version is running.

Uninstall:

1. `systemctl --user disable --now battlens.service`.
2. Delete the unit file.
3. `systemctl --user daemon-reload`.

Run each command through `Process` and include the exit status and stderr text in any error. If `systemctl --user` cannot reach a user manager, say so and print the unit file path so the user can finish by hand.

### Executable path

The default on macOS is `CommandLine.arguments[0]`, which can be relative. On Linux resolve `/proc/self/exe` with `FileManager.destinationOfSymbolicLink(atPath:)`, which always gives the absolute path of the running binary.

If that path contains `/.build/`, print a note that `swift package clean` will break the service, and suggest installing first:

```bash
install -Dm755 .build/release/battlens ~/.local/bin/battlens
```

`install -D` creates missing parent directories and `-m755` sets the mode in the same step.

### Lingering

A user service starts at login and stops at logout. With lingering enabled, the user manager starts at boot and the tracker runs before anyone logs in. Check with `loginctl show-user "$USER" -p Linger`. The reference machine already has `Linger=yes`. `install-agent` should print the current state and the command `loginctl enable-linger` but never change it.

### Rename

Rename `LaunchAgentManager` to `BackgroundAgent` on both platforms and add a `displayPath` so `main.swift` can print where the plist or unit went. The dashboard's `i` and `u` keys call the same type.

### Done when

- `battlens install-agent` followed by `systemctl --user status battlens` shows the service active.
- `journalctl --user -u battlens -f` shows the tracker's verbose lines if `--verbose` was added by hand.
- After a reboot the service is running and `battlens report` shows a current sample.
- `battlens uninstall-agent` leaves no unit file and `systemctl --user status battlens` reports it as not found.
- Starting `battlens track` in a terminal while the service runs prints the "already tracking" error and exits 3.

## Phase 6: workload tests on Linux

### System context

`WorkloadSystemContext.capture` needs Linux sources for each field.

| Field | macOS source | Linux source |
| --- | --- | --- |
| `osVersion` | `ProcessInfo.operatingSystemVersion` | Kernel release from `uname`, such as `7.2.15-4-omarchy` |
| `modelIdentifier` | `sysctl hw.model` | `/sys/class/dmi/id/sys_vendor` and `product_name`, joined. `Dell Inc. XPS 15 9520` here |
| `processorCount`, `activeProcessorCount` | `ProcessInfo` | Same calls |
| `thermalState` | `ProcessInfo.thermalState` | The constant `"n/a"` |
| `lowPowerModeEnabled` | `ProcessInfo.isLowPowerModeEnabled` | See below |

Linux has no four-level thermal state, and inventing thresholds would produce numbers nobody can defend. `WorkloadReportRenderer` already prints `n/a` for a missing value, so the tables stay aligned.

For low power mode, read `/sys/firmware/acpi/platform_profile` and `/sys/devices/system/cpu/cpu0/cpufreq/energy_performance_preference`. Report true when the profile is `low-power` or the preference is `power`. Report false when at least one file was readable and neither matched. Report nil when neither exists.

Add three optional fields to `WorkloadSystemContext`. All are nil in existing records and on macOS:

- `osName: String?`, from `PRETTY_NAME` in `/etc/os-release`.
- `powerProfile: String?`, the raw platform profile string. The XPS offers `cool`, `quiet`, `balanced`, and `performance`, which a boolean cannot express.
- `cpuTemperatureCelsius: Double?`, from the thermal zone whose `type` is `x86_pkg_temp`, falling back to `acpitz`. The `temp` file holds millidegrees.

`WorkloadTestDetailRenderer.swift:56` prints a literal `macOS`. Change it to `context.osName ?? "macOS"`, so old records still read correctly. Append the three new columns to the end of the workload CSV so existing column positions hold.

Keep the `/etc/os-release` parser pure and tested. Values may be quoted.

### Image phase

`runImageProcessing` builds four 160 by 96 PNGs, then repeats decode, flip, and scale to 96 by 96 until the phase deadline. The loop has no throttle. It keeps one core busy for the whole phase whatever the codec does, so the battery cost is set by the deadline and not by the image format. A faithful PNG decoder on Linux would buy nothing.

`PortableImageWorkload.swift` does the same shape of work in plain Swift:

1. Generate the same RGBA gradient the macOS code generates.
2. Encode it once with PNG's Sub filter per row. This is the "file".
3. Per iteration: reverse the filter to recover pixels, mirror horizontally, and scale to 96 by 96 with bilinear sampling into a new buffer.
4. Fold the output into the checksum.

The counters keep their meaning: `bytesRead` is the encoded size, `bytesWritten` is 96 * 96 * 4, and `recordsProcessed` counts images.

Split `runImageProcessing` so the loop and bookkeeping stay shared and only the per-image step is per platform. The portable file is unguarded, so its tests run on the Mac too.

### Wording

`WorkloadRunner.swift` says "Unplug the Mac or pass --allow-plugged-in". Take the noun from `PlatformInfo`.

### Everything else

`cpuBurst`, `fileIO`, `memoryTouch`, `textProcessing`, `jsonParsing`, `htmlProcessing`, and `cachedNetwork` use Foundation and Dispatch only. Run each once on Linux and compare the `recordsProcessed` order of magnitude with a Mac run as a sanity check.

### Done when

- `swift test` passes on Linux with the image test re-enabled.
- `battlens test --profile browser-media --duration 2m --allow-plugged-in --verbose` completes.
- `battlens tests show <id>` prints the distro name, model, and temperature.
- An unplugged 30-minute `office` run reports a drain rate, and `battlens report --tests` lists it.

## Phase 7: wording, docs, CI, and packaging

### User-facing text

Add to `PlatformInfo`:

```swift
enum PlatformInfo {
    static let osName: String          // "macOS" or "Linux"
    static let computerNoun: String    // "Mac" or "laptop"
    static let agentNoun: String       // "launch agent" or "systemd user service"
}
```

Sites to update:

- `main.swift` help text: "A macOS CLI", "Install a per-user launchd agent", "Remove the launchd agent".
- `ReportRenderer.swift:54`: "tracking for macOS".
- `ReportRenderer.swift:243` and `:295`: "use the Mac", "Plug in the Mac".
- `TerminalDashboard.swift:116`, `:147`, `:415`: "Launch agent removed", "Launch agent installed", and the key hint line.
- `BatteryReader`: "No internal battery was found on this Mac."

No test asserts on these strings today.

### README

Add a Linux section covering toolchain setup, build packages, `install -Dm755`, the data directory, the service commands, `journalctl`, and lingering. Add a short "how it works on Linux" list naming sysfs, logind, and uevents, and a note on charge limits.

### CI

The repository has no workflow yet. Add `.github/workflows/ci.yml` with two jobs:

- `macos-latest`: `swift build` and `swift test`.
- `ubuntu-latest` in a `swift:6.1-jammy` container: `apt-get update && apt-get install -y libsystemd-dev pkg-config`, then `swift build` and `swift test`.

Hosted runners have no battery. Add one smoke step that writes a fixture tree, sets `BATTLENS_POWER_SUPPLY_DIR` and `BATTLENS_DATA_DIR`, and runs `battlens snapshot` followed by `battlens report --plain`.

### Release build

```bash
swift build -c release --static-swift-stdlib
```

`--static-swift-stdlib` links the Swift runtime and Foundation into the binary, so the target machine needs no Swift installation. The result still links glibc and libsystemd dynamically. Check with `ldd .build/release/battlens`, which should list only system libraries.

Expect a binary in the tens of megabytes, because Foundation carries its locale data along. Run `strip` on it and measure before deciding whether the size matters.

Build release binaries in the Ubuntu 22.04 container so they run on older distros too.

### Done when

- CI is green on both jobs.
- A binary built in the container runs on the Omarchy host.
- `battlens help` on Linux mentions neither macOS nor launchd.

## Phase 8: optional Linux extras

None of these block the port. Each is small and independent.

- Battery health. `CHARGE_FULL / CHARGE_FULL_DESIGN` is free on Linux. The reference battery reads 5603000 / 7393000, or 76 percent of design capacity. Show it in the report header along with `CYCLE_COUNT` when the firmware reports a nonzero one.
- Power draw in watts. `POWER_NOW`, or `CURRENT_NOW * VOLTAGE_NOW`, gives the instantaneous draw. The sample above works out to 0.643 A * 12.177 V = 7.8 W. Store it as an optional sample field and plot it in the dashboard.
- Charge-limit awareness. Read `charge_control_end_threshold` and aim "time to full" at the limit, not at 100.
- Idle inhibit during `battlens test`. Take a logind `idle` block lock for the run so the desktop does not suspend mid-test.
- Thermal throttling. Compare `/sys/devices/system/cpu/cpu*/thermal_throttle/core_throttle_count` before and after each phase and record whether the CPU throttled.
- An AUR `PKGBUILD` that installs the binary and ships the unit file in `/usr/lib/systemd/user/`.

## Data compatibility

- File names, NDJSON framing, and millisecond timestamps do not change.
- Every new field is optional. Old binaries ignore keys they do not know, and new binaries decode old records with nil in the new fields.
- `powerSource` holds the same two strings on both platforms.
- `currentCapacity` and `maxCapacity` mean mAh or mWh on Linux and percent on macOS. `capacityUnit` records which. `level` is always a percentage, and it is the only capacity value the session analyzer and reports use.
- The raw CSV gets `capacity_unit` as a new last column. `RawDataCSVExporterTests` asserts the full header line and needs updating.
- Data directories from the two platforms should not be merged into one. Nothing in a record says which machine wrote it.

## Testing strategy

### Automated, on both platforms

| Area | What the tests cover |
| --- | --- |
| uevent text parser | Key stripping, blank lines, values containing `=` |
| Sample building | The nine fixture cases in phase 2 |
| Data directory | Override, `XDG_DATA_HOME`, relative `XDG_DATA_HOME` ignored, default |
| Suspend arithmetic | Long sleep, short sleep, no sleep, clamp to last awake time |
| Netlink datagram parser | A captured `power_supply` change event, a non-matching subsystem |
| Unit file renderer | Plain path, path with spaces, path with `%`, with and without data directory |
| `/etc/os-release` parser | Quoted and unquoted values, missing `PRETTY_NAME` |
| Portable image work | Filter round trip restores the pixels, output is 96 by 96, checksum is stable |
| Existing suite | All 13 current test files, unchanged apart from the IOKit split |

### Manual, on the reference laptop

| Scenario | Expected result |
| --- | --- |
| Unplug, wait 20 minutes, plug in | One discharge session, then a charging session starting at the plug time |
| `systemctl suspend`, wake after 5 minutes | Sample at suspend, span closed at suspend, new span from wake |
| Close lid, open after 5 minutes | Same as above |
| `sudo rtcwake -m freeze -s 120` | Span gap of about 120 seconds through the clock path |
| Suspend overnight on battery | Awake time excludes the night. The session's drain includes the overnight loss |
| Reboot with the service installed | Tracker running after boot, earlier span closed at shutdown |
| `kill -9` the tracker | Report bounds the open span at the last sample, as on macOS |
| Run `track` twice | Second instance refuses to start |
| Charge limit set to 80 percent, on AC | Status shows plugged in, not charging |
| `tui` in a small and a large terminal | Layout adapts, `q` restores the terminal |
| One week as a service | Daily awake bars and session estimates look right against your memory of the week |

`rtcwake` programs the hardware clock to wake the machine after the given number of seconds, then suspends by writing to `/sys/power/state`. It needs root and skips logind, which makes it the cleanest way to exercise the clock path.

## Risks and open questions

- Swift on Arch is unofficial. If `swiftly-bin` breaks after an Arch update, the container build still works. Keep the Dockerfile current.
- The `stderr` issue may have siblings. Swift 6 concurrency checking on Linux flags other glibc globals too. Phase 0's baseline build will show them all at once.
- UCSI `ONLINE` values can lag by seconds on some firmware. The status-first rule in phase 2 limits the damage, and the 30-second tick corrects any stale state.
- Some firmware reports `Unknown` status while on AC at full charge with no `Mains` supply. The table treats that as on battery. If the reference machine or a tester's machine does this, add a rule that a zero `CURRENT_NOW` with `Unknown` status means AC.
- Instantaneous time remaining is noisy. If it looks bad in the dashboard, smooth it in the tracker with a moving average over the last few samples and leave `snapshot` instantaneous.
- A 30-second tick wakes the process 2,880 times a day. Each wake reads one small file. That cost should be invisible in `powertop`, and it is worth checking there once.
- A fully static musl build would run on any distro, including non-systemd ones, but the static SDK has no libsystemd. Supporting it means compiling the logind monitor out and relying on the suspend clock alone. Defer until someone asks.
- Foundation's `Timer` on Linux probably runs on the monotonic clock, in which case the 300-second sample interval pauses during suspend and resumes after. The wake sample covers the gap either way. Confirm the behaviour in phase 3 by comparing sample timestamps around a suspend.

## Suggested commit sequence

1. Move sources to `Sources/battlens/`, no content changes.
2. Drop `import Darwin`, add `Console`, fix `ioctl`, add `PowerSourceName`.
3. Split platform code into `Platform/macOS/` and add Linux stubs. Linux build goes green here.
4. XDG data directory and its test.
5. `PowerSupplySysfs` with fixtures, then `BatteryReader+Linux`.
6. `capacityUnit` field and CSV column.
7. `UeventMonitor` and `PowerSourceObserver` for Linux.
8. `SuspendClock`, `onMissedSuspend`, and `handleMissedSuspend`.
9. `CBattLensLinux` target and `LogindSleepMonitor`.
10. `SystemdUserUnit`, `BackgroundAgent` rename, exit status 3.
11. Linux system context and the three optional context fields.
12. Portable image work.
13. Wording through `PlatformInfo`.
14. README, CI workflow, Dockerfile.

Commits 1 through 4 can be developed and verified on the Mac alone. Commits 5, 8, 10, 11, and 12 are mostly pure code with tests that run on either machine. Only 7 and 9 need the Linux laptop for every iteration.

## Implementation notes

The port followed the plan phase by phase. This section records what changed along the way.

### Toolchain on the reference machine

Docker was installed but unusable, because the user is not in the `docker` group and the daemon socket needs root. The `swiftly-bin` route was never tried. The port used mise:

```bash
mise install swift@6.4.3
export PATH="$HOME/.local/share/mise/installs/swift/6.4.3/usr/bin:$PATH"
```

mise downloads Swift.org's RHEL UBI 9 build. On Arch that build misses four libraries, and mise refuses to finish the install until they resolve:

- `libncurses.so.6`, `libform.so.6`, and `libpanel.so.6`. Arch only ships the wide-character variants. Symlinks to `/usr/lib/libncursesw.so.6`, `libformw.so.6`, and `libpanelw.so.6` work.
- `libxml2.so.2`. Arch moved to `libxml2.so.16`. The old library comes from Arch's `libxml2-legacy` package, which can be downloaded from a mirror, checked with `gpgv --keyring /etc/pacman.d/gnupg/pubring.gpg`, and unpacked with `bsdtar` without root.

The four files live in `~/.local/share/swift-compat-libs/`. Setting `LD_LIBRARY_PATH` to that directory gets `mise install` through its check, but the Swift 6.4 build system drops the variable when it runs the linker. Symlinking the four files into the toolchain's `usr/lib/swift/linux/` directory fixes that, because the toolchain binaries search there first.

`libpython3.9` is also missing. Only `lldb` needs it, so debugging with `lldb` does not work in this setup.

Swift 6.4 puts build products under `.build/out/Products/` and leaves `.build/debug` and `.build/release` as symlinks. `swift build --show-bin-path` prints the real directory on any version.

The finished code also builds and passes its tests with Swift 6.1.3, the minimum the manifest names.

### Phase 1

- The report and the dashboard keep their own fallback sizes, 80 columns and 100 by 32. They share one `ioctl` call through `TerminalSize.queryWindowSize()`.
- `LaunchAgentManager` became `BackgroundAgent` in this phase, not in phase 5.

### Phase 2

- Any supply `TYPE` that starts with `USB` counts as external power. Older kernels report `USB_C` and `USB_PD`.
- Time remaining is rounded to the nearest minute, and is nil when the machine is idle on AC.
- With several batteries, charging state comes from all of them even when the capacity numbers come from the first one only.
- A missing power supply directory gives the "No system battery" error and not a file system error.

### Phases 3 and 4

- The system library target has no `pkgConfig:` argument. The module map's `link "systemd"` line is enough, so pkg-config is not a build requirement.
- The clock check stays quiet between `PrepareForSleep(true)` and `PrepareForSleep(false)`. The boot-time timer fires the moment the kernel resumes, which is before logind announces the wake. Resetting the baseline on the wake signal alone, as the plan said, would have reported each suspend twice.
- `sleptAt` is clamped to the last tick or logind wake, not to the last sample. A sample can land after resume and before the tick, and clamping to it would erase the gap.
- The `Inhibit` call has a 5-second timeout, because it blocks the main queue.
- Dispatch watches a duplicate of the bus socket, so the bus can be freed immediately on shutdown.
- `BATTLENS_DEBUG=1` logs ticks, uevent bursts, logind signals, and lock changes to stderr.
- `BATTLENS_LOGIND_BUS_ADDRESS` points the logind monitor at another D-Bus address. It exists for testing against a fake logind on a private bus.

### Phase 5

Testing against systemd 262 corrected the escaping rules for the program path in `ExecStart=`:

- `%` is doubled, as planned.
- `$` is left alone. systemd never expands variables in the program path, and a doubled `$$` stays literal and fails with status 203/EXEC.
- systemd rejects a double quote, a backslash, or a single quote in a program path however they are escaped. `install-agent` refuses such a path with a message that says so.

Other changes:

- `uninstall-agent` also runs `systemctl --user reset-failed`, so a unit that had just failed does not stay listed in `systemctl --user --failed`.
- The unit gets the data directory as an absolute path. A relative `BATTLENS_DATA_DIR` would otherwise resolve against the service's working directory.
- A relative `--executable` is made absolute on both platforms.

### Phase 6

- The encoded image is a 12-byte header followed by PNG-style scanlines. There is no zlib and there are no PNG chunks.
- Each call adds its output checksum to a shared sum. That gives the transform an observable result, so the optimizer cannot remove it.
- In a release build the image phase processes about 1,850 images per second on the reference machine.

### Phase 7

- Tracker and workload progress lines go through `Console.info`, which writes with `FileHandle`. `print` is block-buffered when stdout is a pipe or journald, so `track --verbose` as a service showed nothing in `journalctl` until exit.
- `scripts/smoke-test.sh` runs the main commands against a fake battery. CI uses it.
- The release binary is about 70 MB, and about 56 MB after `strip`.

### Tests

The workload runner tests give a whole run 30 ms. Once the real Linux context capture read sysfs, a parallel test run could use up that budget, and the suite failed about one run in four. Those tests now inject a fixed context.

### macOS check

After the merge, the port was built and tested on a MacBook (Mac17,9, arm64) running macOS 27.2.1 with Apple Swift 6.4.2:

- A clean `swift build` gave no warnings, and `swift test` passed all 131 tests in 10 runs out of 10.
- The pre-port commit `3f64b45` was built next to it for comparison. On a copy of the Mac's real data, `help`, the unknown-command error, `report`, `tests list`, `tests show`, `report --tests`, `test --list-profiles`, and every dashboard view gave byte-identical output from both builds, apart from the current-sample timestamp.
- `export` and `tests export` gave the same rows, with the new columns appended at the end.
- `snapshot` read the battery through IOKit, and `where` still gives `~/Library/Application Support/battlens`.
- A 45-second `browser-media` workload test completed on the CoreGraphics image path. Its progress lines arrived while it ran when piped.
- `track` ran with the IOKit observers, stopped cleanly on SIGINT, and wrote one awake span.
- A release build links only system frameworks and runs.

### Still unverified

- `install-agent` and `uninstall-agent` on macOS. The launch agent label is fixed, so testing them on the Mac would have replaced its running agent.
- A real suspend, a lid close, and `rtcwake`. The logind code was tested against a fake logind on a private bus, and the clock arithmetic has unit tests.
- A real charger plug or unplug. The kernel sent no `power_supply` uevent during a 13-minute run on battery, so the path that accepts a kernel event has only been tested with parsed fixtures and with spoofed datagrams that it correctly dropped.
- The CI workflow and the Dockerfile. Neither could be run on the reference machine.
- The `Linger=no` wording, reboot survival of the service, and a week of real tracking.

## References

- `man 5 systemd.service`, `man 5 systemd.unit`, `man 1 loginctl`, `man 1 systemd-inhibit`
- `man 3 sd-bus`, `man 3 sd_bus_add_match`, `man 3 sd_bus_message_read_basic`
- `man 7 netlink`, `man 2 timerfd_create`, `man 2 clock_gettime`, `man 8 rtcwake`
- logind inhibitor locks: https://systemd.io/INHIBITOR_LOCKS/
- Kernel power supply class: https://docs.kernel.org/power/power_supply_class.html
- sysfs power supply ABI: https://www.kernel.org/doc/Documentation/ABI/testing/sysfs-class-power
- XDG Base Directory spec: https://specifications.freedesktop.org/basedir-spec/latest/
- swiftly: https://www.swift.org/swiftly/documentation/swiftly/getting-started/
- `swiftly-bin` on the AUR: https://aur.archlinux.org/packages/swiftly-bin
- Swift `stderr` concurrency issue on Linux: https://github.com/swiftlang/swift/issues/75601
- Static Linux SDK: https://www.swift.org/documentation/articles/static-linux-getting-started.html
