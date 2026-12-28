#!/usr/bin/env bash
# ship_release.sh -- the release kit `goh ship` drives (.gatesrc GOH_SHIP_RELEASE, CIP.KOFFEEOSS).
#
#   tools/ship_release.sh 0.3.0
#
# The ROADMAP's release path as one command, so a release is a `goh ship`, not a hand ritual:
#
#   1. refuse a version that is not newer than project.yml's MARKETING_VERSION, a dirty tree, or a
#      tag that already exists -- before anything is touched;
#   2. the full gate, UNLESS goh recorded the start commit green (`goh ship verdict`): under
#      `goh ship` the push step has just gated this exact tree, and the bump below changes only
#      the two version lines. Re-running it learned nothing and was half the release's time. A
#      bare run, or one goh has no record for, runs the gate;
#   3. cut CHANGELOG.md's Unreleased into the version's stanza, bump MARKETING_VERSION and
#      CURRENT_PROJECT_VERSION (the ONE version source), and commit both as one;
#   4. ONE Release build, through tools/arch_gate.sh, so the binary installed is the binary whose
#      architectures were checked (the hand path built Release twice: once in the gate's arch
#      check, once to install);
#   5. replace /Applications/Koffee.app, prove it reports the new version and build, launch it;
#   6. tag LAST (`git tag -a vX.Y.Z`); goh ship then pushes HEAD and the tag.
#
# A failure after step 3 leaves an unpushed commit and no tag; goh ship's undo takes the commit
# back (lib/ship_undo.py). The installed app may then be the new build: the error says so.
#
# Seams for tools/ship_release_test.sh (each defaults to the real step; nothing else sets them):
# SHIP_RELEASE_GATE_CMD, SHIP_RELEASE_VERDICT_CMD, SHIP_RELEASE_BUILD_CMD, SHIP_RELEASE_APP (the
# built bundle), SHIP_RELEASE_APPLICATIONS (where it is installed), SHIP_RELEASE_QUIT_CMD,
# SHIP_RELEASE_LAUNCH_CMD.
set -uo pipefail

