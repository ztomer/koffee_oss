import AppKit
import UserNotifications
import XCTest
@testable import Koffee

/// The two switches of the Notifications pane do what they say. They used to ask for the permission and
/// schedule nothing; the code that was to schedule had no caller.
@MainActor
final class ReminderSchedulerTests: XCTestCase {
    /// Keeps what it is given the way macOS does: one notification for each identifier, the last one wins.
    private final class FakeCentre: ReminderCentre {
        var answer = NotificationPermission.allowed
        var state = NotificationPermission.allowed
        var refuses = false
        private(set) var pending: [String: Notice] = [:]
        private(set) var shown: [Notice] = []
        private(set) var removed: [String] = []
        private(set) var added = 0
        private(set) var asks = 0
        /// What the user does while macOS is taking a reminder.
        var meanwhile: (() -> Void)?

        func permission() async -> NotificationPermission { state }
        func askPermission() async { asks += 1; state = answer }
        func pendingIDs() async -> [String] { Array(pending.keys) }
        func remove(_ ids: [String]) {
            removed += ids
            for id in ids { pending[id] = nil }
        }
        func add(_ notice: Notice) async throws {
            if refuses { throw CancellationError() }
            added += 1
            meanwhile?()
            if notice.at == nil { shown.append(notice) } else { pending[notice.id] = notice }
        }
        func plant(_ id: String) { pending[id] = Notice(id: id, title: "", body: "", at: .init(hour: 1), repeats: true) }

        /// When each comes next, as `UNCalendarNotificationTrigger.nextTriggerDate` has it but after any
        /// date: a date with its year in it comes then or never, repeating or not.
        func dates(after: Date) -> [Date] {
            let calendar = DateHelper.calendar
            return pending.values.compactMap { notice in
                guard let parts = (notice.request.trigger as? UNCalendarNotificationTrigger)?.dateComponents else { return nil }
                guard parts.year != nil else {
                    return calendar.nextDate(after: after, matching: parts, matchingPolicy: .nextTime)
                }
                return calendar.date(from: parts).flatMap { $0 > after ? $0 : nil }
            }.sorted()
        }
    }

    private final class FakeToldRun: ToldRun { var day: String? }

    private var store: TestDatabase!
    private var centre: FakeCentre!
    private var told: FakeToldRun!
    private var scheduler: ReminderScheduler?
    private let system = NotificationCenter()
    private var state: AppState { store.appState }

    override func setUp() async throws {
        DateHelper.pinnedNow = at(6)
        store = try TestDatabase()
        var profile = ProfileDayRoll.profileToStore(existing: nil, day: at(6))
        profile.stackCompounds = []
        try store.profileRepo.save(profile)
        centre = FakeCentre()
        told = FakeToldRun()
    }

    override func tearDown() async throws {
        DateHelper.pinnedNow = nil
    }

    private func at(_ hour: Int, _ minute: Int = 0, day: Int = 14) -> Date {
        DateHelper.calendar.date(from: DateComponents(year: 2026, month: 1, day: day, hour: hour, minute: minute))!
    }

    private func launch() async {
        scheduler = ReminderScheduler(appState: state, centre: centre, told: told, notifications: system)
        await settle()
    }

    /// Lets the stored rows reach the app and the scheduler finish with them.
    private func settle() async {
        await store.deliver()
        await scheduler?.work?.value
    }

    private func move(to date: Date) async {
        DateHelper.pinnedNow = date
        state.followClock()
        await settle()
    }

    private func change(_ update: (inout UserProfileModel) -> Void) async throws {
        var profile = try XCTUnwrap(store.profileRepo.profile)
        update(&profile)
        try state.saveProfile(profile)
        await settle()
    }

    private func plan(_ id: String, at time: Date) throws {
        try store.planRepo.save(DailyPlanItemModel(
            id: id, compoundUuid: "caffeine", dayKey: DailyPlanItemModel.dayKey(for: time),
            compoundName: "Caffeine", doseMg: 95, source: .manual, scheduledTime: time
        ))
    }

