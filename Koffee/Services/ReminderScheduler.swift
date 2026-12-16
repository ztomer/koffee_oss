import AppKit
import Combine
import UserNotifications

/// What the user has told macOS about this app's notifications.
enum NotificationPermission {
    case notAsked, allowed, denied
}

/// The part of the system's notification centre the app uses.
@MainActor
protocol ReminderCentre {
    func permission() async -> NotificationPermission
    func askPermission() async
    func pendingIDs() async -> [String]
    func add(_ notice: Notice) async throws
    func remove(_ ids: [String])
}

/// The run of caffeine days the user was last told about, kept between launches.
@MainActor
protocol ToldRun: AnyObject {
    var day: String? { get set }
}

/// Keeps the system's scheduled notifications equal to what the two switches and the day's plan say.
///
/// It hangs on the one published instant of `AppState`'s figures, which moves on every change of the
/// profile, the plan or a dose and on every new day, and books only what differs from what is booked.
@MainActor
final class ReminderScheduler {
    private static let toleranceID = "\(Notice.prefix)tolerance"

    private let appState: AppState
    private let centre: any ReminderCentre
    private let told: any ToldRun
    private var booked: [String: Notice] = [:]
    private var asked = false
    private var again = false
    private var cancellables = Set<AnyCancellable>()
    /// The sync under way. One at a time; a change that comes during it runs it once more.
    private(set) var work: Task<Void, Never>?

    init(
        appState: AppState, centre: any ReminderCentre, told: any ToldRun,
        notifications: NotificationCenter = .default
    ) {
        self.appState = appState
        self.centre = centre
        self.told = told

        appState.$figuresAt
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &cancellables)
        // The permission is changed in System Settings, and the user comes back from there.
        notifications.publisher(for: NSApplication.didBecomeActiveNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &cancellables)
    }

    private func refresh() {
        again = true
        guard work == nil else { return }
        work = Task {
            while again {
                again = false
                await sync()
            }
            work = nil
        }
    }

    private func sync() async {
        guard let before = appState.profileRepo.profile else { return }
        var permission = await centre.permission()
        if permission == .notAsked, !asked, before.notificationsEnabled || before.toleranceAlertsEnabled {
            asked = true
            await centre.askPermission()
            permission = await centre.permission()
        }
        let pending = await centre.pendingIDs()
        if appState.notificationPermission != permission { appState.notificationPermission = permission }

        // Each switch is read after the waits before it: the user may have moved it meanwhile.
        let allowed = permission == .allowed
        await book(allowed && appState.profileRepo.profile?.notificationsEnabled == true, pending: pending)
        await tellTolerance(allowed: allowed, on: appState.profileRepo.profile?.toleranceAlertsEnabled == true)
    }

    private func book(_ on: Bool, pending: [String]) async {
        // A cup whose time has just come stays: macOS may still be about to show it.
        let planned = on ? appState.reminders(after: .distantPast) : []
        let keep = Set(planned.map(\.id) + [Self.toleranceID])
        let stale = pending.filter { $0.hasPrefix(Notice.prefix) && !keep.contains($0) }
        if !stale.isEmpty { centre.remove(stale) }
        booked = booked.filter { keep.contains($0.key) }

        let now = DateHelper.now
        for reminder in planned where reminder.notice.repeats || reminder.time > now {
            if booked[reminder.id] == reminder.notice, pending.contains(reminder.id) { continue }
            if await add(reminder.notice) { booked[reminder.id] = reminder.notice }
        }
    }

    /// Once for each run of caffeine days, when it has become long enough for the alert.
    private func tellTolerance(allowed: Bool, on: Bool) async {
        guard on else {
            if told.day != nil { centre.remove([Self.toleranceID]) }
            told.day = nil
            return
        }
        guard allowed, let alert = appState.toleranceAlert else { return }
        let run = DailyPlanItemModel.dayKey(for: alert.since)
        guard told.day != run else { return }
        let notice = Notice(
            id: Self.toleranceID, title: NotificationCopy.toleranceTitle, body: alert.message, at: nil, repeats: false
        )
        if await add(notice) { told.day = run }
    }

    private func add(_ notice: Notice) async -> Bool {
        do {
            try await centre.add(notice)
            return true
        } catch {
            // The next change of a figure tries again.
            debugLog("reminder \(notice.id) was not scheduled: \(error)")
            return false
        }
    }
}

extension Notice {
    var request: UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        return UNNotificationRequest(
            identifier: id, content: content,
            trigger: at.map { UNCalendarNotificationTrigger(dateMatching: $0, repeats: repeats) }
        )
    }
}

/// The real centre. Only the app itself gets one (`forApp`): a test or a render must neither ask nor
/// schedule, and the test host runs the app's own launch.
@MainActor
final class SystemReminderCentre: NSObject, ReminderCentre, UNUserNotificationCenterDelegate {
    private let centre = UNUserNotificationCenter.current()

    static func forApp() -> SystemReminderCentre? {
        DatabaseManager.usesScratchDatabase ? nil : SystemReminderCentre()
    }

    private override init() {
        super.init()
        centre.delegate = self
    }

    func permission() async -> NotificationPermission {
        switch await centre.notificationSettings().authorizationStatus {
        case .notDetermined: return .notAsked
        case .denied: return .denied
        default: return .allowed
        }
    }

    func askPermission() async {
        do {
            _ = try await centre.requestAuthorization(options: [.alert, .sound])
        } catch {
            debugLog("notification permission: \(error)")
        }
    }

    func pendingIDs() async -> [String] {
        await centre.pendingNotificationRequests().map(\.identifier)
    }

    func add(_ notice: Notice) async throws { try await centre.add(notice.request) }

    func remove(_ ids: [String]) {
        centre.removePendingNotificationRequests(withIdentifiers: ids)
        centre.removeDeliveredNotifications(withIdentifiers: ids)
    }

    /// Without this macOS shows nothing while Koffee is in front, which is where a dose is logged.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}

@MainActor
final class StoredToldRun: ToldRun {
    private let key = "toleranceToldRun"
    var day: String? {
        get { UserDefaults.standard.string(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}
