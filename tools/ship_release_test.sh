#!/usr/bin/env bash
# The release kit's own test (tools/ship_release.sh, .gatesrc GOH_SHIP_RELEASE, CIP.KOFFEEOSS).
#
# The cases drive the kit one after another in ONE throwaway git repo (a repo is the subject here:
# the kit commits and tags), the refusals first, with every slow or machine-wide step behind its
# seam: the gate, goh's recorded verdict, the Release build and the launch are stubs, and
# /Applications is a directory of the test's own.
#
#   1. a version that is not newer than project.yml's -> refused before anything is touched
#   2. the gate is red                      -> no bump commit, no tag
#   3. goh recorded the start commit green  -> the gate is NOT run; bump, build, install, tag
#   4. no recorded verdict                  -> the gate IS run, then the same release
#   5. the installed app reports another version (a stale project built) -> no tag
#   6. the tree holds an uncommitted file   -> refused before anything is touched
#   7. the Release build fails              -> nothing installed, no tag
#   8. the installed app does not launch    -> no tag
#
#   tools/ship_release_test.sh
set -uo pipefail

here="${BASH_SOURCE[0]%/*}"; [[ "$here" = /* ]] || here="$PWD/$here"
kit="$here/ship_release.sh"
GOH="${GOH_DIR:-${GOH:-$HOME/.local/share/goh/root}}"
# bash >= 5, never Apple's 3.2 (goh lib/bash5.sh): re-execs under one, or dies naming the fix.
# shellcheck source=/dev/null
. "$GOH/lib/bash5.sh" || exit; goh_bash5 "$@"
# shellcheck source=/dev/null
. "$GOH/tui/lib.sh"

work="$(mktemp -d "${TMPDIR:-/tmp}/koffee-ship-release-test.XXXXXX")"
trap 'rm -rf "$work"' EXIT

failures=0
fail() {
	err "$*"
	failures=$((failures + 1))
}
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t

# A repo holding the kit and a project.yml at 0.2.0 build 2, like the real one.
repo="$work/repo" apps="$work/Applications"
mkdir -p "$repo/tools" "$apps"
cp "$kit" "$repo/tools/ship_release.sh"  # with its mode: goh ship starts it as a program
cat >"$repo/project.yml" <<'YML'
name: Koffee
settings:
  base:
    PRODUCT_NAME: Koffee
    MARKETING_VERSION: "0.2.0"
    CURRENT_PROJECT_VERSION: "2"
    ARCHS: "arm64"
YML
printf '# Changelog\n\n## Unreleased\n\n- The release kit ships Koffee.\n\n## v0.2.0\n\n- Older.\n' >"$repo/CHANGELOG.md"
git -C "$repo" init -q -b main
git -C "$repo" add -A
git -C "$repo" commit -q -m start

# The stub build: a Koffee.app whose Info.plist reports what project.yml says now, or (with
# STALE=1) the version the repo started at -- a project generated before the bump.
cat >"$work/build_stub.sh" <<'SH'
yml="$(<project.yml)"
v="${yml#*MARKETING_VERSION: \"}" b="${yml#*CURRENT_PROJECT_VERSION: \"}"
v="${v%%\"*}" b="${b%%\"*}"
[ "${STALE:-0}" = 1 ] && v=0.2.0
mkdir -p "$SHIP_RELEASE_APP/Contents/MacOS"
: >"$SHIP_RELEASE_APP/Contents/MacOS/Koffee"
cat >"$SHIP_RELEASE_APP/Contents/Info.plist" <<XML
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleShortVersionString</key><string>$v</string>
<key>CFBundleVersion</key><string>$b</string>
</dict></plist>
XML
SH

# run_kit VERSION VERDICT GATE_RC [ENV...]: one release attempt; sets $out and $rc.
run_kit() {
	local version="$1" verdict="$2" gate_rc="$3"
	shift 3
	rm -rf "$work/gate-ran" "$work/quit" "$work/launched"
	rc=0
	out="$(cd "$repo" && env \
		SHIP_RELEASE_VERDICT_CMD="printf '%s' '$verdict'" \
		SHIP_RELEASE_GATE_CMD=": >'$work/gate-ran'; exit $gate_rc" \
		SHIP_RELEASE_BUILD_CMD="bash '$work/build_stub.sh'" \
		SHIP_RELEASE_APP="$work/build/Koffee.app" \
		SHIP_RELEASE_APPLICATIONS="$apps" \
		SHIP_RELEASE_QUIT_CMD=": >'$work/quit'" \
		SHIP_RELEASE_LAUNCH_CMD=": >'$work/launched'" \
		"$@" tools/ship_release.sh "$version" 2>&1)" || rc=$?
}
# add_entry TEXT: the next release has something to say (the kit refuses an empty Unreleased).
add_entry() {
	local log
	log="$(<"$repo/CHANGELOG.md")"
	printf '%s\n' "${log/$'\n## '/$'\n## Unreleased\n\n- '"$1"$'\n\n## '}" >"$repo/CHANGELOG.md"
	git -C "$repo" commit -qam entry
}
untouched() {
	[ "$(git -C "$repo" log --format=%s)" = start ] || fail "$1: a commit was made"
	[ -z "$(git -C "$repo" tag)" ] || fail "$1: a tag was made"
	[ ! -e "$apps/Koffee.app" ] || fail "$1: the app was installed"
}

run_kit 0.2.0 "push gate green" 0
[ "$rc" != 0 ] || fail "case 1 (not newer): the kit passed"
[[ "$out" == *"not newer than"* ]] || fail "case 1: refused without saying why: $out"
untouched "case 1 (not newer)"

run_kit 0.2.1 "" 1
[ "$rc" != 0 ] || fail "case 2 (red gate): the kit passed"
[ -e "$work/gate-ran" ] || fail "case 2: refused before the gate ran: $out"
untouched "case 2 (red gate)"

: >"$repo/not-committed"
run_kit 0.2.1 "push gate green" 0
[[ "$rc" != 0 && "$out" == *"the tree is dirty"* ]] || fail "case 6 (dirty tree): not refused for it (exit $rc): $out"
untouched "case 6 (dirty tree)"
rm "$repo/not-committed"

run_kit 0.3.0 "push gate green" 0
[ "$rc" = 0 ] || fail "case 3 (recorded verdict): kit exited $rc: $out"
[ ! -e "$work/gate-ran" ] || fail "case 3: the gate ran although goh recorded the start commit green"
grep -q 'MARKETING_VERSION: "0.3.0"' "$repo/project.yml" || fail "case 3: project.yml not bumped to 0.3.0"
grep -q 'CURRENT_PROJECT_VERSION: "3"' "$repo/project.yml" || fail "case 3: build number not bumped to 3"
grep -q '<string>0.3.0</string>' "$apps/Koffee.app/Contents/Info.plist" || fail "case 3: the installed app does not report 0.3.0"
[ -e "$work/launched" ] || fail "case 3: the installed app was never launched"
[ -e "$work/quit" ] || fail "case 3: the running app was not quit before its bundle was replaced"
grep -q '^## v0.3.0' "$repo/CHANGELOG.md" || fail "case 3: CHANGELOG.md has no v0.3.0 stanza"
[ "$(git -C "$repo" show --name-only --format= HEAD)" = $'CHANGELOG.md\nproject.yml' ] \
	|| fail "case 3: the bump commit is not exactly CHANGELOG.md and project.yml"
[ -z "$(GIT_OPTIONAL_LOCKS=0 git -C "$repo" status --porcelain)" ] || fail "case 3: the kit left the tree dirty"

add_entry 'A second change.'
run_kit 0.3.1 "" 0
[ "$rc" = 0 ] || fail "case 4 (no verdict): kit exited $rc: $out"
[ -e "$work/gate-ran" ] || fail "case 4: the gate was skipped with no recorded verdict"

add_entry 'A third change.'
run_kit 0.3.2 "push gate green" 0 STALE=1
[ "$rc" != 0 ] || fail "case 5 (stale build): the kit passed"
[[ "$out" == *"reports 0.2.0"* ]] || fail "case 5: the refusal does not name the version the app reports: $out"

add_entry 'A fourth change.'
rm -rf "$apps/Koffee.app"
run_kit 0.3.3 "push gate green" 0 SHIP_RELEASE_BUILD_CMD=false
[[ "$rc" != 0 && "$out" == *"the Release build failed"* ]] || fail "case 7 (failed build): not refused for it (exit $rc): $out"
[ ! -e "$apps/Koffee.app" ] || fail "case 7: an app was installed although the build failed"

add_entry 'A fifth change.'
run_kit 0.3.4 "push gate green" 0 SHIP_RELEASE_LAUNCH_CMD=false
[[ "$rc" != 0 && "$out" == *"did not launch"* ]] || fail "case 8 (no launch): not refused for it (exit $rc): $out"
[ "$(git -C "$repo" tag)" = $'v0.3.0\nv0.3.1' ] || fail "the tags are not exactly the two releases: $(git -C "$repo" tag)"

[ "$failures" -eq 0 ] || die "release kit: $failures failed"
ok "release kit: 8 cases green (not newer, red gate, verdict reuse, gate run, stale build, dirty tree, failed build, no launch)"
