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
        /// The wall time on the day `days` from the instant's. It is put on that day itself: 02:00 moved on
        /// from the day the clocks go forward, which has none, would come out as 03:00.
        func on(_ days: Int, _ wallTime: Date) -> Date {
            let day = calendar.date(byAdding: .day, value: days, to: instant) ?? instant
            return transposedWallTime(from: wallTime, onto: day, calendar: calendar)
        }
        let wake = on(0, wakeTime), sleep = on(0, sleepTime)

        if sleep > wake {
            self.wake = wake
            bedtime = sleep
            end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: instant)) ?? sleep
        } else if instant < sleep {
            // Still up after midnight: the day that began yesterday, and the bedtime minutes away.
            self.wake = on(-1, wakeTime)
            bedtime = sleep
            end = sleep
        } else {
            self.wake = wake
            bedtime = on(1, sleepTime)
            end = bedtime
        }
    }
}
