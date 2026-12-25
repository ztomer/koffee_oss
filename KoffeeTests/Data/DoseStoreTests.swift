import XCTest
@testable import Koffee
import GRDB

/// The dose log, and every figure the app publishes from it. The clock is pinned, so "today" is one day
/// whenever the suite runs; the store is the app's own schema in memory.
@MainActor
final class DoseStoreTests: XCTestCase {
    private var store: TestDatabase!
    private let now = RenderHarness.defaultInstant
    private var midnight: Date { DateHelper.startOfDay(for: now) }

    override func setUp() async throws {
        DateHelper.pinnedNow = now
        store = try TestDatabase()
    }

    override func tearDown() async throws {
        DateHelper.pinnedNow = nil
    }

    private func saveProfile(_ change: (inout UserProfileModel) -> Void) throws {
        var profile = try store.profileRepo.getOrCreate()
        change(&profile)
        try store.profileRepo.save(profile)
    }

    // MARK: - The log

    func test_doses_are_listed_in_time_order_and_deleted_one_at_a_time() throws {
        try store.appState.addDose(timestamp: now, caffeineMg: 100, beverageName: "Second")
        try store.appState.addDose(timestamp: now.addingTimeInterval(-60), caffeineMg: 50, beverageName: "First")
        XCTAssertEqual(store.doseRepo.doses.map(\.beverageName), ["First", "Second"])
        XCTAssertEqual(try store.doseRepo.dosesForDate(now).map(\.caffeineMg), [50, 100])

        let first = try XCTUnwrap(store.doseRepo.doses.first)
        try store.appState.removeDose(first)
        XCTAssertEqual(store.doseRepo.doses.map(\.beverageName), ["Second"])
        XCTAssertThrowsError(try store.appState.removeDose(first), "removing a dose that is gone") { error in
            guard case RepositoryError.notFound = error else { return XCTFail("\(error)") }
        }
    }

    func test_a_dose_is_refused_outside_0_to_1000_mg_by_either_way_in() throws {
        for mg in [-10.0, 1500] {
            for add in [{ try self.store.doseRepo.add(timestamp: self.now, caffeineMg: mg) },
                        { try self.store.doseRepo.addWithId(id: "x", timestamp: self.now, caffeineMg: mg) }] {
                XCTAssertThrowsError(try add()) { error in
                    guard case RepositoryError.validationFailed = error else { return XCTFail("\(error)") }
                }
            }
        }
        try store.doseRepo.add(timestamp: now, caffeineMg: 0)
        try store.doseRepo.add(timestamp: now, caffeineMg: 1000)
        XCTAssertEqual(store.doseRepo.doses.map(\.caffeineMg).sorted(), [0, 1000])
    }

    func test_a_days_total_runs_from_midnight_to_midnight() throws {
        for (offset, mg) in [(-1.0, 10.0), (0, 20), (86_399, 40), (86_400, 80)] {
            try store.doseRepo.add(timestamp: midnight.addingTimeInterval(offset), caffeineMg: mg)
        }
        let totals = [-1.0, 0, 1, 2].map { day in
            store.appState.queryService.summaryForDate(now.addingTimeInterval(day * 86_400))
        }
        XCTAssertEqual(totals.map(\.totalCaffeineMg), [10, 60, 80, 0])
        XCTAssertEqual(totals.map(\.doseCount), [1, 2, 1, 0])
        XCTAssertEqual(store.appState.queryService.totalCaffeineForDay(now), 60)
    }

    // MARK: - A store that already holds rows

    func test_a_launch_over_existing_rows_shows_them_at_once() throws {
        try saveProfile { $0.sensitivity = Sensitivity.high.swiftDataValue }
        try store.doseRepo.add(timestamp: now, caffeineMg: 95)
        try store.planRepo.save(DailyPlanItemModel(
            compoundUuid: "caffeine", dayKey: DailyPlanItemModel.dayKey(for: now), compoundName: "Caffeine", scheduledTime: now
        ))
        try store.beverageRepo.seed([
            BeverageModel(id: "t", name: "Tea", caffeineMg: 40, category: "Tea", icon: "Tea", sortOrder: 2),
            BeverageModel(id: "e", name: "Espresso", caffeineMg: 63, category: "Coffee", icon: "Coffee", sortOrder: 1)
        ])

        let relaunched = AppState(
            profileRepo: UserProfileRepository(db: store.db), doseRepo: DoseRepository(db: store.db),
            beverageRepo: BeverageRepository(db: store.db), planRepo: DailyPlanRepository(db: store.db)
        )
        XCTAssertEqual(relaunched.profile?.sensitivity, Sensitivity.high.swiftDataValue)
        XCTAssertEqual(relaunched.doses.map(\.caffeineMg), [95])
        XCTAssertEqual(relaunched.dailyPlanItems.map(\.compoundName), ["Caffeine"])
        XCTAssertEqual(relaunched.beverages.map(\.name), ["Espresso", "Tea"])
        XCTAssertEqual(relaunched.todaySummary.doseCount, 1)
        XCTAssertEqual(relaunched.todayCaffeineTotal, 95)
    }

