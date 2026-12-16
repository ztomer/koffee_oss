import Foundation
import Combine
import GRDB

@MainActor
extension AppState {
    // MARK: - Daily Plan Management

    /// What a launch does for its day, for an app left open over midnight: the profile's wake and sleep
    /// times move onto today, and today gets its plan.
    func startDay() throws {
        if let profile = profileRepo.profile {
            try profileRepo.save(ProfileDayRoll.profileToStore(existing: profile, day: DateHelper.now))
        }
        try refreshDailyPlan()
    }

    func refreshDailyPlan() throws {
        // The repository's row, not the published `profile`: that one arrives a main-queue turn later, so a
        // profile saved in this turn would be planned from its old values.
        guard let profile = profileRepo.profile else {
            debugLog("refreshDailyPlan: profile is nil, cannot generate plan")
            return
        }

        let now = DateHelper.now
        let dayKey = DailyPlanItemModel.dayKey(for: now)
        let wakeTime = profile.wakeTime

        debugLog("refreshDailyPlan: now=\(now.timeIntervalSince1970), dayKey=\(dayKey), wakeTime=\(wakeTime.timeIntervalSince1970)")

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

        // Generate the caffeine schedule: one item at wake, but only when
        // caffeine is in the user's stack.
        //
        // K2: this used to place the item at wake + `firstDoseDelaySeconds`
        // (5400, "first coffee 90 minutes after waking"). No RCT backs a
        // post-wake delay and the cortisol rationale behind it is backwards
        // (koffee_big grades the claim tier `none`). Deleting the constant
        // rather than zeroing it means nothing can quietly reintroduce one.
        let includesCaffeine = profile.stackCompounds.contains { $0.lowercased() == "caffeine" }

        debugLog("refreshDailyPlan: stack compounds = \(profile.stackCompounds)")

        if includesCaffeine {
            let firstDoseTime = wakeTime
            let caffeineId = "CAFFEINE-\(dayKey)"
            let todayDoses = try doseRepo.dosesForDate(now)
            let caffeineLogged = todayDoses.contains { $0.id == caffeineId }
            // A cup the user skipped today stays skipped: the app refreshes at every launch.
            let caffeineSkipped = baseStackItems.contains { $0.id == caffeineId && $0.status == .skipped }

            debugLog("refreshDailyPlan: creating caffeine item, scheduledTime=\(firstDoseTime.timeIntervalSince1970)")

            let caffeineItem = DailyPlanItemModel(
                id: caffeineId,
                compoundUuid: "caffeine",
                dayKey: dayKey,
                compoundName: NootropicCompound.caffeine.rawValue,
                doseMg: CaffeineConstants.defaultDoseMg,
                source: .baseStack,
                status: caffeineLogged ? .taken : caffeineSkipped ? .skipped : .pending,
                scheduledTime: firstDoseTime
            )
            try planRepo.save(caffeineItem)
        }

        debugLog("=== REFRESH: Total items after refresh = \(planRepo.items.count)")
    }
}
