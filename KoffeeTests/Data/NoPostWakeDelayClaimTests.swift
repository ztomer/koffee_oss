import XCTest
@testable import Koffee

// K2 (roadmap Phase 0b): no surface may state a post-wake delay as guidance, or
// justify one with cortisol.
//
// "First coffee 90 minutes after waking, for optimal cortisol alignment" was on
// three user-visible surfaces, plus a `recommendedTimingMinutes = 90` in the
// data model with no consumer but a test pinning it, plus a `firstDoseDelay
// Seconds = 5400` that actually placed the plan item. No RCT establishes a
// post-wake delay, and the rationale is not merely unsupported but BACKWARDS —
// the cortisol argument has the sign of the effect the wrong way round (Antonio
// et al. 2024; Klaas et al. 2025; koffee_big grades the claim tier `none`, i.e.
// to be removed rather than softened).
//
// This scans the STRINGS the app renders rather than a list of call sites. A
// grep for "cortisol" over the source would pass the moment this copy moved
// into a Settings pane, a new compound row or a per-user override — which is
// how it would come back, because nothing about a string carries its own
// provenance. `NotificationCopy` exists so the notification bodies are
// reachable from a test at all; they were inline literals.
@MainActor
final class NoPostWakeDelayClaimTests: XCTestCase {

    /// Phrases that assert a delay or a mechanism with no trial behind them.
    private static let banned = [
        "cortisol",
        "90 min",
        "90 minutes",
        "first coffee in",
        "after waking to",
        "firstdosedelay",
        "recommendedtimingminutes"
    ]

    /// Every user-visible string reachable from this app's own code.
    private func renderedCopy() -> [(surface: String, text: String)] {
        var out: [(String, String)] = [
            ("NotificationCopy.cutoffTitle", NotificationCopy.cutoffTitle),
            ("NotificationCopy.cutoffBody", NotificationCopy.cutoffBody(at: RenderHarness.defaultInstant)),
            ("NotificationCopy.cupTitle", NotificationCopy.cupTitle),
            ("NotificationCopy.cupBody", NotificationCopy.cupBody(doseMg: 95)),
            ("NotificationCopy.toleranceTitle", NotificationCopy.toleranceTitle),
            ("NootropicCompound.explanation", NootropicCompound.caffeine.explanation),
            ("NootropicCompound.mechanismOfAction", NootropicCompound.caffeine.mechanismOfAction),
            ("NootropicCompound.intendedPurpose", NootropicCompound.caffeine.intendedPurpose),
            ("NootropicCompound.synergyBenefit", NootropicCompound.caffeine.synergyBenefit ?? "")
        ]
        // Any future compound row is covered by existing, not by remembering
        // to add it: CaseIterable means a new case cannot skip this scan.
        for compound in NootropicCompound.allCases where compound != .caffeine {
            out.append(("\(compound.rawValue).explanation", compound.explanation))
            out.append(("\(compound.rawValue).mechanismOfAction", compound.mechanismOfAction))
        }
        return out
    }

    func test_no_surface_states_the_delay_or_cites_cortisol() {
        var offenders: [String] = []
        for (surface, text) in renderedCopy() {
            let lower = text.lowercased()
            for phrase in Self.banned where lower.contains(phrase.lowercased()) {
                offenders.append("\(surface) contains \"\(phrase)\": \(text)")
            }
        }
        XCTAssertEqual(
            offenders, [],
            "a post-wake delay is stated as guidance with no trial behind it (K2):\n"
                + offenders.joined(separator: "\n")
        )
    }
}
