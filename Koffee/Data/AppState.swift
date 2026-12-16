import Foundation
import Combine
import GRDB

struct DailySummary: Equatable {
    let date: Date
    let totalCaffeineMg: Double
    let doseCount: Int
}

final class QueryService {
    private let doseRepo: DoseRepository

    init(doseRepo: DoseRepository) {
        self.doseRepo = doseRepo
    }

    func summaryForDate(_ date: Date) -> DailySummary {
        let doses = (try? doseRepo.dosesForDate(date)) ?? []

        return DailySummary(
            date: date,
            totalCaffeineMg: sumCaffeine(doses),
            doseCount: doses.count
        )
    }

    func totalCaffeineForDay(_ date: Date) -> Double {
        (try? doseRepo.dosesForDate(date)).map { sumCaffeine($0) } ?? 0
    }

}

@MainActor
// MARK: - AppState: Single Source of Truth
final class AppState: ObservableObject {
    // MARK: - @Published Properties
    @Published private(set) var profile: UserProfileModel?
    @Published private(set) var doses: [DoseModel] = []
    @Published private(set) var beverages: [BeverageModel] = []
    @Published private(set) var dailyPlanItems: [DailyPlanItemModel] = []

    @Published private(set) var todaySummary: DailySummary
    @Published private(set) var todayCaffeineTotal: Double
    @Published private(set) var toleranceAlert: ToleranceAlert?

    // Single source of truth for active caffeine level (pharmacokinetic-based)
    @Published private(set) var currentCaffeineLevel: Double = 0
    @Published private(set) var caffeineAtBedtime: Double = 0

    // MARK: - Computed Properties
    // Computed profile properties - single source of truth
    var safeCaffeineLimit: Double {
        guard let profile = profile else { return CaffeineConstants.defaultBedtimeMg }
        return Sensitivity(swiftDataValue: profile.sensitivity)?.safeCaffeineAtBedtime ?? CaffeineConstants.defaultBedtimeMg
    }

    /// Daily intake ceiling (weight/sensitivity-derived). The bedtime limit
    /// governs the *bedtime projection*; this governs *today's total*.
    var dailyCaffeineLimit: Double {
        guard let profile = profile else { return CaffeineConstants.dailyCeilingMg }
        return AppState.dailyCaffeineLimit(sensitivityRawValue: profile.sensitivity)
    }

    /// The daily ceiling for a sensitivity string, as a pure function of it.
    ///
    /// Split out from the property above so the ceiling is testable without a
    /// database and a profile row: the number is a SAFETY claim, and a safety
    /// claim that can only be checked by standing up the whole app is a claim
    /// nobody checks. See K1.
    static func dailyCaffeineLimit(sensitivityRawValue: String) -> Double {
        let sensitivity = Sensitivity(swiftDataValue: sensitivityRawValue) ?? .medium
        return sensitivity.dailyCeilingMg
    }

    // MARK: - PK Levels
    // Update PK-based caffeine levels
    func updateCaffeineLevels() {
        // Read the repo's live row, not the cached `profile` — the Combine sink
        // that updates `profile` is async, so a write-then-read in the same
        // turn (a test, a launch) would see nil and skip the whole update.
        guard let profile = profileRepo.profile else { return }

        let now = DateHelper.now
        let calendar = Calendar.current
        let todayStart = calendar.startOfDay(for: now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: todayStart)!

        // Only use today's doses — through the ruled dose set (L4): planned + logged,
        // deduplicated. A pending plan item whose cup was already logged counts once
        // (its dose), and a pending cup ahead of now contributes nothing until its
        // scheduled time, because the decay core skips doses beyond the instant asked.
        // Read the repo's live rows, not the cached `doses` — the Combine sink is async.
        let todayDoses = doseRepo.doses.filter { $0.timestamp >= todayStart && $0.timestamp < tomorrow }
        let ruledSet = effectiveDoseSet(
            loggedDoses: todayDoses,
            pendingPlanItems: planRepo.items.filter { item in
                item.compoundUuid == "caffeine" &&
                item.status == .pending &&
                item.scheduledTime >= todayStart &&
                item.scheduledTime < tomorrow
            }
        )
        let doses = ruledSet.compactMap { dose -> (Date, Double)? in
            guard let time = dose.time else { return nil }
            return (time, dose.amount)
        }

        debugLog("updateCaffeineLevels: \(doses.count) doses today")
        for (t, m) in doses {
            debugLog("  dose: time=\(t.timeIntervalSince1970), mg=\(m)")
        }

        // Current active caffeine level (same decay core as the chart)
        let metabolism = MetabolismRate(swiftDataValue: profile.metabolismRate) ?? .medium
        currentCaffeineLevel = calculateCaffeineLevel(doses: doses, at: now, metabolism: metabolism)
        debugLog("  currentCaffeineLevel = \(currentCaffeineLevel)")

        // Caffeine at bedtime (shared funnel with dashboard + history)
        caffeineAtBedtime = projectBedtimeCaffeine(
            doses: doses,
            wakeTime: profile.wakeTime,
            sleepTime: profile.sleepTime,
            metabolism: metabolism
        )
        debugLog("  caffeineAtBedtime = \(caffeineAtBedtime)")

        // Check for tolerance build-up (caffeine cycling)
        toleranceAlert = calculateToleranceAlert()
    }