    private func drink(_ mg: Double = 95, on days: ClosedRange<Int>) async throws {
        for day in days { try store.doseRepo.add(timestamp: at(8, day: day), caffeineMg: mg) }
        await settle()
    }

    // MARK: - What is scheduled

    func test_two_planned_cups_and_the_cutoff_are_three_reminders_at_the_panes_times() async throws {
        try plan("first", at: at(7))
        try plan("second", at: at(13, 30))
        await launch()
        XCTAssertEqual(centre.dates(after: at(6)), [at(7), at(13, 30), at(18, 23)])
        XCTAssertEqual(state.reminders().map(\.time), centre.dates(after: at(6)), "the pane lists other times")
        XCTAssertEqual(nextNudgeLine(state.reminders()), "Next nudge: 07:00 — Caffeine 95mg")
    }

    func test_the_cutoff_comes_the_next_day_too_and_a_cup_once() async throws {
        try plan("cup", at: at(13))
        await launch()
        let triggers = centre.pending.mapValues { $0.request.trigger as? UNCalendarNotificationTrigger }
        XCTAssertEqual(triggers.values.filter { $0?.repeats == true }.count, 1)
        // With no launch in between.
        XCTAssertEqual(centre.dates(after: at(0, day: 15)), [at(18, 23, day: 15)])
        XCTAssertEqual(centre.dates(after: at(0, day: 20)), [at(18, 23, day: 20)])
    }

    func test_a_cup_whose_time_has_passed_is_not_ahead() async throws {
        try plan("cup", at: at(7))
        await launch()
        let before = centre.pending
        // At its minute macOS may still be about to show it, so it is not taken back.
        await move(to: at(7))
        XCTAssertEqual(centre.pending, before)
        XCTAssertEqual(state.reminders().map(\.label), ["Caffeine cutoff"])
        await move(to: at(19))
        XCTAssertEqual(state.reminders().map(\.time), [at(18, 23, day: 15)], "today's cutoff has been; the next is tomorrow's")
    }

    // MARK: - Tomorrow's cup, which has no plan yet

    /// Today's plan is made after midnight, and closing the window quits the app: with Koffee closed or the
    /// Mac asleep from then to the cup, a reminder that waited for the plan never came.
    func test_tomorrows_cup_is_booked_the_evening_before() async throws {
        try await change { $0.stackCompounds = ["caffeine"] }
        await move(to: at(20))
        await launch()
        XCTAssertEqual(centre.dates(after: at(20)), [at(7, day: 15), at(18, 23, day: 15)])
        XCTAssertEqual(state.reminders().map(\.time), centre.dates(after: at(20)), "the pane lists other times")
        XCTAssertEqual(nextNudgeLine(state.reminders()), "Next nudge: tomorrow 07:00 — Caffeine 95mg")
        // A reminder and nothing else: no row in the plan, no dose in tonight's figures.
        XCTAssertEqual(store.planRepo.items, [])
        XCTAssertEqual(state.activeDoses.count, 0)
    }

    func test_the_new_days_plan_keeps_the_reminder_booked_the_evening_before() async throws {
        try await change { $0.stackCompounds = ["Caffeine"] }
        await move(to: at(20))
        await launch()
        let booked = centre.pending, added = centre.added

        await move(to: at(0, day: 15))
        XCTAssertEqual(store.planRepo.items.map(\.scheduledTime), [at(7, day: 15)])
        let days = [at(7, day: 15), at(18, 23, day: 15), at(7, day: 16)]
        XCTAssertEqual(state.reminders().map(\.time), days)
        XCTAssertEqual(centre.pending.filter { booked.keys.contains($0.key) }, booked)
        XCTAssertEqual(centre.pending.count, 3, "a cup is booked twice")
        XCTAssertEqual(centre.added, added + 1, "only the day after's is new")

        await launch()
        XCTAssertEqual(centre.pending.count, 3, "a launch books a cup again under another name")
    }

