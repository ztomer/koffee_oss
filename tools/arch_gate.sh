#!/usr/bin/env bash
# The architectures the app SHIPS are checked against the ones the repo DECLARES.
#
# The defect this closes: the Release build was arm64-only because project.yml said
# `ARCHS: "arm64"`, and nothing failed if an x86_64 slice came back. A setting that is
# only a setting is a convention. The house rule (target-platform-policy) is that an
# unsupported architecture is a HARD FAILURE -- never a warning that builds anyway and
# ships a binary nobody has run.
#
# The supported set is read from ONE declared source: project.yml's ARCHS. A second copy
# of it inside this script would be a second policy, and a policy that can disagree with
# the build is not a policy.
#
#   tools/arch_gate.sh                # build Release, then check the product
#   tools/arch_gate.sh --binary PATH  # check a binary that already exists -- the seam the
#                                     # calibration (tools/arch_gate_test.sh) drives
#   tools/arch_gate.sh --project PATH # read the declared set from another project file
#
# Fails closed: no binary, no declared ARCHS, an unreadable project file -- red, never a
# pass because the checker could not read its subject.
set -euo pipefail

here="${BASH_SOURCE[0]%/*}"; [[ "$here" = /* ]] || here="$PWD/$here"
root="${here%/*}"
GOH="${GOH_DIR:-${GOH:-$HOME/.local/share/goh/root}}"
# bash >= 5, never Apple's 3.2 (goh lib/bash5.sh): re-execs under one, or dies naming the fix.
# shellcheck source=/dev/null
. "$GOH/lib/bash5.sh" || exit; goh_bash5 "$@"
# shellcheck source=/dev/null
. "$GOH/tui/lib.sh"

binary=""
project="$root/project.yml"
derived="$root/.build/arch-gate"

while [ $# -gt 0 ]; do
	case "$1" in
	--binary)
		[ $# -ge 2 ] || { err "--binary needs a path"; exit 2; }
		binary="$2"
		shift 2
		;;
	--project)
		[ $# -ge 2 ] || { err "--project needs a path"; exit 2; }
		project="$2"
		shift 2
		;;
	-h | --help)
		printf 'usage: tools/arch_gate.sh [--binary PATH] [--project PATH]\n'
		exit 0
		;;
	*)
		err "unknown argument '$1' (accepted: --binary PATH, --project PATH)"
		exit 2
		;;
	esac
done

info "arch gate: the shipped architectures against the declared ones"

# The DECLARED supported set: project.yml's ARCHS. Every ARCHS line in the file must agree: two that
# do not are an ambiguous declaration, and that is red rather than a guess.
[ -f "$project" ] || die "no project file at $project"
declared=""
while IFS= read -r line; do
	[[ "$line" =~ ^[[:space:]]*ARCHS[[:space:]]*:(.*)$ ]] || continue
	read -ra archs <<<"${BASH_REMATCH[1]//[\"\']/}"
	[ "${#archs[@]}" -gt 0 ] || continue
	[ -z "$declared" ] || [ "$declared" = "${archs[*]}" ] \
		|| die "$project declares ARCHS more than one way: '$declared' and '${archs[*]}'"
	declared="${archs[*]}"
done <"$project"
[ -n "$declared" ] || die "$project declares no ARCHS -- there is no supported set to check against"
step "declared (ARCHS in $project): $declared"

if [ -n "$binary" ]; then
	targets=("$binary")
else
	command -v xcodegen >/dev/null || {
		die "arch gate: xcodegen not found: the gate builds the project it checks (brew install xcodegen)" 2
	}
	if [ ! -d "$root/Koffee.xcodeproj" ]; then
		step "generating Koffee.xcodeproj from project.yml"
		xcodegen generate --quiet --spec "$project"
	fi
	log="$derived/arch-gate-build.log"
	mkdir -p "$derived"
	step "building Release (the configuration that ships)"
	if ! xcodebuild -project "$root/Koffee.xcodeproj" -scheme Koffee -configuration Release \
		-derivedDataPath "$derived" build >"$log" 2>&1; then
		err "the Release build failed; the tail of $log:"
		tail -n 20 "$log" >&2
		die "there is no binary to check the architectures of"
	fi
	bundle="$derived/Build/Products/Release/Koffee.app"
	# Every Mach-O the app ships: the executable, plus anything embedded in the bundle. A dynamic
	# framework with its own slice is shipped code too.
	shopt -s nullglob
	targets=("$bundle/Contents/MacOS/Koffee" "$bundle"/Contents/Frameworks/*/Contents/MacOS/*)
fi

# The architectures actually IN each binary. lipo is the reader that knows about fat files; `file`
# would only ever see the outer header.
failures=0
for target in "${targets[@]}"; do
	name="${target##*/}"
	if [ ! -f "$target" ]; then
		err "no binary at $target"
		failures=$((failures + 1))
		continue
	fi
	if ! built="$(lipo -archs "$target" 2>/dev/null)" || [ -z "${built// /}" ]; then
		err "lipo cannot read the architectures of $target"
		failures=$((failures + 1))
		continue
	fi
	read -ra archs <<<"$built"
	step "$name: ${archs[*]}"
	# Any architecture the repo does not declare is a hard failure -- not a warning that
	# builds anyway. The unsupported slice is the thing that shipped before.
	unsupported=()
	for arch in "${archs[@]}"; do
		[[ " $declared " == *" $arch "* ]] || unsupported+=("$arch")
	done
	if [ "${#unsupported[@]}" -gt 0 ]; then
		err "$name ships what this repo does not declare: ${unsupported[*]} (declared: $declared; built: ${archs[*]})"
		failures=$((failures + 1))
	fi
done

[ "$failures" -eq 0 ] || die "arch gate: macOS here is $declared only; shipped binaries refused: $failures"
ok "every shipped binary is $declared -- the declared set, and nothing else"
