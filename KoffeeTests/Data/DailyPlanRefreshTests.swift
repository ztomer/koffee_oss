import XCTest
@testable import Koffee

/// The plan the app makes at every launch and from Settings: one cup at wake time while caffeine is in the
/// user's stack, and nothing of the user's lost on the way.
@MainActor
final class DailyPlanRefreshTests: XCTestCase {
    private var store: TestDatabase!
    private let now = RenderHarness.defaultInstant
    private var cupId: String { "CAFFEINE-\(DailyPlanItemModel.dayKey(for: now))" }

    override func setUp() async throws {
        DateHelper.pinnedNow = now
        store = try TestDatabase()
        try setStack(["Caffeine"])
    }

    override func tearDown() async throws {
        DateHelper.pinnedNow = nil
    }

    private func setStack(_ compounds: [String]) throws {
        var profile = try store.profileRepo.getOrCreate()
        profile.stackCompounds = compounds
        try store.profileRepo.save(profile)
    }

    private func plan(_ id: String, dayKey: String? = nil, source: PlanItemSource = .baseStack) throws {
        try store.planRepo.save(DailyPlanItemModel(
            id: id, compoundUuid: "caffeine", dayKey: dayKey ?? DailyPlanItemModel.dayKey(for: now),
            compoundName: "Caffeine", doseMg: 95, source: source, scheduledTime: now
        ))
    }

    private var planned: [String] { store.planRepo.items.map(\.id).sorted() }

    func test_a_refresh_plans_one_cup_at_wake_time_however_often_it_runs() throws {
        try store.appState.refreshDailyPlan()
        try store.appState.refreshDailyPlan()
        XCTAssertEqual(planned, [cupId])
        let cup = try XCTUnwrap(store.planRepo.items.first)
        XCTAssertEqual(cup.compoundUuid, "caffeine")
        XCTAssertEqual(cup.doseMg, 95)
        XCTAssertEqual(cup.source, .baseStack)
        XCTAssertEqual(cup.status, .pending)
        XCTAssertEqual(cup.scheduledTime, store.profileRepo.profile?.wakeTime)
    }

    /// A cup logged by hand is another cup; the planned one is taken only by the dose under its own id.
    func test_a_refresh_keeps_what_the_user_did_with_todays_cup() throws {
        try store.doseRepo.add(timestamp: now, caffeineMg: 40)
        try store.appState.refreshDailyPlan()
        XCTAssertEqual(store.planRepo.items.map(\.status), [.pending])

        try store.appState.updatePlanItemStatus(id: cupId, status: .taken)
        try store.appState.refreshDailyPlan()
        XCTAssertEqual(store.planRepo.items.map(\.status), [.taken])

        try store.appState.skipPlanItem(id: cupId)
        try store.appState.refreshDailyPlan()
        XCTAssertEqual(store.planRepo.items.map(\.status), [.skipped], "a refresh put a skipped cup back in the plan")
    }

    func test_a_refresh_clears_stale_rows_and_keeps_manual_and_other_days_items() throws {
        try plan("an older id for today's cup")
        try plan("unreadable day", dayKey: "year: 2026 month: 4 day: 8")
        try plan("added by hand", source: .manual)
        try plan("another day", dayKey: "2025-01-01")
        try store.appState.refreshDailyPlan()
        XCTAssertEqual(planned, [cupId, "added by hand", "another day"].sorted())
    }

    /// In the same turn the profile is saved, as Settings does it.
    func test_taking_caffeine_out_of_the_stack_takes_the_cup_out_of_the_plan() async throws {
        try store.appState.refreshDailyPlan()
        await store.deliver()
        try setStack([])
        try store.appState.refreshDailyPlan()
        XCTAssertEqual(planned, [])
    }
}