    func test_a_changed_wake_time_moves_tomorrows_cup() async throws {
        try await change { $0.stackCompounds = ["caffeine"] }
        await move(to: at(20))
        await launch()
        try await change { $0.wakeTime = self.at(8, 30) }
        XCTAssertEqual(centre.dates(after: at(20)), [at(8, 30, day: 15), at(18, 23, day: 15)])
    }

    func test_tomorrows_cup_needs_caffeine_in_the_stack_and_the_switch_on() async throws {
        try await change { $0.stackCompounds = ["caffeine"] }
        await move(to: at(20))
        await launch()
        try await change { $0.notificationsEnabled = false }
        XCTAssertEqual(centre.pending, [:])
        try await change { $0.notificationsEnabled = true; $0.stackCompounds = [] }
        XCTAssertEqual(centre.dates(after: at(20)), [at(18, 23, day: 15)])
    }

    /// A clock set back over midnight, as on a flight west: tomorrow's plan is made and its cup answered.
    func test_a_cup_already_skipped_is_not_booked_as_tomorrows() async throws {
        try await change { $0.stackCompounds = ["caffeine"] }
        await move(to: at(0, 10, day: 15))
        try state.skipPlanItem(id: try XCTUnwrap(store.planRepo.items.first).id)
        await move(to: at(22))
        await launch()
        XCTAssertEqual(centre.dates(after: at(22)), [at(18, 23, day: 15)])
    }

    // MARK: - What moves them

    func test_a_dose_the_profile_and_the_plan_each_reschedule() async throws {
        try plan("cup", at: at(13))
        await launch()
        XCTAssertEqual(centre.dates(after: at(6)), [at(13), at(18, 23)])

        try await change { $0.sleepTime = self.at(22) }
        XCTAssertEqual(centre.dates(after: at(6)), [at(13), at(17, 23)], "an earlier bedtime")

        try await drink(200, on: 14...14)
        XCTAssertEqual(centre.dates(after: at(6)), [at(12), at(13)], "a 200 mg dose needs ten hours")

        try plan("cup", at: at(14))
        await settle()
        XCTAssertEqual(centre.dates(after: at(6)), [at(12), at(14)], "a cup that moved left its old reminder")

        try state.skipPlanItem(id: "cup")
        await settle()
        XCTAssertEqual(centre.dates(after: at(6)), [at(12)])
    }

    func test_a_change_that_moves_no_reminder_books_nothing() async throws {
        await launch()
        let added = centre.added
        await move(to: at(9))
        XCTAssertEqual(centre.added, added)
    }

    func test_a_reminder_macos_did_not_take_is_tried_again() async throws {
        centre.refuses = true
        await launch()
        XCTAssertEqual(centre.pending, [:])
        centre.refuses = false
        await move(to: at(7))
        XCTAssertEqual(centre.pending.count, 1)
    }

    // MARK: - The switches

    func test_the_reminder_switch_takes_back_its_own_reminders_and_returns_them() async throws {
        centre.plant("koffee.caffeine.reminder")
        centre.plant("another app's")
        try plan("cup", at: at(13))
        await launch()
        XCTAssertEqual(centre.dates(after: at(6)).count, 3, "an identifier no version uses now is cleared")

        try await change { $0.notificationsEnabled = false }
        XCTAssertEqual(Array(centre.pending.keys), ["another app's"])
        try await change { $0.notificationsEnabled = true }
        XCTAssertEqual(centre.pending.count, 3)
    }

    func test_the_tolerance_switch_tells_once_for_each_run_of_days() async throws {
        try await drink(on: 11...13)
        await launch()
        XCTAssertEqual(centre.shown, [])
        try await drink(on: 14...14)
        XCTAssertEqual(centre.shown.map(\.body), [try XCTUnwrap(state.toleranceAlert).message])

        // Not at the next figure, not the next day of the same run, not at the next launch.
        await move(to: at(9, day: 15))
        try await drink(on: 15...15)
        await launch()
        XCTAssertEqual(centre.shown.count, 1)

        await move(to: at(9, day: 20))
        try await drink(on: 17...20)
        XCTAssertEqual(centre.shown.count, 2, "another run is another alert")
    }

