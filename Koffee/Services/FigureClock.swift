import AppKit
import Combine

/// One wake-up at a wall-clock time. A new one replaces the last.
@MainActor
protocol FigureAlarm: AnyObject {
    func ring(at date: Date, _ action: @escaping @MainActor () -> Void)
}

/// Keeps the published figures level with the clock.
///
/// `AppState` works its figures out for one instant and says when the first of them is next a different
/// number (`nextFigureChange`). This rings then and not before: every two minutes or so with a fresh
/// coffee in, once a day with nothing left. A sleep, a new day and a moved clock or time zone are told by
/// the system, and the figures are worked out again at once.
@MainActor
final class FigureClock {
    private var cancellables = Set<AnyCancellable>()

    init(
        appState: AppState,
        alarm: any FigureAlarm = WallClockAlarm(),
        notifications: NotificationCenter = .default,
        workspace: NotificationCenter = NSWorkspace.shared.notificationCenter
    ) {
        for (center, name) in [
            (notifications, Notification.Name.NSCalendarDayChanged),
            (notifications, .NSSystemClockDidChange),
            (notifications, .NSSystemTimeZoneDidChange),
            (workspace, NSWorkspace.didWakeNotification)
        ] {
            center.publisher(for: name)
                .receive(on: DispatchQueue.main)
                .sink { [weak appState] _ in appState?.followClock() }
                .store(in: &cancellables)
        }

        appState.$nextFigureChange
            .sink { [weak appState] next in
                alarm.ring(at: next) { appState?.followClock() }
            }
            .store(in: &cancellables)
    }
}

/// The real alarm: a timer set on the wall clock, so the hours a Mac sleeps count.
@MainActor
final class WallClockAlarm: FigureAlarm {
    private var timer: (any DispatchSourceTimer)?

    func ring(at date: Date, _ action: @escaping @MainActor () -> Void) {
        timer?.cancel()
        let seconds = date.timeIntervalSince1970
        let due = DispatchWallTime(timespec: timespec(
            tv_sec: Int(seconds), tv_nsec: Int(seconds.truncatingRemainder(dividingBy: 1) * 1e9)
        ))
        let timer = DispatchSource.makeTimerSource(queue: .main)
        // Never sooner than a second from now, whatever the time asked for.
        timer.schedule(wallDeadline: max(due, .now() + 1), leeway: .seconds(1))
        timer.setEventHandler { MainActor.assumeIsolated { action() } }
        timer.resume()
        self.timer = timer
    }
}
