#!/usr/bin/env bash
# The greyscale check: every visual distinction must survive the removal of the colour channel.
#
# The roadmap's "Recurring gates" has said, since it was written: "Greyscale single-channel
# check on every new visual distinction." That was DISCIPLINE, not automation: nothing ran it,
# so a distinction that fails in greyscale passed the gate silently. This is the harness.
#
# WHAT IT CHECKS. A "visual distinction" is a set of mutually exclusive states of the app that
# the UI tells apart by COLOUR. The house rule is that no distinction rides on one channel --
# colour reinforces, shape and text carry -- so the question this asks is: with the colour
# channel removed, is the state still identifiable?
#
#   tools/greyscale_gate.sh              # check the repo
#   tools/greyscale_gate.sh --root PATH  # check a copy of it (the calibration does)
#
# The states are DISCOVERED in the sources (an if/else chain, a switch, a ternary chain), not
# read from a list: a list would go stale, and a stale list is a gate that checks the wrong
# thing. Every colour is MEASURED through AppKit in the light and the dark appearance, and
# turned into the greyscale the reader would actually see. A distinction carried by colour
# alone, whose colours are closer than the threshold, is red, and it is named: the file, the
# declaration, the two states, their colours, and the measured gap.
#
# The checker is a small Swift program (tools/greyscale/) because the colours have to be
# resolved through the platform: a table of remembered RGB values is a table that rots.
set -uo pipefail

here="${BASH_SOURCE[0]%/*}"; [[ "$here" = /* ]] || here="$PWD/$here"
root="${here%/*}"
GOH="${GOH_DIR:-${GOH:-$HOME/.local/share/goh/root}}"
# bash >= 5, never Apple's 3.2 (goh lib/bash5.sh): re-execs under one, or dies naming the fix.
# shellcheck source=/dev/null
. "$GOH/lib/bash5.sh" || exit; goh_bash5 "$@"
# shellcheck source=/dev/null
. "$GOH/tui/lib.sh"

# The built checker is kept under .build, named for its sources: the calibration and the check run
# one build, and an edited checker is a new name. Built aside and moved, so two runs cannot meet.
#
# Through `xcrun`, because a swiftly toolchain on PATH shadows Xcode's and cannot find the platform
# SDK (the same trap the house swift gate documents).
sources=("$here"/greyscale/*.swift)
key="$(cat "${sources[@]}" | shasum)" || die "greyscale gate: the checker's sources could not be read" 2
checker="$root/.build/greyscale/${key%% *}"
if [ ! -x "$checker" ]; then
	require_commands xcrun
	mkdir -p "$root/.build/greyscale"
	if ! xcrun swiftc -o "$checker.$$" "${sources[@]}" || ! mv "$checker.$$" "$checker"; then
		rm -f "$checker.$$"
		die "greyscale gate: the checker did not build" 2
	fi
fi

exec "$checker" --root "$root" "$@"
