# Changelog

Koffee's release notes live in the annotated git tags (`v0.1.0`, `v0.2.0`); this file is the
running list, newest first, so a reader does not have to read a tag's prose to learn what a
commit changed.

## Unreleased

## v0.3.0 -- Reminders arrive, a planned coffee counts only once you drink it, and the window has a background

**The window has a background.** It was clear, so your wallpaper stood behind the words. It is the system's own
window background now, light or dark, and the cards on it are solid, so neither the wallpaper nor the coffee in
the tank gets under a sentence. Coloured words are darker in light and lighter in dark, enough to be read.
The bedtime figure has a sign for its state, moon, eye or warning, wherever it stands.

**The window stops shrinking while you can still read it.** It could be made so narrow that the tolerance alert
was an empty yellow column and the chart's hours lay over each other. It now stops at 1130 points wide and 500
high under the toolbar. The banner has the whole row beside the two tiles and its sentences are never
cut, the chart writes fewer hours when it is narrow, and its legend goes to a second row before it breaks a word.

**A planned coffee you did not drink is not in you.** From its planned minute on it counted as drunk, up to
95 mg in the level and about 10 mg at bedtime, and after midnight it still did. It now counts nowhere once
its time has passed, until you tick it; it stays in the plan, so you still can. The toolbar's "Planned" leaves
it out too.

**The chart tells planned from drunk.** The solid line is what you drank. A coffee still to come lifts a
dotted one off it, named "If you take the planned coffee". The ring in the corner now says it is today's total.

**Reminders arrive.** The two switches in Notifications asked macOS for permission and scheduled nothing.
"Enable Reminders" now gives one notification at your caffeine cutoff, every day, and one at each planned
cup; "Tolerance Alerts" gives one when you have had caffeine four days in a row, once for each run of days.
They move when your bedtime, your plan or the day's biggest dose does, and go when you turn the switch off.
Tomorrow's cup is booked today, so its reminder comes with Koffee closed or the Mac asleep overnight.
Koffee asks macOS for permission when it opens with a switch on. If you refuse, each switch says that nothing
is arriving, with a button to the right page of System Settings.

**The SCHEDULED list is what is scheduled.** It shows the cutoff as well as the cups, soonest first, and drops
a cup whose time has passed. What comes tomorrow says so. The morning greeting, which no switch offered, is gone.

**The focus window follows your metabolism.** It was drawn for a medium one whatever you had set, so a slow
metabolism's window closed too early and a fast one's too late.

**A long run of caffeine days is counted in full.** The count stopped at 30.

**The level is right for the time it is.** The menu bar, the toolbar and the tank were worked out only when
you logged something, so a morning's level stayed up all day and yesterday's figures stayed after midnight.
They now fall with the clock, and are right as soon as the Mac wakes. Koffee looks again when the number
shown is due to change, once every few minutes after a coffee, and not before.

**In bed after midnight?** Tomorrow's planned cup no longer counts in tonight's figures, and your bedtime
holds its hour on the day the clocks go forward.

**Midnight no longer clears your caffeine.** A cup at 23:00 was gone from the level at 00:00. Every cup still
in you counts now, in the level, the chart and the bedtime projection; only today's total starts over. A cup
at your wake time counts at bedtime as well, about 10 mg of a 95 mg one.

**An open Koffee starts a new day by itself.** The day's plan and tonight's bedtime used to wait for the
next launch.

**The toolbar shows the level now, not the day's total**, the same figure as the tank, the menu bar and the
chart. The chart's own figure could be up to half an hour ahead of them.

**A cup tapped across midnight is one cup.** Approving a planned cup before midnight and again after it
failed, and skipping it after midnight left its dose in the log. The dose now belongs to the cup, whatever
day the second tap falls on.

**A skipped cup stays skipped.** Koffee rebuilds the day's plan each time it opens, and used to put a cup
you had skipped back in it. The plan also follows a change to your stack at once, not at the next change.

**The level follows your settings and your plan.** The caffeine level in the menu bar and the toolbar was
worked out again only when a dose was logged; it now also moves when you change your metabolism or skip a
planned cup.

**The test suite is about half its size.** 266 tests became 126 and hold more: tests that compared a
constant with itself are gone, and the plan, the dose log and the liquid each have one file that says what
they hold. A test run leaves no database file behind. Code that only tests called is gone too.

**A smaller app.** Two packages Koffee linked and never used (AppAuth and KeychainAccess) are gone, with
about 1,200 lines of views, constants and settings files nothing reached.

**`./test.sh` is all a newcomer needs.** It makes the project and runs every test, with Xcode and XcodeGen
only. The README, the contributing guide and the architecture notes describe the tree as it is; the old
`scripts/` folder, which nothing used, is gone.

**Test runs and renders no longer write to the app's log.** Every test and every offscreen render
used to add lines to `/tmp/koffee.log`, the file Koffee itself logs to. They write nothing there now;
the app still logs to it as before.

**The UI has an offscreen capture the push judges.** `tools/capture_ui.sh`, declared as
`GOH_CAPTURE` in `.gatesrc`, builds the app and draws every `RenderHarness` surface (dashboard,
notifications, menu bar) from a fixture into a PNG, never onto the screen; goh's pre-push check
then reads each for a real page. `tools/capture_ui_test.sh` proves it can fail (KO.CAPTUREDECL).

