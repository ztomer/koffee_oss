#!/usr/bin/env bash
# The app's tests. Needs Xcode and xcodegen (brew install xcodegen), and nothing else, so it stays
# safe under Apple's bash 3.2; where the house lib is present its guard moves it to bash >= 5.
#
#   ./test.sh                                           # all of them
#   ./test.sh -only-testing:KoffeeTests/DoseStoreTests  # any xcodebuild argument
set -euo pipefail
goh="${GOH_DIR:-${GOH:-$HOME/.local/share/goh/root}}"
if [ -f "$goh/lib/bash5.sh" ]; then
	# shellcheck source=/dev/null
	. "$goh/lib/bash5.sh" || exit
	goh_bash5 "$@"
fi
case "$0" in */*) cd "${0%/*}" ;; esac

xcodegen generate --quiet
xcodebuild test -quiet -project Koffee.xcodeproj -scheme KoffeeTests -destination 'platform=macOS' "$@"
echo "Koffee's tests passed"