here="${BASH_SOURCE[0]%/*}"; [[ "$here" = /* ]] || here="$PWD/$here"
ROOT="${here%/*}"
GOH="${GOH_DIR:-${GOH:-$HOME/.local/share/goh/root}}"
# bash >= 5, never Apple's 3.2 (goh lib/bash5.sh): re-execs under one, or dies naming the fix.
# shellcheck source=/dev/null
. "$GOH/lib/bash5.sh" || exit; goh_bash5 "$@"
# shellcheck source=/dev/null
. "$GOH/tui/lib.sh"
cd "$ROOT" || exit 1

VERSION="${1:-}"
VERSION="${VERSION#v}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "usage: tools/ship_release.sh X.Y.Z (got '${1:-}')"

START_SHA="$(git rev-parse HEAD)" || die "not a git checkout: $ROOT"
GATE_CMD="${SHIP_RELEASE_GATE_CMD:-bash tools/gate.sh --full}"
VERDICT_CMD="${SHIP_RELEASE_VERDICT_CMD:-\"\$GOH/bin/goh\" ship verdict --sha $START_SHA --repo \"\$PWD\"}"
BUILD_CMD="${SHIP_RELEASE_BUILD_CMD:-xcodegen generate --quiet && bash tools/arch_gate.sh}"
APP="${SHIP_RELEASE_APP:-$ROOT/.build/arch-gate/Build/Products/Release/Koffee.app}"
APPLICATIONS="${SHIP_RELEASE_APPLICATIONS:-/Applications}"
LAUNCH_CMD="${SHIP_RELEASE_LAUNCH_CMD:-open -g \"\$INSTALLED\"}"
QUIT_CMD="${SHIP_RELEASE_QUIT_CMD:-pkill -x Koffee}"
export SHIP_RELEASE_APP="$APP" GOH

# yml_value KEY NAME: sets NAME to the first `KEY: "value"` line's value in project.yml, or to nothing.
yml_value() {
    local line
    printf -v "$2" ''
    while IFS= read -r line; do
        [[ "$line" =~ ^\ *$1:\ *\"(.*)\" ]] || continue
        printf -v "$2" '%s' "${BASH_REMATCH[1]}"
        return
    done <project.yml
}

# ------------------------------------------------------------------ 1. refusals
section "release v$VERSION"
yml_value MARKETING_VERSION CURRENT
yml_value CURRENT_PROJECT_VERSION BUILD
[ -n "$CURRENT" ] && [[ "$BUILD" =~ ^[0-9]+$ ]] || die "project.yml has no readable MARKETING_VERSION/CURRENT_PROJECT_VERSION"
newest="$(printf '%s\n%s\n' "$CURRENT" "$VERSION" | sort -t. -k1,1n -k2,2n -k3,3n | tail -n 1)"
{ [ "$newest" = "$VERSION" ] && [ "$VERSION" != "$CURRENT" ]; } \
    || die "v$VERSION is not newer than project.yml's $CURRENT"
[ -z "$(GIT_OPTIONAL_LOCKS=0 git status --porcelain)" ] || die "the tree is dirty; a release names a commit, not a working tree"
! git rev-parse -q --verify "refs/tags/v$VERSION" >/dev/null || die "tag v$VERSION already exists"
NEXT_BUILD=$((BUILD + 1))

# ---------------------------------------------------------------------- 2. gate
GATED_BY="$(bash -c "$VERDICT_CMD" </dev/null 2>/dev/null || true)"
if [ -n "$GATED_BY" ]; then
    ok "goh recorded ${START_SHA:0:9} green ($GATED_BY); the gate is not run again"
else
    info "no recorded verdict for ${START_SHA:0:9}: tools/gate.sh --full"
    bash -c "$GATE_CMD" || die "the gate is red: nothing bumped, nothing tagged"
fi

# ---------------------------------------------------------------------- 3. bump
# CHANGELOG.md's Unreleased becomes this version's stanza in the bump commit (.gatesrc
# GOH_SHIP_CHANGELOG=cut: goh ship asked changelog_cut's `ready` before its push).
if [ -f CHANGELOG.md ]; then
    "${GOH_PY:-python3}" "$GOH/tools/release-kit/changelog_cut.py" cut --version "$VERSION" \
        --file CHANGELOG.md ${GOH_SHIP_SUMMARY:+--title "$GOH_SHIP_SUMMARY"} \
        || { git checkout -- CHANGELOG.md; die "CHANGELOG.md could not be cut for v$VERSION"; }
fi
sed -i '' -e "s/^\\( *MARKETING_VERSION: *\\)\"$CURRENT\"/\\1\"$VERSION\"/" \
    -e "s/^\\( *CURRENT_PROJECT_VERSION: *\\)\"$BUILD\"/\\1\"$NEXT_BUILD\"/" project.yml
now_version="" now_build=""
yml_value MARKETING_VERSION now_version
yml_value CURRENT_PROJECT_VERSION now_build
[ "$now_version" = "$VERSION" ] && [ "$now_build" = "$NEXT_BUILD" ] \
    || { git checkout -- project.yml CHANGELOG.md 2>/dev/null; die "the bump did not take in project.yml"; }
released=(project.yml)
[ ! -f CHANGELOG.md ] || released+=(CHANGELOG.md)
if ! git add -- "${released[@]}" || ! git commit -q -m "Release v$VERSION: build $NEXT_BUILD"; then
    die "the bump commit failed"
fi
ok "bumped $CURRENT (build $BUILD) -> $VERSION (build $NEXT_BUILD)"

# ------------------------------------------------------------- 4. Release build
info "one Release build, its architectures checked (tools/arch_gate.sh)"
bash -c "$BUILD_CMD" || die "the Release build failed: no install, no tag (the bump commit is unpushed)"
[ -d "$APP" ] || die "the build left no app at $APP"

# ------------------------------------------------------------------- 5. install
INSTALLED="$APPLICATIONS/Koffee.app"
export INSTALLED
bash -c "$QUIT_CMD" 2>/dev/null || true   # the running app, if any, before its bundle is replaced
rm -rf "$INSTALLED"
ditto "$APP" "$INSTALLED" || die "could not install $INSTALLED"
plist="$INSTALLED/Contents/Info.plist"
got="$(plutil -extract CFBundleShortVersionString raw "$plist" 2>/dev/null || true)"
got_build="$(plutil -extract CFBundleVersion raw "$plist" 2>/dev/null || true)"
[ "$got" = "$VERSION" ] && [ "$got_build" = "$NEXT_BUILD" ] \
    || die "$INSTALLED reports $got (build $got_build), not $VERSION (build $NEXT_BUILD): no tag; the installed app is that build"
bash -c "$LAUNCH_CMD" || die "$INSTALLED did not launch: no tag"
ok "$INSTALLED reports $VERSION (build $NEXT_BUILD) and launched"

# ----------------------------------------------------------------------- 6. tag
notes="Koffee v$VERSION (build $NEXT_BUILD)${GOH_SHIP_SUMMARY:+

$GOH_SHIP_SUMMARY}"
git tag -a "v$VERSION" -m "$notes" || die "tagging v$VERSION failed"
ok "tagged v$VERSION; .gatesrc GOH_SHIP_RELEASE pushes main and the tag"
