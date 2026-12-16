#!/usr/bin/env bash
# The calibration: the greyscale check can still fail.
#
# A gate that cannot fail is not a gate. This plants a distinction that fails in greyscale --
# the chart's "At Bedtime" figure, which is red over 50 mg and green under it -- and reads the
# checker's verdict by its MESSAGE, not only by its exit code: a checker that says "red" for
# the wrong reason is not a checker that works.
#
# The plant is made in a COPY of the sources, never in the working tree: the point is to prove
# the check bites, not to break the app on the way to the answer.
#
#   tools/greyscale_gate_test.sh
set -uo pipefail

here="${BASH_SOURCE[0]%/*}"; [[ "$here" = /* ]] || here="$PWD/$here"
root="${here%/*}"
GOH="${GOH_DIR:-${GOH:-$HOME/.local/share/goh/root}}"
# bash >= 5, never Apple's 3.2 (goh lib/bash5.sh): re-execs under one, or dies naming the fix.
# shellcheck source=/dev/null
. "$GOH/lib/bash5.sh" || exit; goh_bash5 "$@"
# shellcheck source=/dev/null
. "$GOH/tui/lib.sh"

work="$(mktemp -d "${TMPDIR:-/tmp}/koffee-greyscale-calibration.XXXXXX")"
trap 'rm -rf "$work"' EXIT

cp -R "$root/Koffee" "$work/Koffee"
mkdir -p "$work/LiquidContainer"
cp -R "$root/LiquidContainer/Sources" "$work/LiquidContainer/Sources"

# The plant: the chart's over-limit figure goes from red to orange, which in greyscale is the
# same shade as green (1.3 L* apart) -- the distinction would ride on hue alone, and a reader
# with the colour turned off could not tell "over 50 mg" from "under 50 mg".
target="$work/Koffee/UI/UnifiedChartView.swift"
if ! grep -q 'bedtimeCaffeine > 50 ? .red : .green' "$target"; then
	die "the calibration could not find its plant site in $target: the line has moved, and a calibration that cannot plant proves nothing"
fi

# The unplanted tree must be green, or the checker is red for a reason of its own.
test_the_unplanted_tree_is_green() {
	local output
	# spawn-ok(SP5 subject=test_the_unplanted_tree_is_green): the gate script is what this calibrates.
	if ! output="$(bash "$here/greyscale_gate.sh" --root "$work" 2>&1)"; then
		printf '%s\n' "$output" >&2
		die "the unplanted tree is already red -- the check cannot be calibrated on it"
	fi
	ok "the unplanted tree is green"
}

# The verdict is read by its MESSAGE: the file, the two states and the reason.
test_a_distinction_in_hue_alone_is_red_and_named() {
	local output said
	sed -i '' 's/bedtimeCaffeine > 50 ? .red : .green/bedtimeCaffeine > 50 ? .orange : .green/' "$target"
	# spawn-ok(SP5 subject=test_a_distinction_in_hue_alone_is_red_and_named): the gate script is what this calibrates.
	if output="$(bash "$here/greyscale_gate.sh" --root "$work" 2>&1)"; then
		printf '%s\n' "$output" >&2
		die "the checker passed a tree that carries a distinction that fails in greyscale"
	fi
	for said in UnifiedChartView.swift .orange 'L* apart'; do
		if [[ "$output" != *"$said"* ]]; then
			printf '%s\n' "$output" >&2
			die "the checker went red without saying '$said'"
		fi
	done
	ok "the greyscale check can fail, and it names the distinction"
}

test_the_unplanted_tree_is_green
test_a_distinction_in_hue_alone_is_red_and_named
