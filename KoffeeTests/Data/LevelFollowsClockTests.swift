import AppKit
import XCTest
@testable import Koffee

/// The level, the bedtime projection and today's total are right for the time it is, with nobody logging
/// anything. They used to be worked out on an edit only, so the menu bar kept a morning's level all day,
/// and from doses since midnight only, so a cup at 23:00 was gone at 00:00.
@MainActor
final class LevelFollowsClockTests: XCTestCase {
    private final class FakeAlarm: FigureAlarm {
        private(set) var asked: [Date] = []
        private var action: (@MainActor () -> Void)?

        func ring(at date: Date, _ action: @escaping @MainActor () -> Void) {
            asked.append(date)
            self.action = action
        }

        /// The clock reaches the time last asked for.
        func goOff() {
            DateHelper.pinnedNow = asked.last
            action?()
        }
    }

    private var store: TestDatabase!
    private var alarm: FakeAlarm!
    private var clock: FigureClock!
    private let system = NotificationCenter()
    private let workspace = NotificationCenter()
    private var state: AppState { store.appState }

    override func setUp() async throws {
        try set(clock: at(9))
        store = try TestDatabase()
        try store.profileRepo.save(ProfileDayRoll.profileToStore(existing: nil, day: at(9)))
        await store.deliver()
        alarm = FakeAlarm()
        clock = FigureClock(appState: state, alarm: alarm, notifications: system, workspace: workspace)
    }

    override func tearDown() async throws {
        DateHelper.pinnedNow = nil
    }

    /// Mid-January, so no daylight-saving change falls between two of these.
    private func at(_ hour: Int, _ minute: Int = 0, day: Int = 14) throws -> Date {
        try XCTUnwrap(DateHelper.calendar.date(from: DateComponents(
            year: 2026, month: 1, day: day, hour: hour, minute: minute
        )))
    }

    private func set(clock date: Date) throws { DateHelper.pinnedNow = date }

    private func log(_ mg: Double, at time: Date) async throws {
        try store.doseRepo.add(timestamp: time, caffeineMg: mg)
        await store.deliver()
    }

    private func left(_ mg: Double, after hours: Double) -> Double { mg * pow(0.5, hours / 5) }

    // MARK: - With no edit

    func test_the_level_falls_when_the_alarm_goes_off_and_nobody_edits() async throws {
        try await log(95, at: at(9))
        XCTAssertEqual(state.currentCaffeineLevel, 95, accuracy: 0.001)
        for _ in 0..<45 { alarm.goOff() }
        XCTAssertEqual(Int(state.currentCaffeineLevel), 50)
        XCTAssertEqual(state.todayCaffeineTotal, 95, "what was drunk today does not decay")
    }

    func test_the_figures_are_right_as_soon_as_the_mac_wakes() async throws {
        try await log(95, at: at(9))
        try set(clock: at(14))
        workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        await store.deliver()
        XCTAssertEqual(state.currentCaffeineLevel, 47.5, accuracy: 0.001)
        XCTAssertEqual(state.caffeineAtBedtime, left(95, after: 14), accuracy: 0.001)
    }

    func test_a_new_day_a_moved_clock_and_a_new_time_zone_are_followed_too() async throws {
        try await log(95, at: at(9))
        let told: [Notification.Name] = [.NSCalendarDayChanged, .NSSystemClockDidChange, .NSSystemTimeZoneDidChange]
        for (hour, name) in zip(10..., told) {
            try set(clock: at(hour))
            system.post(name: name, object: nil)
            await store.deliver()
            XCTAssertEqual(state.currentCaffeineLevel, left(95, after: Double(hour - 9)), accuracy: 0.001, name.rawValue)
        }
    }

    // MARK: - Across midnight

    func test_midnight_restarts_todays_total_and_nothing_else() async throws {
        try set(clock: at(23))
        try await log(95, at: at(23))
        XCTAssertEqual(state.todayCaffeineTotal, 95)

        try set(clock: at(0, day: 15))
        state.followClock()
        XCTAssertEqual(state.currentCaffeineLevel, left(95, after: 1), accuracy: 0.001, "the cup of an hour ago is gone")
        XCTAssertEqual(state.todayCaffeineTotal, 0)
        XCTAssertEqual(state.todaySummary.doseCount, 0)
        // Tonight's bedtime now, where the cup has a day behind it and the new day's planned one has 16 hours.
        XCTAssertEqual(state.wakingDay.bedtime, try at(23, day: 15))
        XCTAssertEqual(state.caffeineAtBedtime, left(95, after: 24) + left(95, after: 16), accuracy: 0.001)
    }