    func test_the_tolerance_switch_off_tells_nothing_and_takes_the_alert_back() async throws {
        try await change { $0.toleranceAlertsEnabled = false }
        try await drink(on: 11...14)
        await launch()
        XCTAssertEqual(centre.shown, [])
        XCTAssertEqual(centre.pending.count, 1, "the other switch's cutoff stays")

        try await change { $0.toleranceAlertsEnabled = true }
        XCTAssertEqual(centre.shown.count, 1)
        try await change { $0.toleranceAlertsEnabled = false }
        XCTAssertEqual(centre.removed, centre.shown.map(\.id))
    }

    func test_a_switch_turned_off_while_the_others_are_booked_is_off() async throws {
        try await drink(on: 11...14)
        centre.meanwhile = { [store] in
            guard var profile = store?.profileRepo.profile, profile.toleranceAlertsEnabled else { return }
            profile.toleranceAlertsEnabled = false
            try? store?.profileRepo.save(profile)
        }
        await launch()
        XCTAssertEqual(centre.shown, [])
    }

    /// In the turn of the write, before the published copies follow: a sync may be running just then.
    func test_the_reminders_are_the_stores_not_a_copy_a_turn_old() async throws {
        await launch()
        try plan("cup", at: at(9))
        try store.doseRepo.add(timestamp: at(6), caffeineMg: 200)
        XCTAssertEqual(state.reminders().map(\.time), [at(9), at(13)])
    }

    /// The run is counted to its first day, however long: a count that stops at 30 starts a new run daily.
    func test_a_long_run_is_still_one_run() async throws {
        for back in 0..<45 {
            let day = try XCTUnwrap(DateHelper.calendar.date(byAdding: .day, value: -back, to: at(5)))
            try store.doseRepo.add(timestamp: day, caffeineMg: 95)
        }
        await launch()
        XCTAssertEqual(state.toleranceAlert?.daysConsecutive, 45)
        await move(to: at(6, day: 15))
        try await drink(on: 15...15)
        XCTAssertEqual(centre.shown.count, 1)
    }

    // MARK: - The permission

    func test_macos_is_asked_once_and_only_for_a_switch_that_is_on() async throws {
        centre.state = .notAsked
        centre.answer = .denied
        try await change { $0.notificationsEnabled = false; $0.toleranceAlertsEnabled = false }
        await launch()
        XCTAssertEqual(centre.asks, 0)

        try await change { $0.notificationsEnabled = true }
        await move(to: at(7))
        XCTAssertEqual(centre.asks, 1)
        XCTAssertEqual(state.notificationPermission, .denied)
        XCTAssertEqual(centre.pending, [:])
    }

    func test_a_denied_permission_is_said_in_the_pane_until_it_is_given() async throws {
        centre.state = .denied
        try await drink(on: 11...14)
        await launch()
        XCTAssertEqual(state.notificationPermission, .denied)
        XCTAssertEqual(centre.added, 0)

        // The user allows it in System Settings and comes back.
        centre.state = .allowed
        system.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        await settle()
        XCTAssertEqual(state.notificationPermission, .allowed)
        XCTAssertEqual(centre.pending.count, 1)
        XCTAssertEqual(centre.shown.count, 1, "the alert it could not give before")
    }

    func test_the_pane_is_another_picture_when_macos_denies_it() throws {
        let allowed = try RenderHarness.render(.notifications, at: RenderHarness.defaultInstant)
        let denied = try RenderHarness.render(.notificationsDenied, at: RenderHarness.defaultInstant)
        XCTAssertNotEqual(allowed.tiffRepresentation, denied.tiffRepresentation)
    }

    /// This process runs the app's own launch, over the user's own notification permission.
    func test_a_test_run_gets_no_system_centre() {
        XCTAssertNil(SystemReminderCentre.forApp())
    }
}
