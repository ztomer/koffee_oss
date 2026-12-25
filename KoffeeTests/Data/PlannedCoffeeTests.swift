import XCTest
@testable import Koffee

/// A planned coffee nobody ticked is not in the body: once its time has passed it counts in no figure, and
/// until then it counts for the bedtime and is drawn as planned (owner, ruling 1385, 2026-12-24).
@MainActor
final class PlannedCoffeeTests: XCTestCase {
    private var store: TestDatabase!
    private var state: AppState { store.appState }

    /// An empty store with the day's one planned cup, 95 mg at 07:00, seen a minute before it.
    override func setUp() async throws {
        DateHelper.pinnedNow = at(6, 59)
        store = try TestDatabase()
        try store.profileRepo.save(ProfileDayRoll.profileToStore(existing: nil, day: at(6, 59)))
        try state.refreshDailyPlan()
        await store.deliver()
    }

    override func tearDown() async throws {
        DateHelper.pinnedNow = nil
    }

    private func at(_ hour: Int, _ minute: Int = 0, day: Int = 14) -> Date {
        DateHelper.calendar.date(from: DateComponents(year: 2026, month: 1, day: day, hour: hour, minute: minute))!
    }

    private func move(to date: Date) async {
        DateHelper.pinnedNow = date
        state.followClock()
        await store.deliver()
    }

    private func left(_ mg: Double, after hours: Double) -> Double { mg * pow(0.5, hours / 5) }

    private var chart: CaffeineTimelineChart {
        DashboardView(
            appState: state, columnVisibility: .constant(.all), physicsEngine: SharedPhysicsEngine(), window: nil
        ).timeline
    }

    private var toolbar: MainSplitView {
        MainSplitView(appState: state, sharedPhysicsEngine: SharedPhysicsEngine())
    }

    // MARK: - Its time has passed

    func test_a_planned_cup_nobody_drank_is_in_no_figure_from_its_own_minute_on() async throws {
        for passed in [at(7), at(7, 1), at(12)] {
            await move(to: passed)
            XCTAssertEqual(state.currentCaffeineLevel, 0, "\(passed)")
            XCTAssertEqual(state.caffeineAtBedtime, 0, "\(passed)")
            XCTAssertNil(state.caffeineFreeAt)
            XCTAssertEqual(state.todayCaffeineTotal, 0, "the ring")
            XCTAssertEqual(toolbar.currentCaffeine, 0, "the pill")
            XCTAssertEqual(toolbar.pendingCaffeineTotal, 0, "the pill still plans a cup that has been")

            XCTAssertEqual(chart.currentCaffeine, 0)
            XCTAssertEqual(chart.bedtimeCaffeineLevel, 0)
            XCTAssertNil(chart.peakInstant)
            XCTAssertNil(chart.focusWindow)
            XCTAssertEqual(chart.drunkCurve.map(\.mg).max(), 0, "the line itself, not only its label")
            XCTAssertEqual(chart.plannedCurve, [])
        }
    }

    func test_yesterdays_undrunk_cup_does_not_come_back_after_midnight() async throws {
        try store.profileRepo.save({
            var profile = try XCTUnwrap(store.profileRepo.profile)
            profile.stackCompounds = []
            return profile
        }())
        await move(to: at(0, 1, day: 15))
        XCTAssertEqual(store.planRepo.items.map(\.status), [.pending], "yesterday's row, and no new one")
        XCTAssertEqual(state.currentCaffeineLevel, 0)
        XCTAssertEqual(state.caffeineAtBedtime, 0)
    }

    /// Only the figures leave it out: it can still be ticked, and then it counts once, from the tick.
    func test_the_missed_cup_stays_in_the_plan_and_counts_from_when_it_is_ticked() async throws {
        await move(to: at(7, 30))
        let cup = try XCTUnwrap(state.pendingPlanItemsTodayByCompound("caffeine").first)
        XCTAssertEqual(state.pendingPlanItemsToday, [cup])
        try state.updatePlanItemStatus(id: cup.id, status: .taken)
        await store.deliver()
        XCTAssertEqual(state.currentCaffeineLevel, 95, accuracy: 0.001)
        XCTAssertEqual(state.caffeineAtBedtime, left(95, after: 15.5), accuracy: 0.001)
        XCTAssertEqual(state.activeDoses.map(\.time), [at(7, 30)])
    }

    // MARK: - It is still to come

    func test_a_cup_still_to_come_counts_for_the_bedtime_and_not_now() async throws {
        XCTAssertEqual(state.currentCaffeineLevel, 0)
        XCTAssertEqual(state.caffeineAtBedtime, left(95, after: 16), accuracy: 0.001)
        XCTAssertEqual(toolbar.pendingCaffeineTotal, 95)
        XCTAssertEqual(state.nextFigureChange, at(7), "an open window would keep the cup")
    }

    /// Two lines: what was drunk goes on as if no cup came, and the planned one leaves it at the cup's time.
    func test_the_chart_draws_the_coming_cup_apart_from_what_was_drunk() async throws {
        try store.doseRepo.add(timestamp: at(8), caffeineMg: 100)
        try store.planRepo.save(DailyPlanItemModel(
            id: "second", compoundUuid: "caffeine", dayKey: DailyPlanItemModel.dayKey(for: at(13, 10)),
            compoundName: "Caffeine", doseMg: 95, source: .manual, scheduledTime: at(13, 10)
        ))
        await move(to: at(9))

        let drunk = Dictionary(uniqueKeysWithValues: chart.drunkCurve.map { ($0.time, $0.mg) })
        XCTAssertEqual(try XCTUnwrap(drunk[at(13)]), left(100, after: 5), accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(drunk[at(18)]), left(100, after: 10), accuracy: 0.001)

        let planned = chart.plannedCurve
        XCTAssertEqual(planned.prefix(2).map(\.time), [at(13, 10), at(13, 10)], "it leaves the line where the cup is")
        let before = left(100, after: 5 + 1.0 / 6)
        XCTAssertEqual(planned[0].mg, before, accuracy: 0.001)
        XCTAssertEqual(planned[1].mg, before + 95, accuracy: 0.001)
        XCTAssertEqual(planned[2].time, at(13, 30))
        XCTAssertEqual(planned.last?.time, chart.drunkCurve.last?.time)
        let evening = try XCTUnwrap(planned.first { $0.time == at(18) })
        XCTAssertEqual(evening.mg, left(100, after: 10) + left(95, after: 4 + 5.0 / 6), accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(chart.maxYValue, before + 95, "the top of the planned line is cut off")
    }
}
