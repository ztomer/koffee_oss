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
    /// What macOS lets the app's notifications do, as `ReminderScheduler` last read it.
    @Published var notificationPermission = NotificationPermission.notAsked

    // Single source of truth for active caffeine level (pharmacokinetic-based)
    @Published private(set) var currentCaffeineLevel: Double = 0
    @Published private(set) var caffeineAtBedtime: Double = 0
    @Published private(set) var caffeineFreeAt: Date?
    /// The doses those figures count, and the waking day they are for. The chart draws these.
    @Published private(set) var activeDoses: [Dose] = []
    @Published private(set) var wakingDay: WakingDay
    /// The instant the figures are for, and the first one at which any of them is another number.
    @Published private(set) var figuresAt: Date
    @Published private(set) var nextFigureChange: Date
    /// The day whose plan is made.
    private var day: Date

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

    /// Works out every figure that depends on what time it is, for this instant, from one set of doses.
    func updateCaffeineLevels() {
        // The repositories' live rows, not the cached `profile` and `doses`: the Combine sinks that
        // update those are async, so a write-then-read in the same turn would see the old ones.
        let now = DateHelper.now
        let metabolism = self.metabolism
        let waking = wakingDay(at: now)
        let active = activeDoseSet(
            loggedDoses: doseRepo.doses, planItems: planRepo.items, now: now, end: waking.end, metabolism: metabolism
        )
        let doses = timedAmounts(active)

        figuresAt = now
        wakingDay = waking
        activeDoses = active
        todaySummary = queryService.summaryForDate(now)
        todayCaffeineTotal = todaySummary.totalCaffeineMg
        currentCaffeineLevel = calculateCaffeineLevel(doses: doses, at: now, metabolism: metabolism)
        caffeineAtBedtime = projectBedtimeCaffeine(
            doses: doses, wakeTime: waking.wake, sleepTime: waking.bedtime, metabolism: metabolism
        )
        caffeineFreeAt = CaffeinePK.caffeineFreeAt(doses: doses, metabolism: metabolism)
        toleranceAlert = calculateToleranceAlert()

        let calendar = DateHelper.calendar
        let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? waking.end
        let levelChange = CaffeinePK.nextLevelChange(doses: doses, after: now, metabolism: metabolism)
        // A reminder that has come is no longer ahead, and the pane lists those that are.
        let reminder = reminders(after: now).first?.time
        nextFigureChange = min(levelChange ?? midnight, reminder ?? midnight, midnight, waking.end)
        debugLog("updateCaffeineLevels: \(doses.count) doses, level \(currentCaffeineLevel), bedtime \(caffeineAtBedtime)")
    }

    /// The clock has moved: a minute, a night's sleep or a day. A new day gets its plan, as at a launch.
    func followClock() {
        let today = DateHelper.startOfDay()
        if today != day {
            do {
                try refreshDailyPlan()
                day = today
            } catch {
                // The next figure change tries again.
                debugLog("followClock: the new day has no plan yet: \(error)")
            }
        }
        updateCaffeineLevels()
    }

    /// The user's waking day around `instant`, with the default hours until there is a profile.
    func wakingDay(at instant: Date) -> WakingDay {
        let stored = ProfileDayRoll.profileToStore(existing: profileRepo.profile, day: instant)
        return WakingDay(wakeTime: stored.wakeTime, sleepTime: stored.sleepTime, at: instant)
    }

    var metabolism: MetabolismRate {
        MetabolismRate(swiftDataValue: profileRepo.profile?.metabolismRate ?? "") ?? .medium
    }

    private func calculateToleranceAlert() -> ToleranceAlert? {
        // The repository's live rows, as above.
        let calendar = DateHelper.calendar
        let days = Set(doseRepo.doses.map { calendar.startOfDay(for: $0.timestamp) })
        func before(_ day: Date) -> Date {
            calendar.startOfDay(for: calendar.date(byAdding: .day, value: -1, to: day) ?? .distantPast)
        }

        // Consecutive days of caffeine, ending today, or yesterday while today has none yet.
        let today = calendar.startOfDay(for: DateHelper.now)
        var since = days.contains(today) ? today : before(today)
        guard days.contains(since) else { return nil }
        var consecutiveDays = 1
        while days.contains(before(since)) {
            since = before(since)
            consecutiveDays += 1
        }

        // Caffeine tolerance after 4+ days - recommend 1 day off
        if consecutiveDays >= 4 {
            return ToleranceAlert(
                compound: "Caffeine",
                daysConsecutive: consecutiveDays,
                since: since,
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
        let now = DateHelper.now
        self.todaySummary = queryService.summaryForDate(now)
        self.todayCaffeineTotal = queryService.totalCaffeineForDay(now)
        self.wakingDay = WakingDay(wakeTime: now, sleepTime: now, at: now)
        self.figuresAt = now
        self.nextFigureChange = now
        self.day = DateHelper.startOfDay(for: now)

        updateCaffeineLevels()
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
                self?.doses = doses
                self?.updateCaffeineLevels()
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
