import XCTest
@testable import Koffee

/// What tapping a planned cup does to the plan and to the dose log.
@MainActor
final class PlanItemStatusTests: XCTestCase {
    private var store: TestDatabase!
    private var appState: AppState { store.appState }
    private let today = RenderHarness.defaultInstant

    override func setUp() async throws {
        store = try TestDatabase()
        DateHelper.pinnedNow = today
    }

    override func tearDown() async throws {
        DateHelper.pinnedNow = nil
    }

    private func plan(_ id: String, status: PlanItemStatus = .pending, compound: String = "caffeine", at time: Date? = nil) throws {
        let time = time ?? today
        try store.planRepo.save(DailyPlanItemModel(
            id: id, compoundUuid: compound, dayKey: DailyPlanItemModel.dayKey(for: time), compoundName: "Café Crème",
            doseMg: 120, status: status, scheduledTime: time
        ))
    }

    private func status(_ id: String) -> PlanItemStatus? { store.planRepo.items.first { $0.id == id }?.status }
    private var loggedIds: [String] { store.doseRepo.doses.map(\.id).sorted() }

    /// Another cup is already in the log, so "something was logged today" is never mistaken for "this was".
    func test_taking_logs_one_dose_under_the_items_id_and_skipping_removes_only_that_dose() throws {
        try store.doseRepo.addWithId(id: "another cup", timestamp: today, caffeineMg: 40)
        try plan("cup")

        try appState.updatePlanItemStatus(id: "cup", status: .taken)
        try appState.updatePlanItemStatus(id: "cup", status: .taken)
        XCTAssertEqual(status("cup"), .taken)
        XCTAssertEqual(loggedIds, ["another cup", "cup"], "a second tap must not log a second dose")
        let dose = try XCTUnwrap(store.doseRepo.doses.first { $0.id == "cup" })
        XCTAssertEqual(dose.caffeineMg, 120, "the dose is the plan item's own")
        XCTAssertEqual(dose.timestamp.timeIntervalSince(today), 0, accuracy: 0.001)

        try appState.skipPlanItem(id: "cup")
        XCTAssertEqual(status("cup"), .skipped, "a skipped item stays in the plan")
        XCTAssertEqual(loggedIds, ["another cup"])

        try appState.updatePlanItemStatus(id: "cup", status: .taken)
        XCTAssertEqual(loggedIds, ["another cup", "cup"], "a skipped item can still be taken")
    }

    func test_skipping_a_cup_never_taken_logs_and_removes_nothing() throws {
        try store.doseRepo.addWithId(id: "another cup", timestamp: today, caffeineMg: 40)
        try plan("cup")
        try appState.skipPlanItem(id: "cup")
        XCTAssertEqual(status("cup"), .skipped)
        XCTAssertEqual(loggedIds, ["another cup"])
    }

    /// The dose belongs to the item, not to the day the second tap falls on.
    func test_a_cup_taken_before_midnight_is_the_same_cup_after_it() throws {
        let lastSecond = DateHelper.startOfDay(for: today).addingTimeInterval(-1)
        DateHelper.pinnedNow = lastSecond
        try plan("late cup", at: lastSecond)
        try appState.updatePlanItemStatus(id: "late cup", status: .taken)

        DateHelper.pinnedNow = lastSecond.addingTimeInterval(2)
        XCTAssertNoThrow(try appState.updatePlanItemStatus(id: "late cup", status: .taken))
        XCTAssertEqual(loggedIds, ["late cup"])
        try appState.skipPlanItem(id: "late cup")
        XCTAssertEqual(loggedIds, [], "skipping left the dose it had logged behind")
    }

    func test_a_tap_changes_no_other_item_or_day() throws {
        let yesterday = today.addingTimeInterval(-86_400), tomorrow = today.addingTimeInterval(86_400)
        try plan("yesterday", status: .taken, at: yesterday)
        try store.doseRepo.addWithId(id: "yesterday", timestamp: yesterday, caffeineMg: 95)
        try plan("tomorrow", at: tomorrow)
        try plan("cup")
        try appState.updatePlanItemStatus(id: "cup", status: .taken)
        try appState.skipPlanItem(id: "cup")
        XCTAssertEqual(status("yesterday"), .taken)
        XCTAssertEqual(status("tomorrow"), .pending)
        XCTAssertEqual(loggedIds, ["yesterday"])
    }

    func test_only_a_tap_on_a_caffeine_item_logs_a_dose() throws {
        try plan("saved as taken", status: .taken)
        try plan("water", compound: "water")
        try appState.updatePlanItemStatus(id: "water", status: .taken)
        XCTAssertEqual(status("water"), .taken)
        XCTAssertEqual(loggedIds, [])
    }

    func test_removing_an_item_keeps_its_dose_and_a_late_tap_does_not_bring_it_back() throws {
        try plan("cup")
        try appState.updatePlanItemStatus(id: "cup", status: .taken)
        try plan("gone")
        for id in ["cup", "gone"] {
            try store.planRepo.delete(id: id)
            try appState.updatePlanItemStatus(id: id, status: .taken)
        }
        XCTAssertEqual(store.planRepo.items.map(\.id), [])
        XCTAssertEqual(loggedIds, ["cup"])
    }

    func test_the_plan_is_kept_in_time_order_under_its_own_names_and_refuses_an_unnamed_item() throws {
        try plan("later", at: today.addingTimeInterval(60))
        try plan("sooner")
        XCTAssertEqual(store.planRepo.items.map(\.id), ["sooner", "later"])
        XCTAssertEqual(store.planRepo.items.map(\.compoundName), ["Café Crème", "Café Crème"])

        let unnamed = DailyPlanItemModel(compoundUuid: "caffeine", dayKey: "2026-01-01", compoundName: "", scheduledTime: today)
        XCTAssertThrowsError(try store.planRepo.save(unnamed)) { error in
            guard case RepositoryError.validationFailed = error else { return XCTFail("\(error)") }
        }
        XCTAssertEqual(store.planRepo.items.count, 2)
    }
}
