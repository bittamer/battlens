# battlens

`battlens` is a Swift command-line tool for macOS and Linux laptops. It logs:

- battery level over time
- awake time over time, based on real sleep/wake notifications
- unplugged sessions so you can estimate usable time per charge
- charging sessions so you can see charge-up pace and time-to-full estimates

macOS needs macOS 13 or newer. Linux needs a glibc distro with systemd. See [Linux](#linux) for the details.

## Build

```bash
swift build -c release
```

On Linux, install the build packages first. See [Build and install on Linux](#build-and-install-on-linux).

## Quick start

Run the tracker in the foreground:

```bash
.build/release/battlens track --interval 300 --verbose
```

Render a report:

```bash
.build/release/battlens report --days 7 --sessions 8
```

Export all raw stored data as CSV:

```bash
.build/release/battlens export --output battlens-raw.csv
```

Open the interactive terminal dashboard:

```bash
.build/release/battlens tui
.build/release/battlens dashboard --refresh 5 --days 7
```

Log a one-off sample:

```bash
.build/release/battlens snapshot
```

Run `battlens help` for every command and option.

## Run in the background

On macOS, install a `launchd` agent so tracking resumes automatically after login:

```bash
.build/release/battlens install-agent --interval 300 --executable "$(pwd)/.build/release/battlens"
```

Remove it later with:

```bash
.build/release/battlens uninstall-agent
```

On Linux the same two commands manage a systemd user service. See [Run as a systemd user service](#run-as-a-systemd-user-service).

## Data location

By default BattLens stores its data in:

```text
~/Library/Application Support/battlens     (macOS)
~/.local/share/battlens                    (Linux)
```

You can override that with `BATTLENS_DATA_DIR=/some/path`. `battlens where` prints the directory in use.

The files have the same format on both platforms. A data directory copied from a Mac renders the same report on Linux. Keep each machine's data in its own directory, because nothing in a record says which machine wrote it.

## Notes

- `track` records battery samples on startup, on wake, on sleep, when the power source changes, and on a repeating timer.
- `tui` and `dashboard` open a live terminal dashboard. Use `q` to quit, arrow keys to switch views or select sessions, `t` to cycle ranges, `s` to log a snapshot, `e` on the Raw view to export CSV, and `i`/`u` to install or remove the launch agent, or the systemd user service on Linux.
- Awake time is tracked as "time not asleep", which is usually the best proxy for actual laptop-use time in terminal tools.
- The report merges overlapping awake spans, tracks discharge sessions for per-session and cross-session full-charge awake runtime estimates, and tracks charging sessions for pace and time-to-full estimates.

## Linux

The Linux build runs every command the macOS build has. It reads the battery from the kernel, follows sleep and wake through systemd-logind, and runs in the background as a systemd user service. The [port plan](docs/linux-amd64-port-plan.md) explains each design choice in more depth.

### Requirements

- An x86_64 distro with glibc and systemd. Musl distros and distros without systemd, such as Alpine, Void, and Artix, are not supported.
- Swift 6.1 or newer.
- The libsystemd headers to build. The binary links `libsystemd.so.0`, which every systemd distro already has.

| Distro | Package |
| --- | --- |
| Arch | `systemd-libs` |
| Debian, Ubuntu | `libsystemd-dev` |
| Fedora | `systemd-devel` |

On Arch, `systemd-libs` ships the headers too, so it is usually installed already. `ls /usr/include/systemd/sd-bus.h` confirms the header is there.

### Get a Swift toolchain on Arch

Swift.org publishes no Arch package. Neither of these two routes was tested during the port:

1. Install `swiftly-bin` from the AUR. swiftly is the Swift project's toolchain manager. Then run `swiftly install latest`, which downloads a toolchain into your home directory, and `swiftly use latest` to select it. `swift --version` confirms it worked.
2. Build in Docker instead and install nothing on the host. The `Dockerfile` in this repository is Ubuntu 22.04 with Swift 6.1 and the libsystemd headers.

```bash
docker build -t battlens-build .
docker run --rm -v "$PWD":/src battlens-build \
    swift build -c release --static-swift-stdlib --scratch-path .build-docker
```

`--scratch-path` keeps the container's build output apart from your host `.build`. The binary ends up at `.build-docker/release/battlens`. With rootful Docker the files are owned by root.

The port itself was built a third way, with `mise install swift@6.4.3` and four compatibility libraries. The [port plan's implementation notes](docs/linux-amd64-port-plan.md#implementation-notes) list the steps.

The Docker route is the better way to make release binaries. A binary built against Ubuntu 22.04's glibc 2.35 runs on newer distros, but a binary built on Arch's newer glibc refuses to start on older ones.

### Build and install on Linux

```bash
swift build -c release --static-swift-stdlib
install -Dm755 "$(swift build -c release --show-bin-path)/battlens" ~/.local/bin/battlens
```

`--static-swift-stdlib` links the Swift runtime and Foundation into the binary, so the machine that runs it needs no Swift installation. It still links glibc and libsystemd dynamically. `ldd ~/.local/bin/battlens` lists what it loads. With Swift 6.4 the binary is about 70 MB, mostly Foundation and its locale data. `strip` takes it to about 56 MB.

`swift build --show-bin-path` prints the directory the build put the binary in, which differs between Swift versions. `install -D` creates `~/.local/bin` if it is missing, and `-m755` makes the copy executable in the same step.

Make sure `~/.local/bin` is in your `PATH`. `command -v battlens` prints the path when it is.

### Data directory on Linux

BattLens picks the first of these that applies:

1. `$BATTLENS_DATA_DIR`, if it is set and not empty.
2. `$XDG_DATA_HOME/battlens`, if `XDG_DATA_HOME` is an absolute path.
3. `~/.local/share/battlens`.

### Run as a systemd user service

```bash
battlens install-agent --interval 300
```

This writes `~/.config/systemd/user/battlens.service`, then runs `systemctl --user daemon-reload` so systemd reads the new file, `systemctl --user enable battlens.service` so it starts at every login, and `systemctl --user restart battlens.service` to start it now. A user service needs no root.

The service runs the binary you started `install-agent` with. If that binary is inside `.build/`, `install-agent` warns you, because `swift package clean` or a rebuild would break the service. Install to `~/.local/bin` first, as above. `--executable /path/to/battlens` picks a different binary.

If `BATTLENS_DATA_DIR` is set when you run `install-agent`, the unit sets it for the service too.

Check that the service is running:

```bash
systemctl --user status battlens
```

Follow its output live:

```bash
journalctl --user -u battlens -f
```

The service logs only errors and warnings by default. To see a line for every sleep, wake, and power change, add `--verbose` to the `ExecStart=` line in the unit file, then run `systemctl --user daemon-reload` and `systemctl --user restart battlens`. Running `install-agent` again rewrites the unit and drops the flag.

Remove the service:

```bash
battlens uninstall-agent
```

This stops and disables the service, deletes the unit file, and reloads systemd. Your data stays where it was.

If you start `battlens track` in a terminal while the service runs, it exits with status 3 and an "already tracking" message. The unit tells systemd not to restart on status 3, so the two trackers never fight in a restart loop.

### Lingering

A user service starts when you log in and stops when your last session ends. With lingering on, systemd starts your user manager at boot, so the tracker also runs before you log in and after you log out.

```bash
loginctl show-user "$USER" -p Linger
```

`Linger=yes` means it is on. To turn it on:

```bash
loginctl enable-linger
```

`install-agent` prints the current setting but never changes it. `loginctl disable-linger` turns it off again.

### How it works on Linux

- Battery. BattLens reads `/sys/class/power_supply/*/uevent`, the same files UPower reads. It needs no daemon and no privileges. It ignores peripheral batteries, such as a wireless mouse, which the kernel marks `SCOPE=Device`.
- Sleep and wake. The tracker listens for logind's `PrepareForSleep` signal on the system bus. It holds a delay inhibitor lock, so logind waits for it to record a sample before the machine sleeps. `systemd-inhibit --list` shows the lock while the tracker runs.
- Missed suspends. Every 30 seconds the tracker compares `CLOCK_BOOTTIME` with `CLOCK_MONOTONIC`. The first counts time spent suspended and the second does not, so a growing gap means the machine slept. This catches suspends that bypass logind, such as `rtcwake`.
- Power source changes. The kernel sends a uevent over a netlink socket when the charger connects or the battery status changes. The tracker records a sample within a second or two.
- Background running. A systemd user unit replaces the macOS launch agent, and journald replaces its log files.

### Known limits

- Charge limits. If the laptop stops charging at a threshold, for example 80 percent set through `charge_control_end_threshold`, the battery reports `Not charging` and BattLens treats it as plugged in and idle. The report's time-to-full estimate still aims at 100 percent.
- The time remaining shown for the current sample comes from the kernel's instantaneous power draw. It jumps around more than the smoothed macOS figure. The session-based estimates in the report do not use it.
- Distros without systemd are not supported, because the binary needs `libsystemd.so.0` and the service needs a systemd user manager.
- `battlens test` results from Linux and macOS are not comparable. Drain rates only compare well on the same machine and OS. The image phase also uses different code on each platform.

### Troubleshooting

Turn on diagnostics for power, sleep, and uevent handling. They go to stderr:

```bash
BATTLENS_DEBUG=1 battlens track --interval 60 --verbose
```

Compare what BattLens reads with what the kernel reports:

```bash
battlens snapshot
cat /sys/class/power_supply/BAT*/uevent
```

The level from `snapshot` should be within a point of `POWER_SUPPLY_CAPACITY`. BattLens computes its own level from `ENERGY_NOW` and `ENERGY_FULL`, or `CHARGE_NOW` and `CHARGE_FULL`, so it has decimals.

Point BattLens at a different power supply tree with `BATTLENS_POWER_SUPPLY_DIR`. This is useful on a machine with no battery, or to test how BattLens handles a specific firmware's files. Pair it with a throwaway data directory so the test samples stay out of your real history:

```bash
BATTLENS_POWER_SUPPLY_DIR=/tmp/fake-supplies BATTLENS_DATA_DIR=/tmp/battlens-test battlens snapshot
```

`scripts/smoke-test.sh` builds such a tree with one charging battery and runs the main commands against it. CI uses it, and you can run it against any build:

```bash
scripts/smoke-test.sh "$(swift build --show-bin-path)/battlens"
```

The journal may show `Failed to set thread priority for worker thread` once when the service starts. The line comes from Swift's Dispatch library, which asks to change a worker thread's priority and is refused inside a user service. It is harmless.

If `install-agent` reports that it cannot reach the user manager, you are probably in a shell without a user session, such as `su` or some SSH setups. `echo "$XDG_RUNTIME_DIR"` should print `/run/user/` followed by your user ID. The error message includes the unit file path and the commands to finish by hand.
