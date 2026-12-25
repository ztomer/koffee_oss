import Foundation
import Combine
import GRDB

// MARK: - Convenience Accessors
@MainActor
extension AppState {
    // MARK: - Convenience Accessors

    func findDose(byId id: String) -> DoseModel? {
        doses.first { $0.id == id }
    }

    var takenPlanItemIds: Set<String> {
        let today = DateHelper.startOfDay()
        let tomorrow = DateHelper.calendar.date(byAdding: .day, value: 1, to: today)!
        return Set(dailyPlanItems.filter {
            $0.status == .taken && $0.scheduledTime >= today && $0.scheduledTime < tomorrow
        }.map { $0.id })
    }

    var skippedPlanItemIds: Set<String> {
        let today = DateHelper.startOfDay()
        let tomorrow = DateHelper.calendar.date(byAdding: .day, value: 1, to: today)!
        return Set(dailyPlanItems.filter {
            $0.status == .skipped && $0.scheduledTime >= today && $0.scheduledTime < tomorrow
        }.map { $0.id })
    }

    var pendingPlanItemsToday: [DailyPlanItemModel] {
        let today = DateHelper.startOfDay()
        let tomorrow = DateHelper.calendar.date(byAdding: .day, value: 1, to: today)!
        return dailyPlanItems.filter {
            $0.status == .pending && $0.scheduledTime >= today && $0.scheduledTime < tomorrow
        }
    }

    func pendingPlanItemsTodayByCompound(_ compoundUuid: String) -> [DailyPlanItemModel] {
        let today = DateHelper.startOfDay()
        let tomorrow = DateHelper.calendar.date(byAdding: .day, value: 1, to: today)!
        return dailyPlanItems.filter {
            $0.compoundUuid == compoundUuid &&
            $0.status == .pending &&
            $0.scheduledTime >= today &&
            $0.scheduledTime < tomorrow
        }
    }

    func findPlanItem(byId id: String) -> DailyPlanItemModel? {
        dailyPlanItems.first { $0.id == id }
    }

    func findBeverage(byId id: String) -> BeverageModel? {
        beverages.first { $0.id == id }
    }

    /// Most-logged beverageId over all doses; ties go to the most recent dose.
    /// Nil when no dose carries a beverageId. Data-driven: derived from `doses`.
    var usualBeverageId: String? {
        var counts: [String: Int] = [:]
        var lastSeen: [String: Date] = [:]
        for dose in doses {
            guard let bid = dose.beverageId, !bid.isEmpty else { continue }
            counts[bid, default: 0] += 1
            if let prev = lastSeen[bid] {
                if dose.timestamp > prev { lastSeen[bid] = dose.timestamp }
            } else {
                lastSeen[bid] = dose.timestamp
            }
        }
        guard !counts.isEmpty else { return nil }
        let bestCount = counts.values.max() ?? 0
        let tied = counts.filter { $0.value == bestCount }.map { $0.key }
        guard tied.count > 1 else { return tied.first }
        return tied.max { (lastSeen[$0] ?? .distantPast) < (lastSeen[$1] ?? .distantPast) }
    }

    /// The bedtime projection with one more cup at `at`: the published figure's own doses, through the
    /// same funnel.
    func projectedBedtimeCaffeine(byAdding beverage: BeverageModel, at: Date = DateHelper.now) -> Double {
        let now = DateHelper.now
        let waking = wakingDay(at: now)
        let active = activeDoseSet(
            loggedDoses: doseRepo.doses, planItems: planRepo.items, now: now, end: waking.end, metabolism: metabolism
        )
        return projectBedtimeCaffeine(
            doses: timedAmounts(active) + [(at, Double(beverage.caffeineMg))],
            wakeTime: waking.wake, sleepTime: waking.bedtime, metabolism: metabolism
        )
    }

    /// What the logged doses left at the bedtime that closed `date`'s day: the one after its last dose,
    /// with the evening before still counted.
    func loggedBedtimeCaffeine(for date: Date) -> Double {
        guard let last = dosesForDate(date).map(\.timestamp).max() else { return 0 }
        let waking = wakingDay(at: last)
        return projectBedtimeCaffeine(
            doses: doses.map { ($0.timestamp, $0.caffeineMg) },
            wakeTime: waking.wake, sleepTime: waking.bedtime, metabolism: metabolism
        )
    }

    /// The "Enable Reminders" reminders ahead at `now`: what the pane lists and what macOS is given.
    func reminders(after now: Date = DateHelper.now) -> [Reminder] {
        // The repositories' live rows, as in `updateCaffeineLevels`: the scheduler may ask in the turn of a write.
        let profile = profileRepo.profile
        let calendar = DateHelper.calendar, today = DateHelper.now
        // The biggest dose of the day, not a constant: a cutoff drawn for a 95 mg standard dose is the wrong
        // wall for the day the user actually had. Never an average: averaging pulls the wall inward. With no
        // dose yet the prospective standard is the only honest number available.
        let biggest = doseRepo.doses.filter { calendar.isDate($0.timestamp, inSameDayAs: today) }.map(\.caffeineMg).max() ?? 0
        let planned = planRepo.items
        var cups = planned.filter {
            $0.compoundUuid == "caffeine" && $0.status == .pending
                && calendar.isDate($0.scheduledTime, inSameDayAs: today)
        }
        // Tomorrow's plan is made after midnight, when Koffee may be closed or the Mac asleep until after the
        // cup. Only its reminder is needed before: stored as a plan item it would count in tonight's figures.
        if let profile, let tomorrow = calendar.date(byAdding: .day, value: 1, to: today),
           let cup = baseStackCup(on: tomorrow, for: profile),
           !planned.contains(where: { $0.id == cup.id && $0.status != .pending }) {
            cups.append(cup)
        }
        return caffeineReminders(
            cups: cups,
            bedtime: profile == nil ? nil : wakingDay(at: today).bedtime,
            sensitivity: Sensitivity(swiftDataValue: profile?.sensitivity ?? "") ?? .medium,
            metabolism: metabolism,
            referenceDoseMg: biggest > 0 ? biggest : CaffeineConstants.defaultDoseMg,
            after: now
        )
    }

    /// Consecutive days with at least one dose, ending today. Data-driven from `doses`.
    var consecutiveMorningStreak: Int {
        consecutiveDayStreak(doses: doses, calendar: DateHelper.calendar)
    }
}

/// Consecutive days with at least one dose, ending today. Pure for testing.
func consecutiveDayStreak(doses: [DoseModel], calendar: Calendar, now: Date = DateHelper.now) -> Int {
    var streak = 0
    for offset in 0..<365 {
        guard let day = calendar.date(byAdding: .day, value: -offset, to: now) else { break }
        let start = calendar.startOfDay(for: day)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { break }
        let hasDose = doses.contains { $0.timestamp >= start && $0.timestamp < end }
        if hasDose {
            streak += 1
        } else if offset == 0 {
            continue
        } else {
            break
        }
    }
    return streak
}

/// Human streak line. Pure for testing.
func streakLine(_ count: Int) -> String {
    count == 1 ? "1 morning in a row" : "\(count) mornings in a row"
}
