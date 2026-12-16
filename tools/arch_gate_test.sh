#!/usr/bin/env bash
# Calibration for tools/arch_gate.sh: the checker must be ABLE to fail.
#
# A gate nobody has seen go red is a gate being trusted blind. This drives the checker
# with real Mach-O fixtures -- the architectures the repo declares (it must pass), an
# architecture it does not (it must fail), a UNIVERSAL binary carrying a slice that came
# back (it must fail, and it must name the slice), and a missing binary and an
# unreadable declaration (it must fail closed).
#
# The fixtures are built here rather than committed: a committed fat binary is a binary
# nobody can read in a diff, and this one has to be regenerated on the machine that runs
# the gate anyway (it needs a compiler and lipo).
#
# Every red is read by its MESSAGE, not only by its exit code: a gate that exits 1 for
# the wrong reason is not the gate under test.
set -euo pipefail

here="${BASH_SOURCE[0]%/*}"; [[ "$here" = /* ]] || here="$PWD/$here"
root="${here%/*}"
gate="$here/arch_gate.sh"
GOH="${GOH_DIR:-${GOH:-$HOME/.local/share/goh/root}}"
# bash >= 5, never Apple's 3.2 (goh lib/bash5.sh): re-execs under one, or dies naming the fix.
# shellcheck source=/dev/null
. "$GOH/lib/bash5.sh" || exit; goh_bash5 "$@"
# shellcheck source=/dev/null
. "$GOH/tui/lib.sh"

require_commands clang lipo

info "arch gate calibration: the checker must be able to fail"

declared=""
while IFS= read -r line; do
	[[ "$line" =~ ^[[:space:]]*ARCHS[[:space:]]*:[[:space:]]*(.*)$ ]] || continue
	declared="${BASH_REMATCH[1]//[\"\']/}"
	break
done <"$root/project.yml"

if [ -z "$declared" ]; then
	die "project.yml declares no ARCHS -- nothing to calibrate against"
fi

# The first declared architecture is the one the fixtures are built for.
supported="${declared%% *}"
case " $declared " in
*" x86_64 "*) unsupported="arm64" ;;
*) unsupported="x86_64" ;;
esac

step "declared: $declared  (supported fixture: $supported, unsupported: $unsupported)"

work="$(mktemp -d "${TMPDIR:-/tmp}/koffee-arch-gate.XXXXXX")"
trap 'rm -rf "$work"' EXIT

cat >"$work/fixture.c" <<'EOF'
/* A Mach-O with nothing in it: the gate reads architectures, not behaviour. */
int main(void) { return 0; }
EOF

clang -arch "$supported" -o "$work/supported" "$work/fixture.c"
clang -arch "$unsupported" -o "$work/unsupported" "$work/fixture.c"
lipo -create "$work/supported" "$work/unsupported" -output "$work/universal"

# A project file with no ARCHS at all: the declaration the gate cannot read.
printf 'name: Koffee\nsettings:\n  base:\n    PRODUCT_NAME: Koffee\n' >"$work/no-archs.yml"
printf 'a:\n  ARCHS: "arm64"\nb:\n  ARCHS: "arm64 x86_64"\n' >"$work/two-archs.yml"

failures=0

# Runs the gate and keeps its output; its exit code is the result.
run_gate() {
	bash "$gate" --project "$root/project.yml" "$@" >"$work/gate-output.txt" 2>&1
}

expect_pass() {
	local what="$1"
	shift
	if run_gate "$@"; then
		ok "$what -- the gate passed it, as it should"
	else
		err "$what -- the gate REFUSED something it should accept"
		sed 's/^/  /' "$work/gate-output.txt" >&2
		failures=$((failures + 1))
	fi
}

expect_fail() {
	local what="$1" must_mention="$2"
	shift 2
	if run_gate "$@"; then
		err "$what -- the gate PASSED something it must refuse"
		sed 's/^/  /' "$work/gate-output.txt" >&2
		failures=$((failures + 1))
		return
	fi
	if [ -n "$must_mention" ] && ! grep -q "$must_mention" "$work/gate-output.txt"; then
		err "$what -- the gate failed, but its message does not name '$must_mention'"
		sed 's/^/  /' "$work/gate-output.txt" >&2
		failures=$((failures + 1))
		return
	fi
	ok "$what -- the gate refused it, and said why"
}

expect_pass "a binary built for the declared architecture" --binary "$work/supported"
expect_fail "a binary built for an undeclared architecture" "$unsupported" --binary "$work/unsupported"
expect_fail "a universal binary with the slice that came back" "$unsupported" --binary "$work/universal"
expect_fail "a binary that is not there" "no binary" --binary "$work/not-built"

# Fail closed: a declaration the gate cannot read is red, never a pass. (The last --project wins.)
expect_fail "a project file with no ARCHS" "declares no ARCHS" --project "$work/no-archs.yml" --binary "$work/supported"
expect_fail "a project file that is not there" "no project file" --project "$work/not-there.yml" --binary "$work/supported"
expect_fail "a project file whose ARCHS lines disagree" "more than one way" --project "$work/two-archs.yml" --binary "$work/supported"

[ "$failures" -eq 0 ] || die "arch gate calibration: the gate is not trusted until every case holds; wrong: $failures"
ok "the arch gate is calibrated: it passes the declared set and refuses everything else"
