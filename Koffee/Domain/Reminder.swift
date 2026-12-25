import Foundation

/// Every string this app puts in front of the user from a notification, named.
///
/// K2: these were inline literals, which meant the claim one of them carried — "first coffee in 90
/// minutes for optimal cortisol alignment" — could not be asserted on by any test. Copy that cannot be
/// tested is copy that cannot be corrected. The scan is in `NoPostWakeDelayClaimTests`.
enum NotificationCopy {
    static let cutoffTitle = "Caffeine Cutoff"
    static func cutoffBody(at time: Date) -> String {
        "Avoid caffeine after \(clockTime(time)) to protect tonight's sleep."
    }

    static let cupTitle = "Time for coffee"
    static func cupBody(doseMg: Double) -> String { "\(Int(doseMg))mg caffeine scheduled now." }

    static let toleranceTitle = "Time for a caffeine break"
}

/// One notification, as it is handed to the system.
struct Notice: Equatable {
    /// What every identifier of this app's starts with.
    static let prefix = "koffee."

    let id: String
    let title: String
    let body: String
    /// The date it goes out on, or the time of day when it repeats; nil is at once.
    let at: DateComponents?
    let repeats: Bool
}

/// A reminder the app has planned: its line in the SCHEDULED list and its notification, from one value.
struct Reminder: Equatable, Identifiable {
    let label: String
    let time: Date
    let notice: Notice
    var id: String { notice.id }
}

/// The "Enable Reminders" reminders still ahead at `now`, soonest first: one for each cup, today's and
/// tomorrow's, and the caffeine cutoff, which comes every day.
///
/// K3. `referenceDoseMg` is the dose the cutoff is drawn for — the day's biggest dose at the call site, so
/// the wall is tight enough for the biggest thing actually consumed and smaller doses get more room than
/// they strictly need. Conservative in the permitted direction, never in the forbidden one.
func caffeineReminders(
    cups: [DailyPlanItemModel],
    bedtime: Date?,
    sensitivity: Sensitivity,
    metabolism: MetabolismRate,
    referenceDoseMg: Double,
    after now: Date = .distantPast,
    calendar: Calendar = DateHelper.calendar
) -> [Reminder] {
    var reminders = cups.map { cup in
        Reminder(
            label: "\(cup.compoundName) \(Int(cup.doseMg))mg",
            time: cup.scheduledTime,
            notice: Notice(
                // Its time is in the name: a cup that is moved is another notification, and the old one goes.
                id: "\(Notice.prefix)cup.\(cup.id).\(clockTime(cup.scheduledTime))",
                title: NotificationCopy.cupTitle,
                body: NotificationCopy.cupBody(doseMg: cup.doseMg),
                at: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: cup.scheduledTime),
                repeats: false
            )
        )
    }.filter { $0.time > now }

    let hours = sensitivity.hoursBeforeBedForLastDose(
        doseMg: referenceDoseMg, halfLifeHours: 5.0 * metabolism.halfLifeMultiplier
    )
    if let bedtime, var cutoff = calendar.date(byAdding: .minute, value: -Int(hours * 60), to: bedtime) {
        // The time of day and nothing else: with a year, a month and a day in it, it would come once.
        let daily = calendar.dateComponents([.hour, .minute], from: cutoff)
        if cutoff <= now { cutoff = calendar.nextDate(after: now, matching: daily, matchingPolicy: .nextTime) ?? cutoff }
        reminders.append(Reminder(
            label: "Caffeine cutoff",
            time: cutoff,
            notice: Notice(
                id: "\(Notice.prefix)cutoff",
                title: NotificationCopy.cutoffTitle,
                body: NotificationCopy.cutoffBody(at: cutoff),
                at: daily,
                repeats: true
            )
        ))
    }
    return reminders.sorted { $0.time < $1.time }
}

/// The SCHEDULED section's line: the soonest of the reminders, else a warm empty one.
func nextNudgeLine(_ reminders: [Reminder]) -> String {
    guard let next = reminders.first else { return "All quiet — your next nudge will appear here." }
    return "Next nudge: \(nudgeTime(next.time)) — \(next.label)"
}

/// A reminder's time in the pane, with its day when that is not today: the list runs into tomorrow.
func nudgeTime(_ date: Date, now: Date = DateHelper.now, calendar: Calendar = DateHelper.calendar) -> String {
    calendar.isDate(date, inSameDayAs: now) ? clockTime(date) : "tomorrow \(clockTime(date))"
}

/// A reminder's time, the same in the pane and in the notification.
func clockTime(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.dateFormat = "HH:mm"
    return formatter.string(from: date)
}
