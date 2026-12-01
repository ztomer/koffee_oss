#!/usr/bin/env bash
# The release kit's own test (tools/ship_release.sh, .gatesrc GOH_SHIP_RELEASE, CIP.KOFFEEOSS).
#
# Each case drives the kit in a throwaway git repo (a repo is the subject here: the kit commits and
# tags) with every slow or machine-wide step behind its seam: the gate, goh's recorded verdict, the
# Release build and the launch are stubs, and /Applications is a directory of the case's own.
#
#   1. goh recorded the start commit green  -> the gate is NOT run; bump, build, install, tag
#   2. no recorded verdict                  -> the gate IS run, then the same release
#   3. the gate is red                      -> no bump commit, no tag
#   4. the installed app reports another version (a stale project built) -> no tag
#   5. a version that is not newer than project.yml's -> refused before anything is touched
#
#   tools/ship_release_test.sh
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
kit="$here/ship_release.sh"

work="$(mktemp -d "${TMPDIR:-/tmp}/koffee-ship-release-test.XXXXXX")"
trap 'rm -rf "$work"' EXIT

failures=0
fail() {
	printf 'FAIL: %s\n' "$*" >&2
	failures=$((failures + 1))
}

# A repo holding the kit and a project.yml at 0.2.0 build 2, like the real one.
make_repo() {
	local dir="$1"
	mkdir -p "$dir/tools"
	cp "$kit" "$dir/tools/ship_release.sh"
	cat >"$dir/project.yml" <<-'YML'
		name: Koffee
		settings:
		  base:
		    PRODUCT_NAME: Koffee
		    MARKETING_VERSION: "0.2.0"
		    CURRENT_PROJECT_VERSION: "2"
		    ARCHS: "arm64"
	YML
	printf '# Changelog\n\n## Unreleased\n\n- The release kit ships Koffee.\n\n## v0.2.0\n\n- Older.\n' >"$dir/CHANGELOG.md"
	git -C "$dir" init -q -b main
	git -C "$dir" -c user.name=t -c user.email=t@t add -A
	git -C "$dir" -c user.name=t -c user.email=t@t commit -q -m start
}

# The stub build: a Koffee.app whose Info.plist reports what project.yml says now, or (with
# STALE=1) the version the repo started at -- a project generated before the bump.
write_build_stub() {
	local dir="$1"
	cat >"$dir/build_stub.sh" <<-'SH'
		#!/usr/bin/env bash
		set -eu
		v="$(sed -n 's/^ *MARKETING_VERSION: *"\(.*\)"/\1/p' project.yml)"
		b="$(sed -n 's/^ *CURRENT_PROJECT_VERSION: *"\(.*\)"/\1/p' project.yml)"
		[ "${STALE:-0}" = 1 ] && { v=0.2.0; b=2; }
		app="$SHIP_RELEASE_APP"
		mkdir -p "$app/Contents/MacOS"
		: >"$app/Contents/MacOS/Koffee"
		plutil -create xml1 "$app/Contents/Info.plist"
		plutil -insert CFBundleShortVersionString -string "$v" "$app/Contents/Info.plist"
		plutil -insert CFBundleVersion -string "$b" "$app/Contents/Info.plist"
	SH
}

# run_kit CASE VERSION VERDICT GATE_RC [ENV...]: drive the kit in a fresh repo; prints its output.
run_kit() {
	local case_dir="$work/$1" version="$2" verdict="$3" gate_rc="$4"
	shift 4
	make_repo "$case_dir/repo"
	write_build_stub "$case_dir"
	mkdir -p "$case_dir/Applications"
	(
		cd "$case_dir/repo" || exit 1
		env GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t \
			SHIP_RELEASE_VERDICT_CMD="printf '%s' '$verdict'" \
			SHIP_RELEASE_GATE_CMD="touch '$case_dir/gate-ran'; exit $gate_rc" \
			SHIP_RELEASE_BUILD_CMD="bash '$case_dir/build_stub.sh'" \
			SHIP_RELEASE_APP="$case_dir/build/Koffee.app" \
			SHIP_RELEASE_APPLICATIONS="$case_dir/Applications" \
			SHIP_RELEASE_QUIT_CMD="touch '$case_dir/quit'" \
			SHIP_RELEASE_LAUNCH_CMD="touch '$case_dir/launched'" \
			"$@" bash tools/ship_release.sh "$version" 2>&1
	)
}

