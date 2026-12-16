#!/usr/bin/env bash
# No bare print in the app target.
#
# The app already writes a labelled, timestamped log through debugLog()
# (Koffee/App/main.swift -> /tmp/koffee.log), and every caller in Koffee/ that
# wanted a trace used it. Six sites did not: the beverage loader, the database
# opener, and all four NotificationManager failure paths. So a cutoff reminder
# that failed to schedule said so on stdout, into whatever happened to be
# attached, and left nothing in the log a user could send. That is the defect:
# not the call, but that the failure was invisible where the rest of the app
# is legible.
#
# Deliberately a plain grep over Koffee/**/*.swift, comments included. The
# alternative -- strip comments first -- is friendlier and would let a comment
# quote the call it is discussing without consequence. Here a comment that
# mentions it goes red instead: mildly annoying, and the safe direction to fail
# in, because this check's whole job is to notice a print that came back.
set -uo pipefail
here="${BASH_SOURCE[0]%/*}"; [[ "$here" = /* ]] || here="$PWD/$here"
root="${here%/*}"
GOH="${GOH_DIR:-${GOH:-$HOME/.local/share/goh/root}}"
# bash >= 5, never Apple's 3.2 (goh lib/bash5.sh): re-execs under one, or dies naming the fix.
# shellcheck source=/dev/null
. "$GOH/lib/bash5.sh" || exit; goh_bash5 "$@"
# shellcheck source=/dev/null
. "$GOH/tui/lib.sh"

[ -d "$root/Koffee" ] || die "no app sources at $root/Koffee: nothing was checked"
if hits="$(grep -rn 'print(' "$root/Koffee" --include='*.swift')"; then
    err "a bare print in the app target -- route it through debugLog()"
    printf '  %s\n' "${hits//$'\n'/$'\n'  }" >&2
    exit 1
fi
ok "no bare print in Koffee/ -- every trace goes through debugLog()"
