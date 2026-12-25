import Foundation

/// The ruled dose set (L4, owner ruling 2026-10-17).
///
/// Three surfaces read "caffeine" from three different sets — the chart's stat row read a curve
/// built from logged doses *plus pending plan items*, the bedtime funnel read logged doses alone,
/// and the tank read logged doses alone — so one dashboard render carried two bedtime numbers
/// (76mg beside 65mg) and a tank of 0 beside a "Current Caffeine" of 47mg. The ruling settles the
/// set: **planned + logged**, deduplicating the case where the planned dose was already logged.
///
/// The dedup is structural, not a guess from times and amounts: when a plan item is taken, its
/// dose is logged with the plan item's own id (`AppState.updatePlanItemStatus` →
/// `addDoseWithId(id:)`, and `refreshDailyPlan` flips a baseStack item whose id is logged back to
/// `.taken`), so a logged dose and a pending plan item sharing an id are one cup, not two. The
/// logged dose wins — the cup that was actually drunk is a fact; the scheduled time was an
/// estimate. A freeform manual dose carries a fresh id, so it and the plan row it was inspired by
/// count separately; whether the plan row should notice its intention was fulfilled outside the
/// take button is a separate question, not this set's to answer by fuzzy matching.
///
/// Feeding this set to `projectBedtimeCaffeine` and `calculateCaffeineLevel` is safe: the decay
/// core skips doses whose time is ahead of the instant it is asked about, so a pending item
/// contributes nothing until its scheduled time arrives. Which pending items belong in the set at an
/// instant is `activeDoseSet`'s to say: only those still to come (ruling 1385, 2026-12-24).
///
/// Pure, so it is testable without a database: `DoseModel` and `DailyPlanItemModel` are plain
/// records constructible in tests.
func effectiveDoseSet(loggedDoses: [DoseModel], pendingPlanItems: [DailyPlanItemModel]) -> [Dose] {
    var set: [Dose] = loggedDoses.map { dose in
        Dose(time: dose.timestamp, amount: dose.caffeineMg, compound: .caffeine, isPlanItem: false)
    }

    let loggedIds = Set(loggedDoses.map { $0.id })
    for item in pendingPlanItems where !loggedIds.contains(item.id) {
        set.append(Dose(time: item.scheduledTime, amount: item.doseMg, compound: .caffeine, isPlanItem: true))
    }

    return set.sorted { ($0.time ?? .distantPast) < ($1.time ?? .distantPast) }
}

extension DailyPlanItemModel {
    /// A cup the user may yet drink. One whose time has passed is not in the body until it is ticked, and
    /// then it is a logged dose (owner, ruling 1385, 2026-12-24). Its own minute is past already: the figures
    /// are worked out again on it, and would hold a whole cup nobody drank until they next change.
    func isStillToCome(at now: Date) -> Bool { status == .pending && scheduledTime > now }
}

/// The doses that count at `now`: every logged one, from every day it reaches back to, and the planned cups
/// still to come. A planned cup nobody ticked counts nowhere once its time has passed.
///
/// A cup drunk at 23:00 is still there at 00:00, so midnight ends nothing here; only today's total starts
/// over. The set goes back twenty half-lives, where the largest dose the app accepts (1000 mg) is down to a
/// thousandth of a milligram, and forward to `end`, the waking day's: for someone in bed at 01:00 the new
/// plan made at midnight is tomorrow's.
func activeDoseSet(
    loggedDoses: [DoseModel],
    planItems: [DailyPlanItemModel],
    now: Date,
    end: Date,
    metabolism: MetabolismRate
) -> [Dose] {
    let since = now.addingTimeInterval(-20 * 5.0 * metabolism.halfLifeMultiplier * 3600)
    return effectiveDoseSet(
        loggedDoses: loggedDoses,
        pendingPlanItems: planItems.filter { $0.compoundUuid == "caffeine" && $0.isStillToCome(at: now) }
    ).filter { dose in
        guard let time = dose.time else { return false }
        return time >= since && time < end
    }
}

/// The set as the decay model takes it.
func timedAmounts(_ doses: [Dose]) -> [(Date, Double)] {
    doses.compactMap { dose in dose.time.map { ($0, dose.amount) } }
}
