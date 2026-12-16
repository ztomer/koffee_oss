import Foundation

/// The waking day an instant falls in: the wake time it began with and the bedtime that ends it.
///
/// The profile stores wake and sleep as datetimes, but only their times of day mean anything, and the
/// app stays open for days. Every "at bedtime" figure and the chart's axis take their two ends from
/// here, so they move on with the clock instead of keeping the day the app was opened on.
struct WakingDay: Equatable {
    let wake: Date
    let bedtime: Date
    /// When the next waking day takes over: midnight, or the bedtime itself when that is after midnight.
    let end: Date

    init(wakeTime: Date, sleepTime: Date, at instant: Date, calendar: Calendar = DateHelper.calendar) {
        func moved(_ date: Date, days: Int) -> Date { calendar.date(byAdding: .day, value: days, to: date) ?? date }
        let wake = transposedWallTime(from: wakeTime, onto: instant, calendar: calendar)
        let sleep = transposedWallTime(from: sleepTime, onto: instant, calendar: calendar)

        if sleep > wake {
            self.wake = wake
            bedtime = sleep
            end = moved(calendar.startOfDay(for: instant), days: 1)
        } else if instant < sleep {
            // Still up after midnight: the day that began yesterday, and the bedtime minutes away.
            self.wake = moved(wake, days: -1)
            bedtime = sleep
            end = sleep
        } else {
            self.wake = wake
            bedtime = moved(sleep, days: 1)
            end = bedtime
        }
    }
}
