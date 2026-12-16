#!/usr/bin/env bash
# The offscreen capture: every RenderHarness surface drawn to a PNG, never the real screen.
#
#   GOH_CAPTURE_OUT=DIR tools/capture_ui.sh     # what goh's pre-push capture check runs
#   tools/capture_ui.sh DIR                     # the same, by hand
#
# goh (GOH.CAPTUREDECLARED) runs the command `.gatesrc` names as GOH_CAPTURE in the pushed
# commit's export and judges every PNG it leaves in $GOH_CAPTURE_OUT: none, or a blank one, is red.
# This is that command. It builds the app (the export carries no Koffee.xcodeproj: xcodegen makes
# it) and runs it once per surface with KOFFEE_RENDER set, which draws the surface from an
# in-memory fixture into a bitmap in a borderless window parked off screen and exits before the
# application runs (Koffee/App/RenderHarness.swift). Nothing reaches the display, and nothing
# reads or writes the owner's database.
#
# The surfaces are READ from RenderHarness.Surface, not listed here: a surface added there is
# captured without anyone remembering this file.
#
# KOFFEE_CAPTURE_APP=PATH runs an already-built Koffee executable instead of building one; the
# calibration (tools/capture_ui_test.sh) drives the script's failure paths through it.
set -euo pipefail

here="${BASH_SOURCE[0]%/*}"; [[ "$here" = /* ]] || here="$PWD/$here"
root="${here%/*}"
GOH="${GOH_DIR:-${GOH:-$HOME/.local/share/goh/root}}"
# bash >= 5, never Apple's 3.2 (goh lib/bash5.sh): re-execs under one, or dies naming the fix.
# shellcheck source=/dev/null
. "$GOH/lib/bash5.sh" || exit; goh_bash5 "$@"
# shellcheck source=/dev/null
. "$GOH/tui/lib.sh"

out="${1:-${GOH_CAPTURE_OUT:-}}"
[ -n "$out" ] || die "capture: no output directory (pass one, or set GOH_CAPTURE_OUT)"
mkdir -p "$out"
[[ "$out" = /* ]] || out="$PWD/$out"

harness="$root/Koffee/App/RenderHarness.swift"
surfaces="$(awk '
	/enum Surface[^A-Za-z]/ { inside = 1; next }
	inside && /^[[:space:]]*}/ { exit }
	inside && /^[[:space:]]*case [a-z][A-Za-z0-9]*[[:space:]]*$/ { print $2 }
' "$harness")"
[ -n "$surfaces" ] || die "capture: no surfaces found in RenderHarness.Surface ($harness)"

app="${KOFFEE_CAPTURE_APP:-}"
if [ -z "$app" ]; then
	require_commands xcodegen xcodebuild
	# One build cache per machine, so the package checkout (GRDB) is fetched
	# once rather than on every push; the export's own sources are what get compiled.
	derived="${KOFFEE_CAPTURE_DERIVED:-${XDG_CACHE_HOME:-$HOME/Library/Caches}/koffee-capture/DerivedData}"
	step "capture: building Koffee (Debug) into $derived"
	(cd "$root" && xcodegen generate --quiet)
	log="$(mktemp "${TMPDIR:-/tmp}/koffee-capture-build.XXXXXX")"
	if ! xcodebuild build -quiet \
		-project "$root/Koffee.xcodeproj" -scheme Koffee -configuration Debug \
		-destination 'generic/platform=macOS' -derivedDataPath "$derived" >"$log" 2>&1; then
		tail -40 "$log" >&2
		rm -f "$log"
		die "capture: the Koffee build failed"
	fi
	rm -f "$log"
	app="$derived/Build/Products/Debug/Koffee.app/Contents/MacOS/Koffee"
fi
[ -x "$app" ] || die "capture: no Koffee executable at $app"

failed=0
for surface in $surfaces; do
	png="$out/$surface.png"
	rm -f "$png"
	if ! KOFFEE_RENDER="$surface" KOFFEE_RENDER_OUT="$png" "$app" </dev/null; then
		err "capture: $surface did not render (the app exited non-zero)"
		failed=1
	elif [ ! -s "$png" ]; then
		err "capture: $surface wrote no PNG at $png"
		failed=1
	else
		ok "capture: $surface -> $png"
	fi
done
[ "$failed" -eq 0 ] || die "capture: a surface did not render"