    private func calculateToleranceAlert() -> ToleranceAlert? {
        // The repository's live rows, as above.
        let doses = doseRepo.doses
        guard !doses.isEmpty else { return nil }

        let calendar = Calendar.current
        let now = DateHelper.now

        // Count consecutive days of caffeine use
        var consecutiveDays = 0
        var checkDate = now

        for dayOffset in 0..<30 {
            checkDate = calendar.date(byAdding: .day, value: -dayOffset, to: now)!
            let dayStart = calendar.startOfDay(for: checkDate)
            let hasCaffeine = doses.contains { dose in
                calendar.startOfDay(for: dose.timestamp) == dayStart
            }
            if hasCaffeine {
                consecutiveDays += 1
            } else if dayOffset > 0 {
                break
            }
        }

        // Caffeine tolerance after 4+ days - recommend 1 day off
        if consecutiveDays >= 4 {
            return ToleranceAlert(
                compound: "Caffeine",
                daysConsecutive: consecutiveDays,
                recommendedCyclingDays: 4,
                message: "You've taken caffeine \(consecutiveDays) days in a row. Consider a 1-day break to prevent tolerance build-up.",
                urgency: consecutiveDays >= 7 ? .high : .medium
            )
        }

        return nil
    }

    let profileRepo: UserProfileRepository
    let doseRepo: DoseRepository
    let beverageRepo: BeverageRepository
    let planRepo: DailyPlanRepository
    let queryService: QueryService
    private var cancellables = Set<AnyCancellable>()

    var todayDoses: [DoseModel] { (try? doseRepo.dosesForDate(DateHelper.now)) ?? [] }

    init(
        profileRepo: UserProfileRepository,
        doseRepo: DoseRepository,
        beverageRepo: BeverageRepository,
        planRepo: DailyPlanRepository
    ) {
        self.profileRepo = profileRepo
        self.doseRepo = doseRepo
        self.beverageRepo = beverageRepo
        self.planRepo = planRepo
        self.queryService = QueryService(doseRepo: doseRepo)

        self.profile = profileRepo.profile
        self.doses = doseRepo.doses
        self.beverages = beverageRepo.beverages
        debugLog("AppState.init: planRepo.items = \(planRepo.items.count)")
        self.dailyPlanItems = planRepo.items
        self.todaySummary = queryService.summaryForDate(DateHelper.now)
        self.todayCaffeineTotal = queryService.totalCaffeineForDay(DateHelper.now)

        startObserving()
    }

    private func startObserving() {
        profileRepo.$profile
            .receive(on: DispatchQueue.main)
            .sink { [weak self] profile in
                self?.profile = profile
                self?.updateCaffeineLevels()
            }
            .store(in: &cancellables)

        doseRepo.$doses
            .receive(on: DispatchQueue.main)
            .sink { [weak self] doses in
                guard let self = self else { return }
                self.doses = doses
                self.todaySummary = self.queryService.summaryForDate(DateHelper.now)
                self.todayCaffeineTotal = self.queryService.totalCaffeineForDay(DateHelper.now)

                // Update PK-based caffeine levels
                self.updateCaffeineLevels()
            }
            .store(in: &cancellables)

        beverageRepo.$beverages
            .receive(on: DispatchQueue.main)
            .sink { [weak self] beverages in
                self?.beverages = beverages
            }
            .store(in: &cancellables)

        planRepo.$items
            .receive(on: DispatchQueue.main)
            .sink { [weak self] items in
                debugLog("planRepo.$items received: \(items.count) items")
                self?.dailyPlanItems = items
                self?.updateCaffeineLevels()
            }
            .store(in: &cancellables)
    }
}