    func test_a_new_day_gets_its_plan_and_its_bedtime_without_a_launch() async throws {
        try set(clock: at(0, day: 15))
        state.followClock()
        XCTAssertEqual(store.planRepo.items.map(\.scheduledTime), [try at(7, day: 15)])
        XCTAssertEqual([state.wakingDay.wake, state.wakingDay.bedtime], [try at(7, day: 15), try at(23, day: 15)])

        // Once a day: a cup the user skips stays skipped at the next figure change.
        let cup = try XCTUnwrap(store.planRepo.items.first)
        try state.skipPlanItem(id: cup.id)
        try set(clock: at(1, day: 15))
        state.followClock()
        XCTAssertEqual(store.planRepo.items.map(\.status), [.skipped])
    }

    /// Bed at 01:00: at half past midnight the bedtime is half an hour away, not a day and a half hour.
    func test_a_bedtime_after_midnight_stays_tonights_until_it_has_passed() throws {
        let wake = try at(9), sleep = try at(1)
        let up = WakingDay(wakeTime: wake, sleepTime: sleep, at: try at(0, 30, day: 15))
        XCTAssertEqual([up.wake, up.bedtime, up.end], [try at(9), try at(1, day: 15), try at(1, day: 15)])
        let after = WakingDay(wakeTime: wake, sleepTime: sleep, at: up.end)
        XCTAssertEqual([after.wake, after.bedtime, after.end], [try at(9, day: 15), try at(1, day: 16), try at(1, day: 16)])
    }

    /// Bed at 01:00 again: the new day's plan is made at midnight, and its cups are after tonight's bedtime.
    func test_tomorrows_cup_is_not_in_tonights_figures() async throws {
        try await log(95, at: at(14))
        var profile = try XCTUnwrap(store.profileRepo.profile)
        profile.sleepTime = try at(1)
        try state.saveProfile(profile)
        try set(clock: at(23))
        state.followClock()
        let free = try XCTUnwrap(state.caffeineFreeAt)
        try set(clock: at(0, 5, day: 15))
        state.followClock()
        XCTAssertEqual(store.planRepo.items.map(\.scheduledTime), [try at(7, day: 15)])
        XCTAssertEqual(try XCTUnwrap(state.caffeineFreeAt).timeIntervalSince(free), 0, accuracy: 1)
    }

