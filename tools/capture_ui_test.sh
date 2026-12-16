#!/usr/bin/env bash
# Calibration for tools/capture_ui.sh: the capture must capture every surface, and must be ABLE to fail.
#
# goh's pre-push check judges the PNGs the capture leaves (none, or a blank one, is red); what it
# cannot see is a surface the capture never asked for, or a render that failed while another
# succeeded. This drives the script with a FAKE Koffee executable (KOFFEE_CAPTURE_APP), so no
# build runs here: one that renders, one that exits non-zero for one surface, one that exits 0 but
# writes nothing. And a copy of the harness with a surface added, which the capture must pick up
# without anyone editing the script.
#
# Every red is read by its MESSAGE, not only by its exit code: a script that exits 1 for the wrong
# reason is not the failure under test.
set -euo pipefail

here="${BASH_SOURCE[0]%/*}"; [[ "$here" = /* ]] || here="$PWD/$here"
root="${here%/*}"
GOH="${GOH_DIR:-${GOH:-$HOME/.local/share/goh/root}}"
# bash >= 5, never Apple's 3.2 (goh lib/bash5.sh): re-execs under one, or dies naming the fix.
# shellcheck source=/dev/null
. "$GOH/lib/bash5.sh" || exit; goh_bash5 "$@"
# shellcheck source=/dev/null
. "$GOH/tui/lib.sh"

info "capture calibration: every surface captured, and the capture can fail"

work="$(mktemp -d "${TMPDIR:-/tmp}/koffee-capture-test.XXXXXX")"
trap 'rm -rf "$work"' EXIT

# A fake Koffee: writes a few bytes to KOFFEE_RENDER_OUT, unless told to fail on one surface
# (FAKE_FAIL) or to write nothing for one (FAKE_SILENT).
fake="$work/Koffee"
cat >"$fake" <<'EOF'
#!/usr/bin/env bash
[ "${KOFFEE_RENDER:-}" = "${FAKE_FAIL:-}" ] && exit 1
[ "${KOFFEE_RENDER:-}" = "${FAKE_SILENT:-}" ] && exit 0
printf 'png:%s\n' "$KOFFEE_RENDER" >"$KOFFEE_RENDER_OUT"
EOF
chmod +x "$fake"

fails=0
pass() { ok "$1"; }
fail() { err "$1"; fails=$((fails + 1)); }

# 1. The real catalog: one PNG per RenderHarness.Surface case, named by the case.
expected="$(sed -n '/enum Surface: String, CaseIterable {/,/^    }/p' "$root/Koffee/App/RenderHarness.swift" |
	grep -cE '^[[:space:]]*case [a-z]')"
if KOFFEE_CAPTURE_APP="$fake" bash "$here/capture_ui.sh" "$work/all" >"$work/all.log" 2>&1; then
	got="$(find "$work/all" -maxdepth 1 -name '*.png' | wc -l | tr -d ' ')"
	if [ "$expected" -ge 3 ] && [ "$got" = "$expected" ] &&
		[ -s "$work/all/dashboard.png" ] && [ -s "$work/all/notifications.png" ] && [ -s "$work/all/menubar.png" ]; then
		pass "every surface captured ($got of $expected)"
	else
		fail "captured $got PNGs of $expected surfaces"
	fi
else
	fail "a capture of renderable surfaces failed: $(tail -3 "$work/all.log")"
fi

# 2. A surface whose render fails is red, and named.
if FAKE_FAIL=notifications KOFFEE_CAPTURE_APP="$fake" bash "$here/capture_ui.sh" "$work/fail" >"$work/fail.log" 2>&1; then
	fail "a failed render passed"
elif grep -q 'notifications did not render' "$work/fail.log"; then
	pass "a failed render is red and named"
else
	fail "a failed render was red for another reason: $(tail -3 "$work/fail.log")"
fi

# 3. A render that exits 0 and writes nothing is red, and named.
if FAKE_SILENT=menubar KOFFEE_CAPTURE_APP="$fake" bash "$here/capture_ui.sh" "$work/silent" >"$work/silent.log" 2>&1; then
	fail "a render that wrote nothing passed"
elif grep -q 'menubar wrote no PNG' "$work/silent.log"; then
	pass "a render that wrote nothing is red and named"
else
	fail "a silent render was red for another reason: $(tail -3 "$work/silent.log")"
fi

# 4. No output directory is red, not a capture into the working directory.
if (unset GOH_CAPTURE_OUT; KOFFEE_CAPTURE_APP="$fake" bash "$here/capture_ui.sh") >"$work/noout.log" 2>&1; then
	fail "a capture with no output directory passed"
elif grep -q 'no output directory' "$work/noout.log"; then
	pass "no output directory is red"
else
	fail "no output directory was red for another reason: $(tail -3 "$work/noout.log")"
fi

# 5. A surface added to the harness is captured with no edit to the script.
copy="$work/tree"
mkdir -p "$copy/tools" "$copy/Koffee/App"
cp "$here/capture_ui.sh" "$copy/tools/"
awk '{ print } /^        case menubar$/ { print "        case planner" }' "$root/Koffee/App/RenderHarness.swift" >"$copy/Koffee/App/RenderHarness.swift"
if ! grep -q '^        case planner$' "$copy/Koffee/App/RenderHarness.swift"; then
	fail "the added-surface fixture did not take (the harness's case layout changed)"
elif KOFFEE_CAPTURE_APP="$fake" bash "$copy/tools/capture_ui.sh" "$work/added" >"$work/added.log" 2>&1 &&
	[ -s "$work/added/planner.png" ]; then
	pass "a surface added to the harness is captured"
else
	fail "a surface added to the harness was not captured: $(tail -3 "$work/added.log")"
fi

if [ "$fails" -eq 1 ]; then
	die "capture calibration: 1 case wrong"
elif [ "$fails" -gt 1 ]; then
	die "capture calibration: $fails cases wrong"
fi
ok "capture calibration: green"
