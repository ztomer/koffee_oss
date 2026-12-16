#!/usr/bin/env bash
# Per-repo gate entry point. Declares which toolchains this repo contains and
# delegates; it holds no gate logic of its own.
#   --staged : pre-commit scope: the structural layer (it lints the staged Swift files too)
#   --full   : pre-push scope: the same, then the Swift gate and this repo's own checks
set -euo pipefail
here="${BASH_SOURCE[0]%/*}"; [[ "$here" = /* ]] || here="$PWD/$here"
GOH="${GOH_DIR:-${GOH:-$HOME/.local/share/goh/root}}"
# bash >= 5, never Apple's 3.2 (goh lib/bash5.sh): re-execs under one, or dies naming the fix.
# shellcheck source=/dev/null
. "$GOH/lib/bash5.sh" || exit; goh_bash5 "$@"

# Informational flags never reach the gates below.
case "${1:-}" in
  -h|--help)
    echo "usage: gate.sh [--staged | --full | --doctor [repo] | --help]"
    exit 0 ;;
  --doctor)  exec bash "$GOH/gates/doctor.sh" "${2:-$PWD}" ;;
esac

"$GOH/gates/structural.sh" "$@"

if [ "${1:-}" = "--full" ]; then
    # The machine-wide gate slot (one helper, in goh): a full gate waits its turn beside every
    # other on this machine, and reuses its push gate's slot when nested in one.
    # shellcheck source=/dev/null
    . "$GOH/tui/lib.sh"
    # shellcheck source=/dev/null
    . "$GOH/lib/gate_slot.sh"
    trap gate_slot_release EXIT
    gate_slot_acquire "${PWD##*/}"

    # Koffee.xcodeproj is xcodegen output and gitignored, so the clean export of the pushed commit
    # that the pre-push gate tests has none. Generate it from project.yml on every run, never carry
    # one in (GOH_EXPORT_KEEP would test a stale project against fresh sources).
    command -v xcodegen >/dev/null || die "xcodegen not found: the gate generates Koffee.xcodeproj (brew install xcodegen)" 2
    xcodegen generate --quiet

    # The quick checks first: each is red in seconds, not after a full xcodebuild run. A check's
    # calibration runs before it, and says the check can still fail.
    bash "$here/no_bare_print.sh"
    bash "$here/ship_release_test.sh"
    bash "$here/capture_ui_test.sh"
    bash "$here/greyscale_gate_test.sh"
    bash "$here/greyscale_gate.sh"

    # swiftlint --strict, the tests with no warning, and the coverage floors (GOH_SWIFT_COV_MIN and
    # tools/coverage_floors.jsonc).
    "$GOH/gates/swift_gate.sh" .

    # The architectures the app SHIPS against the ones project.yml DECLARES. After the Swift gate:
    # that one wipes .build when it is cold, and a Release build made before it would go too.
    bash "$here/arch_gate_test.sh"
    bash "$here/arch_gate.sh"
fi