installed_version() {
	plutil -extract CFBundleShortVersionString raw "$1/Applications/Koffee.app/Contents/Info.plist" 2>/dev/null
}

if [ ! -f "$kit" ]; then
	fail "no release kit at $kit"
	printf '%d release-kit cases failed\n' "$failures" >&2
	exit 1
fi

# 1. recorded green: the gate is skipped, everything else happens.
out="$(run_kit verdict 0.3.0 "push gate green" 0)"
rc=$?
c="$work/verdict"
[ "$rc" = 0 ] || fail "case 1 (recorded verdict): kit exited $rc: $out"
[ -e "$c/gate-ran" ] && fail "case 1: the gate ran although goh recorded the start commit green"
git -C "$c/repo" rev-parse -q --verify refs/tags/v0.3.0 >/dev/null || fail "case 1: no v0.3.0 tag"
grep -q 'MARKETING_VERSION: "0.3.0"' "$c/repo/project.yml" || fail "case 1: project.yml not bumped to 0.3.0"
grep -q 'CURRENT_PROJECT_VERSION: "3"' "$c/repo/project.yml" || fail "case 1: build number not bumped to 3"
[ "$(installed_version "$c")" = 0.3.0 ] || fail "case 1: the installed app does not report 0.3.0"
[ -e "$c/launched" ] || fail "case 1: the installed app was never launched"
[ -e "$c/quit" ] || fail "case 1: the running app was not quit before its bundle was replaced"
grep -q '^## v0.3.0' "$c/repo/CHANGELOG.md" || fail "case 1: CHANGELOG.md has no v0.3.0 stanza"
[ "$(git -C "$c/repo" show --name-only --format= HEAD | sort | tr '\n' ' ')" = "CHANGELOG.md project.yml " ] \
	|| fail "case 1: the bump commit is not exactly CHANGELOG.md and project.yml"
[ -z "$(GIT_OPTIONAL_LOCKS=0 git -C "$c/repo" status --porcelain)" ] || fail "case 1: the kit left the tree dirty"

# 2. nothing recorded: the gate runs.
out="$(run_kit noverdict 0.2.1 "" 0)"
rc=$?
c="$work/noverdict"
[ "$rc" = 0 ] || fail "case 2 (no verdict): kit exited $rc: $out"
[ -e "$c/gate-ran" ] || fail "case 2: the gate was skipped with no recorded verdict"
git -C "$c/repo" rev-parse -q --verify refs/tags/v0.2.1 >/dev/null || fail "case 2: no v0.2.1 tag"

# 3. a red gate: nothing committed, nothing tagged.
out="$(run_kit redgate 0.2.1 "" 1)"
rc=$?
c="$work/redgate"
[ "$rc" != 0 ] || fail "case 3 (red gate): the kit passed"
[ "$(git -C "$c/repo" rev-list --count HEAD)" = 1 ] || fail "case 3: a commit was made after a red gate"
git -C "$c/repo" rev-parse -q --verify refs/tags/v0.2.1 >/dev/null && fail "case 3: tagged after a red gate"

# 4. the build reports another version: no tag, and the output says why.
out="$(run_kit stale 0.2.1 "push gate green" 0 STALE=1)"
rc=$?
c="$work/stale"
[ "$rc" != 0 ] || fail "case 4 (stale build): the kit passed"
git -C "$c/repo" rev-parse -q --verify refs/tags/v0.2.1 >/dev/null && fail "case 4: tagged a build reporting 0.2.0"
grep -q 'reports 0.2.0' <<<"$out" || fail "case 4: the refusal does not name the version the app reports: $out"

# 5. not newer: refused before anything is touched.
out="$(run_kit older 0.2.0 "push gate green" 0)"
rc=$?
c="$work/older"
[ "$rc" != 0 ] || fail "case 5 (not newer): the kit passed"
[ "$(git -C "$c/repo" rev-list --count HEAD)" = 1 ] || fail "case 5: a commit was made for a version that is not newer"
[ -e "$c/Applications/Koffee.app" ] && fail "case 5: installed for a version that is not newer"

if [ "$failures" -gt 0 ]; then
	printf '%d release-kit checks failed\n' "$failures" >&2
	exit 1
fi
printf 'release kit: 5 cases green (verdict reuse, gate run, red gate, stale build, not newer)\n'