    /// 02:00 does not exist on the day the clocks go forward; the bedtime that ends that day is the next one's.
    func test_the_day_the_clocks_go_forward_moves_no_bedtime() throws {
        var newYork = Calendar(identifier: .gregorian)
        newYork.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        func date(_ day: Int, _ hour: Int) throws -> Date {
            try XCTUnwrap(newYork.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour)))
        }
        let waking = WakingDay(
            wakeTime: try date(1, 10), sleepTime: try date(1, 2), at: try date(8, 14), calendar: newYork
        )
        XCTAssertEqual(waking.bedtime, try date(9, 2))
    }

    /// Havana's clocks go forward at midnight, so 8 March 2026 starts at 01:00 and a day back from it must not.
    func test_a_run_of_days_goes_through_a_midnight_the_clocks_skip() async throws {
        let zone = NSTimeZone.default
        defer { NSTimeZone.default = zone }
        NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: "America/Havana"))
        func march(_ day: Int, _ hour: Int) throws -> Date {
            try XCTUnwrap(DateHelper.calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour)))
        }
        try set(clock: march(9, 10))
        for day in 6...9 { try await log(95, at: march(day, 9)) }
        XCTAssertEqual(state.toleranceAlert?.daysConsecutive, 4)
    }

    /// The reminders pane lists what is ahead, so a reminder's own time changes it, with no caffeine about.
    func test_the_alarm_goes_off_at_the_next_reminder_too() throws {
        let cutoff = try XCTUnwrap(state.reminders().first).time
        state.updateCaffeineLevels()
        XCTAssertEqual(state.currentCaffeineLevel, 0)
        XCTAssertEqual(state.nextFigureChange, cutoff)
        XCTAssertEqual(alarm.asked.last, cutoff)
        alarm.goOff()
        XCTAssertFalse(state.reminders().contains { $0.time == cutoff })
    }

    /// The history row's figure, from the same funnel: the evening before counts in it as well.
    func test_a_past_days_bedtime_counts_the_evening_before() async throws {
        try await log(100, at: at(22, day: 12))
        try await log(50, at: at(8, day: 13))
        XCTAssertEqual(
            state.loggedBedtimeCaffeine(for: try at(12, day: 13)),
            left(100, after: 25) + left(50, after: 15), accuracy: 0.001
        )
    }

    // MARK: - One level everywhere

    func test_the_menu_bar_the_sidebar_the_tank_and_the_chart_show_one_level() async throws {
        let menuBar = MenuBarManager()
        menuBar.bind(appState: state)
        try await log(200, at: at(9))
        // Between two of the curve's half-hour samples, and before the wake time of the next day.
        for instant in [try at(13, 10), try at(3, 10, day: 15)] {
            try set(clock: instant)
            state.followClock()
            await store.deliver()

            let hours = instant.timeIntervalSince(try at(9)) / 3600
            let level = state.currentCaffeineLevel
            XCTAssertEqual(level, left(200, after: hours), accuracy: 0.001)
            let engine = SharedPhysicsEngine()
            let tank = DashboardView(
                appState: state, columnVisibility: .constant(.all), physicsEngine: engine, window: nil
            )
            XCTAssertEqual(tank.timeline.currentCaffeine, level, accuracy: 0.001)
            XCTAssertEqual(tank.fillRatio * 400, level, accuracy: 0.001)
            XCTAssertEqual(MainSplitView(appState: state, sharedPhysicsEngine: engine).currentCaffeine, level)
            XCTAssertEqual(menuBar.currentLevel, level)
            XCTAssertEqual(tank.timeline.bedtimeCaffeineLevel, state.caffeineAtBedtime, accuracy: 0.001)
            XCTAssertEqual(menuBar.status.bedtimeMg, state.caffeineAtBedtime)
        }
    }

    /// A cup from last night raises the curve but is not what opens this morning's focus window.
    func test_the_focus_window_is_opened_by_todays_first_cup() throws {
        let doses = [(try at(22, day: 13), 100.0), (try at(8), 100.0)]
        let window = try XCTUnwrap(calculateOptimalFocusWindow(doses: doses, from: at(0)))
        XCTAssertGreaterThanOrEqual(window.start, try at(8))
        XCTAssertNil(calculateOptimalFocusWindow(doses: [doses[0]], from: try at(0)))

        // Bed at 02:00, up at 10:00: the cup at half past midnight was still yesterday's.
        let chart = CaffeineTimelineChart(
            doses: [Dose(time: try at(0, 30), amount: 100), Dose(time: try at(11), amount: 150)],
            wakeTime: try at(10), sleepTime: try at(2, day: 15), safeLimit: 50, metabolism: .medium
        )
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(chart.focusWindow).start, try at(11))
    }

    func test_a_slow_metabolism_keeps_the_focus_window_open_longer() throws {
        let cup = [(try at(8), 120.0)]
        let window = { (rate: MetabolismRate) in
            try XCTUnwrap(calculateOptimalFocusWindow(doses: cup, metabolism: rate))
        }
        XCTAssertLessThan(try window(.fast).end, try window(.medium).end)
        XCTAssertLessThan(try window(.medium).end, try window(.slow).end)
        XCTAssertLessThan(try window(.fast).peakLevel, try window(.slow).peakLevel)

        let chart = CaffeineTimelineChart(
            doses: [Dose(time: try at(8), amount: 120)],
            wakeTime: try at(7), sleepTime: try at(23), safeLimit: 50, metabolism: .slow
        )
        XCTAssertEqual(chart.focusWindow?.end, try window(.slow).end)
    }

    // MARK: - No faster than the figure

    func test_the_alarm_is_set_for_the_moment_the_shown_figure_changes() async throws {
        try await log(95.5, at: at(9))
        for _ in 0..<30 {
            let shown = Int(state.currentCaffeineLevel)
            let next = try XCTUnwrap(alarm.asked.last)
            try set(clock: next.addingTimeInterval(-1))
            state.updateCaffeineLevels()
            XCTAssertEqual(Int(state.currentCaffeineLevel), shown, "a wake-up for a figure that had not changed")
            alarm.goOff()
            XCTAssertEqual(Int(state.currentCaffeineLevel), shown - 1)
        }
    }

    func test_with_no_caffeine_and_no_reminder_left_today_the_next_alarm_is_midnight() throws {
        alarm.goOff()
        XCTAssertEqual(alarm.asked.last, try at(0, day: 15))
    }

    /// 95 mg at 09:00 is 13 mg at midnight: a wake-up for each milligram, one for the cutoff's reminder and
    /// one for midnight, no more.
    func test_a_day_costs_one_wake_up_for_each_milligram_lost() async throws {
        try await log(95, at: at(9))
        var rings = 0
        while DateHelper.now < (try at(0, day: 15)), rings < 1000 {
            alarm.goOff()
            rings += 1
        }
        XCTAssertEqual(rings, 95 - Int(left(95, after: 15)) + 2)
    }

    func test_the_alarm_is_set_for_a_cup_that_is_still_ahead() async throws {
        try store.planRepo.save(DailyPlanItemModel(
            id: "ahead", compoundUuid: "caffeine", dayKey: DailyPlanItemModel.dayKey(for: at(15)),
            compoundName: "Caffeine", doseMg: 95, source: .manual, scheduledTime: at(15)
        ))
        await store.deliver()
        XCTAssertEqual(alarm.asked.last, try at(15))
        alarm.goOff()
        XCTAssertEqual(state.currentCaffeineLevel, 0, "a cup nobody ticked is not drunk (ruling 1385)")
        XCTAssertEqual(state.caffeineAtBedtime, 0)
    }
}
