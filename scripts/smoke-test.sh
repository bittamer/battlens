#!/bin/sh
# Smoke test for a built battlens binary. Needs no battery: it builds a fake
# /sys/class/power_supply tree and points battlens at it.
#
# Linux only: macOS reads the battery from IOKit and ignores the fixture.
#
# Usage: scripts/smoke-test.sh path/to/battlens
# Exits non-zero on the first failed check.

set -eu

if [ "$#" -ne 1 ]; then
    echo "usage: $0 path/to/battlens" >&2
    exit 2
fi

bin=$1
if [ ! -x "$bin" ]; then
    echo "smoke: $bin is not an executable file" >&2
    exit 2
fi

work=$(mktemp -d "${TMPDIR:-/tmp}/battlens-smoke.XXXXXX")
trap 'rm -rf "$work"' EXIT INT TERM

supplies=$work/power_supply
data=$work/data
mkdir -p "$supplies/BAT0" "$supplies/AC" "$data"

# One energy-family battery (µWh and µW), charging, plus mains online.
# 42000000 / 60000000 µWh is 70 percent.
cat > "$supplies/BAT0/uevent" <<'UEVENT'
POWER_SUPPLY_NAME=BAT0
POWER_SUPPLY_TYPE=Battery
POWER_SUPPLY_STATUS=Charging
POWER_SUPPLY_PRESENT=1
POWER_SUPPLY_ENERGY_FULL_DESIGN=70000000
POWER_SUPPLY_ENERGY_FULL=60000000
POWER_SUPPLY_ENERGY_NOW=42000000
POWER_SUPPLY_POWER_NOW=20000000
POWER_SUPPLY_CAPACITY=70
UEVENT

cat > "$supplies/AC/uevent" <<'UEVENT'
POWER_SUPPLY_NAME=AC
POWER_SUPPLY_TYPE=Mains
POWER_SUPPLY_ONLINE=1
UEVENT

BATTLENS_POWER_SUPPLY_DIR=$supplies
BATTLENS_DATA_DIR=$data
export BATTLENS_POWER_SUPPLY_DIR BATTLENS_DATA_DIR

failures=0

# check NAME NEEDLE OUTPUT: passes when OUTPUT contains NEEDLE.
check() {
    case $3 in
        *"$2"*)
            echo "ok   $1: found '$2'"
            ;;
        *)
            echo "FAIL $1: expected '$2' in:" >&2
            printf '%s\n' "$3" | sed 's/^/    /' >&2
            failures=$((failures + 1))
            ;;
    esac
}

# run NAME ARGS...: runs battlens, stops the script if it exits non-zero.
run() {
    name=$1
    shift
    if ! output=$("$bin" "$@" 2>&1); then
        echo "FAIL $name: battlens $* exited non-zero:" >&2
        printf '%s\n' "$output" | sed 's/^/    /' >&2
        exit 1
    fi
}

run snapshot snapshot
check snapshot "Logged 70.0%" "$output"
check snapshot "AC Power" "$output"

run report report --plain
check report "70.0%" "$output"
check report "AC Power" "$output"
check report "for Linux" "$output"

run export export
check export "record_type,timestamp" "$output"
check export "AC Power" "$output"

run where where
check where "$data" "$output"

run help help
check help "BATTLENS_POWER_SUPPLY_DIR" "$output"
check help "systemd user service" "$output"

if [ "$failures" -ne 0 ]; then
    echo "smoke: $failures check(s) failed" >&2
    exit 1
fi

echo "smoke: all checks passed"
