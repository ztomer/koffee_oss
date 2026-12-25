import Foundation
import Combine
import GRDB

@MainActor
extension AppState {
    // MARK: - Daily Plan Management

    func refreshDailyPlan() throws {
        // The repository's row, not the published `profile`: that one arrives a main-queue turn later, so a
        // profile saved in this turn would be planned from its old values.
        guard let profile = profileRepo.profile else {
            debugLog("refreshDailyPlan: profile is nil, cannot generate plan")
            return
        }

        let now = DateHelper.now
        let dayKey = DailyPlanItemModel.dayKey(for: now)

        debugLog("refreshDailyPlan: now=\(now.timeIntervalSince1970), dayKey=\(dayKey), stack=\(profile.stackCompounds)")

        // Delete ONLY today's baseStack items (will regenerate the caffeine schedule)
        // Preserve: manual items and other days' items
        let todayItems = planRepo.items.filter { item in
            item.dayKey == dayKey
        }

        let baseStackItems = todayItems.filter { $0.source == .baseStack }

        debugLog("refreshDailyPlan: regenerating \(baseStackItems.count) baseStack items")

        for item in baseStackItems {
            debugLog("refreshDailyPlan: deleting baseStack item \(item.id) \(item.dayKey)")
            try planRepo.delete(id: item.id)
        }

        // Also delete items with malformed dayKeys (like "year: 2026 month: 4 day: 8")
        let malformedItems = planRepo.items.filter { !$0.dayKey.contains("-") }
        for item in malformedItems {
            debugLog("refreshDailyPlan: deleting malformed item \(item.id)")
            try planRepo.delete(id: item.id)
        }

        if var cup = baseStackCup(on: now, for: profile) {
            let logged = try doseRepo.dosesForDate(now).contains { $0.id == cup.id }
            // A cup the user skipped today stays skipped: the app refreshes at every launch.
            let skipped = baseStackItems.contains { $0.id == cup.id && $0.status == .skipped }
            cup.status = logged ? .taken : skipped ? .skipped : .pending
            debugLog("refreshDailyPlan: creating caffeine item, scheduledTime=\(cup.scheduledTime.timeIntervalSince1970)")
            try planRepo.save(cup)
        }

        debugLog("=== REFRESH: Total items after refresh = \(planRepo.items.count)")
    }

    /// The caffeine schedule of `day`: one cup at wake, and none without caffeine in the user's stack.
    ///
    /// The plan stores today's and the reminders look ahead to tomorrow's. One definition, so the notification
    /// booked the evening before has the name, the time and the dose the new day's plan gives it.
    ///
    /// K2: this used to place the item at wake + `firstDoseDelaySeconds` (5400, "first coffee 90 minutes
    /// after waking"). No RCT backs a post-wake delay and the cortisol rationale behind it is backwards
    /// (koffee_big grades the claim tier `none`). Deleting the constant rather than zeroing it means nothing
    /// can quietly reintroduce one.
    func baseStackCup(on day: Date, for profile: UserProfileModel) -> DailyPlanItemModel? {
        guard profile.stackCompounds.contains(where: { $0.lowercased() == "caffeine" }) else { return nil }
        let dayKey = DailyPlanItemModel.dayKey(for: day)
        return DailyPlanItemModel(
            id: "CAFFEINE-\(dayKey)",
            compoundUuid: "caffeine",
            dayKey: dayKey,
            compoundName: NootropicCompound.caffeine.rawValue,
            doseMg: CaffeineConstants.defaultDoseMg,
            source: .baseStack,
            // The profile's time of day, on this day: its date is that of the last launch or change.
            scheduledTime: transposedWallTime(from: profile.wakeTime, onto: day)
        )
    }
}