**The plan is pruned to what is open.** `ROADMAP.md` is the one forward-looking
file, and the closed rows (Phase 0b's K1-K5, Phase 0c's L1-L2, Phase 0d's
L3-L5, Phase 1's G1-G7, Phase 2's P1) have left it. What each was, and why it
was right, is in `git log` and in the version of the plan before the prune
(`git show 0b835c9:ROADMAP.md`); the commits that shipped them are named in
the 2026-11-08 rework commit's body, so nothing is lost and no closed item reads as work
that is still to do.

- What is left: **P3** (tolerance, parked until a user-facing reason exists)
  and nothing else. P2 (quick-log) landed in `5d29818` as a menu bar popover;
  the house rows 7.4 and 3.3 need nothing from this repo (7.4 became a
  structural step in every repo, OW.29, 2026-10-31). The plan was reworked
  again on 2026-11-08: finished rows, state blocks and the consolidation
  narrative left it, and the open item carries a "Done when:" clause.

What a user sees: nothing. What a reader sees: a plan that says what is open
and who can move it.

**The greyscale check has a harness.** "Greyscale single-channel check on every new visual
distinction" was a standing rule with nothing behind it: the check ran in nobody's head, so a
distinction that failed in greyscale passed the gate silently. It is now one command, wired into
the pre-push gate, and it fails with the reason.

- The states are DISCOVERED in the sources — an if/else chain, a switch, a ternary chain — not
  read from a list. A hand-kept list goes stale, and a stale list is a gate that checks the wrong
  thing; a distinction added tomorrow is found tomorrow.
- The colours are MEASURED through AppKit in the light and the dark appearance, and turned into
  the greyscale the reader actually sees (CIE L*). A table of remembered RGB values is a table that
  rots, and a check built on a rotted table cannot fail.
- The rule: a distinction carried by colour alone — no word, no symbol, no shape, and no other
  group in the same file that already tells the states apart — whose colours are closer than
  10 L* apart is refused, named by file, by the two states, by their colours and by the gap.
- `tools/greyscale_gate_test.sh` is the calibration: it plants a distinction that fails in
  greyscale (the chart's over-limit figure repainted orange, which is the same shade as green)
  and reads the verdict by its MESSAGE, not only by its exit code.
- The checker's first run refused `colorForCompound(_:)` — thirteen compounds, thirteen colours,
  no name beside them, and no caller left. It is deleted.

What a user sees: nothing. What a push sees: a tree whose new visual distinction rides on hue
alone is refused.

Re-check on your own setup: `tools/greyscale_gate.sh` prints the distinctions it found and the
closest pair it judged; `tools/greyscale_gate_test.sh` proves the check can still fail.

**The dashboard is split along its seams.** `DashboardView.swift` was 483 lines against a
500-line cap, so the next addition there would have tripped the gate the plan set on purpose. The
cap is a ceiling to force a split, not a number to raise, so the file is split instead.

- `DashboardOracleBanner.swift` — the banner, a view that takes what it shows and derives
  nothing.
- `DashboardCopy.swift` — the oracle's sentences, as pure functions.
- `DashboardWidgets.swift` — the stat tiles.
- `DashboardBubbles.swift` — the bubble layout helpers.

What a user sees: nothing. The dashboard draws the same pixels; 236 tests and the full gate are
green. `DashboardView.swift` is 271 lines, with room to work.

Re-check on your own setup: nothing to re-check — this is a move, and the gate is the proof.

**The shipped architectures are gated.** The Release build was arm64-only because `project.yml`
said `ARCHS: "arm64"`, and nothing failed if an x86_64 slice came back — a setting that is only
a setting is a convention, and the house rule (target-platform-policy) is that an unsupported
architecture is a HARD FAILURE, never a warning that builds anyway.

- `tools/arch_gate.sh` reads the supported set from ONE declared source (`project.yml`'s
  `ARCHS`), builds Release, reads the shipped Mach-O with `lipo -archs`, and fails if any
  architecture outside the declared set is in the binary — an embedded framework counts, it
  ships too. It fails closed: no binary, no declared `ARCHS`, an unreadable project file are
  all red.
- `tools/arch_gate_test.sh` is the calibration: it builds real Mach-O fixtures (the declared
  architecture, an undeclared one, and a universal binary carrying the slice that came back) and
  reads every red by its message, not only by its exit code.
- Both run in `tools/gate.sh --full`, after the swift gate — that gate wipes `.build` when it
  is cold, so a Release build made before it would be deleted before it could be read.

What a user sees: nothing. What a push sees: a tree that ships an x86_64 slice is refused.

Re-check on your own setup: `tools/arch_gate.sh` prints the declared set and the architectures of
the Release binary it built; `tools/arch_gate_test.sh` proves the check can still fail.

**The dashboard forecasts when you are caffeine-free (P1).** The banner now carries a third line
under its advice: "Caffeine-free at 06:16 Wed 21 Oct (under 1mg)."

- The instant is solved from the day's modelled caffeine, read from the same decay model the
  chart draws and over the same ruled dose set (planned + logged, deduplicated) — so the
  forecast and the curve are one number, not two.
- "Caffeine-free" is only ever true of a line the app chose, so the line is named: **1 mg is
  the app's own reporting resolution** (the dashboard prints whole milligrams), and the
  sentence says "under 1mg".
- The day is named with the time ("today", "tomorrow", or the date), because a clock time
  without its day is a forecast the reader has to guess about. A reader already under the
  line is told "now", not a time in the past.

What a user sees: one more line in the dashboard banner. What changed underneath: a solved
derivation (`CaffeinePK.caffeineFreeAt`) and 10 tests that were red before they were green.

Re-check on your own setup: open the dashboard after a coffee — the line names the instant the
level reaches 1 mg, and the day it falls on.