    func test_the_first_profile_is_made_once_with_its_defaults() throws {
        let made = try store.profileRepo.getOrCreate()
        XCTAssertEqual(try store.profileRepo.getOrCreate().id, made.id)
        XCTAssertEqual(try store.db.read { try UserProfileModel.fetchCount($0) }, 1)
        XCTAssertEqual(made.wakeTime, midnight.addingTimeInterval(7 * 3600))
        XCTAssertEqual(made.sleepTime, midnight.addingTimeInterval(23 * 3600))
        XCTAssertTrue(made.autoRefreshPlan)
    }

    // MARK: - What the app publishes

    /// Rows written past the repositories, so only the database observation can carry them.
    func test_a_row_written_to_the_database_reaches_every_published_figure() async throws {
        try saveProfile { _ in }
        let dose = DoseModel(timestamp: now, caffeineMg: 200)
        let drink = BeverageModel(id: "e", name: "Espresso", caffeineMg: 63, category: "Coffee", icon: "Coffee", sortOrder: 1)
        let item = DailyPlanItemModel(
            compoundUuid: "water", dayKey: DailyPlanItemModel.dayKey(for: now), compoundName: "Water", scheduledTime: now
        )
        var profile = try store.profileRepo.getOrCreate()
        profile.sensitivity = Sensitivity.high.swiftDataValue
        let changed = profile
        try await store.db.write { db in
            try dose.insert(db)
            try drink.insert(db)
            try item.insert(db)
            try changed.update(db)
        }
        await store.deliver()

        let app = store.appState
        XCTAssertEqual(app.doses.map(\.id), [dose.id])
        XCTAssertEqual(app.beverages.map(\.id), ["e"])
        XCTAssertEqual(app.dailyPlanItems.map(\.id), [item.id])
        XCTAssertEqual(app.todaySummary.doseCount, 1)
        XCTAssertEqual(app.todayCaffeineTotal, 200)
        XCTAssertEqual(app.currentCaffeineLevel, 200, accuracy: 0.001)
        XCTAssertGreaterThan(app.caffeineAtBedtime, 0)
        XCTAssertLessThan(app.caffeineAtBedtime, 200)
        XCTAssertEqual(app.safeCaffeineLimit, Sensitivity.high.safeCaffeineAtBedtime, "the bedtime limit is the user's own")
        XCTAssertEqual(app.dailyCaffeineLimit, 400, "the day's ceiling is not raised or lowered by sensitivity")
    }

    /// Settings and the plan move the level as much as a new dose does.
    func test_the_published_level_follows_the_metabolism_and_the_plan() async throws {
        try saveProfile { $0.metabolismRate = MetabolismRate.fast.swiftDataValue }
        try store.doseRepo.add(timestamp: now.addingTimeInterval(-3 * 3600), caffeineMg: 100)
        await store.deliver()
        let fast = store.appState.currentCaffeineLevel
        XCTAssertGreaterThan(fast, 0)

        try saveProfile { $0.metabolismRate = MetabolismRate.slow.swiftDataValue }
        await store.deliver()
        let slow = store.appState.currentCaffeineLevel
        XCTAssertGreaterThan(slow, fast, "a slower metabolism was saved and the level did not move")

        // A cup still to come moves the bedtime figure; the level moves when it is ticked (ruling 1385).
        let bedtime = store.appState.caffeineAtBedtime
        try store.planRepo.save(DailyPlanItemModel(
            id: "cup", compoundUuid: "caffeine", dayKey: DailyPlanItemModel.dayKey(for: now),
            compoundName: "Caffeine", doseMg: 95, scheduledTime: now.addingTimeInterval(3600)
        ))
        await store.deliver()
        XCTAssertEqual(store.appState.currentCaffeineLevel, slow, accuracy: 0.001)
        XCTAssertGreaterThan(store.appState.caffeineAtBedtime, bedtime + 1)
        try store.appState.updatePlanItemStatus(id: "cup", status: .taken)
        await store.deliver()
        XCTAssertEqual(store.appState.currentCaffeineLevel, slow + 95, accuracy: 0.001)
        try store.appState.skipPlanItem(id: "cup")
        await store.deliver()
        XCTAssertEqual(store.appState.currentCaffeineLevel, slow, accuracy: 0.001, "a skipped cup was still counted")
        XCTAssertEqual(store.appState.caffeineAtBedtime, bedtime, accuracy: 0.001)
    }

    /// Days in a row ending today, or yesterday while today has no dose yet.
    func test_the_break_reminder_starts_at_four_days_in_a_row_and_is_urgent_at_seven() throws {
        try saveProfile { _ in }
        var seen: [Int: AlertUrgency?] = [:]
        for day in 1...7 {
            try store.doseRepo.add(timestamp: now.addingTimeInterval(-Double(day) * 86_400), caffeineMg: 95)
            store.appState.updateCaffeineLevels()
            seen[day] = store.appState.toleranceAlert?.urgency
            XCTAssertEqual(store.appState.toleranceAlert?.daysConsecutive, day >= 4 ? day : nil)
        }
        XCTAssertNil(seen[3] ?? nil)
        XCTAssertEqual(seen[4], .medium)
        XCTAssertEqual(seen[6], .medium)
        XCTAssertEqual(seen[7], .high)

        let dayBeforeYesterday = try XCTUnwrap(store.doseRepo.doses.first { $0.timestamp == now.addingTimeInterval(-2 * 86_400) })
        try store.doseRepo.delete(dayBeforeYesterday)
        store.appState.updateCaffeineLevels()
        XCTAssertNil(store.appState.toleranceAlert, "a day off ends the run")
    }
}
