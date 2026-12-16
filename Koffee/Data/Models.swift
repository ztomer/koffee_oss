import Foundation

// MARK: - Caffeine Level

func calculateCaffeineLevel(
    doses: [(Date, Double)],
    at targetTime: Date,
    halfLife: Double = 5.0,
    metabolism: MetabolismRate = .medium
) -> Double {
    // One model, the one the evidence supports: exponential decay at
    // `halfLife`, lengthened for a slow metaboliser and shortened for a fast one.
    //
    // K5. This used to take a fifth parameter -- an array of (hours, description)
    // pairs -- and lengthened the half-life by the hours in it. The model it
    // encoded was theanine-extends-caffeine, which the audit koffee_oss was forked
    // BEFORE REFUTED (Grzegorzewski 2022: theanine has no CYP1A2 effect, so it
    // cannot change caffeine's clearance).
    //
    // The coffee-only strip had already removed every caller, so the parameter was
    // dead -- but "dead" understates an unused parameter. It is a seam: the next
    // compound added to the stack would find a hand-hold for extending caffeine's
    // half-life and nothing recording that the model behind it was wrong. Deleting
    // it is how the refutation survives.
    //
    // The parameter is deliberately NOT named here. `InteractionExtensionRefutedTests`
    // requires the identifier to be absent from the file entirely, including in
    // prose, because a comment that spells the signature is a template for putting
    // it back. A refutation is described; a rejected API is not transcribed.
    let effectiveHalfLife = halfLife * metabolism.halfLifeMultiplier

    var total: Double = 0.0
    for (doseTime, amount) in doses {
        guard doseTime <= targetTime else { continue }
        let hoursElapsed = targetTime.timeIntervalSince(doseTime) / 3600
        let remaining = amount * pow(0.5, hoursElapsed / effectiveHalfLife)
        total += remaining
    }
    return total
}

/// THE bedtime-projection funnel. Every surface that shows "caffeine at
/// bedtime" (toolbar, dashboard oracle, history) must call this — never a
/// local heuristic. It is the level at bedtime and nothing else: each dose
/// decays from the time it was drunk. A sleep time at or before the wake time
/// is the next day's.
///
/// A dose at or before `wakeTime` used to be moved a day ahead, past bedtime,
/// so a 95 mg cup at wake counted 0 of its 10 mg at 23:00 — and a cup carried
/// over from the evening before would have counted as drunk again tonight.
func projectBedtimeCaffeine(
    doses: [(Date, Double)],
    wakeTime: Date,
    sleepTime: Date,
    metabolism: MetabolismRate = .medium
) -> Double {
    var bedtime = sleepTime
    if sleepTime <= wakeTime {
        bedtime = Calendar.current.date(byAdding: .day, value: 1, to: sleepTime) ?? sleepTime
    }
    return calculateCaffeineLevel(doses: doses, at: bedtime, metabolism: metabolism)
}

/// The window opened by the first dose from `dayStart` on. Doses before it still count in the level.
func calculateOptimalFocusWindow(
    doses: [(Date, Double)],
    threshold: Double = 50.0,
    from dayStart: Date = .distantPast,
    metabolism: MetabolismRate = .medium
) -> FocusWindow? {
    guard let firstDose = doses.filter({ $0.0 >= dayStart }).min(by: { $0.0 < $1.0 }) else { return nil }

    let peakTime = firstDose.0.addingTimeInterval(3600)
    let peakLevel = calculateCaffeineLevel(doses: doses, at: peakTime, metabolism: metabolism)

    var windowEnd = firstDose.0.addingTimeInterval(3600 * 4)

    while calculateCaffeineLevel(doses: doses, at: windowEnd, metabolism: metabolism) > threshold {
        windowEnd = windowEnd.addingTimeInterval(1800)
        if windowEnd.timeIntervalSince(firstDose.0) > 3600 * 12 {
            break
        }
    }

    return FocusWindow(
        start: firstDose.0.addingTimeInterval(1800),
        end: windowEnd,
        peakLevel: peakLevel
    )
}

// MARK: - Unified Curve Generation

func generateUnifiedCurvePoints(
    doses: [(Date, Double)],
    from startTime: Date,
    to endTime: Date,
    metabolism: MetabolismRate = .medium
) -> [UnifiedCurvePoint] {
    debugLog("generateUnifiedCurvePoints: \(doses.count) doses, start=\(startTime), end=\(endTime)")

    var points: [UnifiedCurvePoint] = []
    var currentTime = startTime

    // Chart exactly what the caller passed. Two filters have stood here and both were wrong: an
    // `$0.0 <= now` filter made this pure function clock-dependent and silently dropped planned and
    // future doses the caller asked to display, and the `mg <= 150` ceiling that replaced it (L3)
    // arrived with the coffee-only strip as a stand-in for "this is a caffeine dose, not something
    // else in the stack" — which silently dropped every real dose above 150mg, and with them the
    // curve's agreement with `projectBedtimeCaffeine`, the one bedtime funnel.
    while currentTime <= endTime {
        let caffeineLevel = calculateCaffeineLevel(doses: doses, at: currentTime, metabolism: metabolism)

        points.append(UnifiedCurvePoint(
            time: currentTime,
            compoundLevels: ["Caffeine": caffeineLevel],
            totalLevel: caffeineLevel
        ))

        currentTime = currentTime.addingTimeInterval(1800)
    }

    return points
}

func formatTime(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.dateFormat = "HH:mm"
    return formatter.string(from: date)
}
