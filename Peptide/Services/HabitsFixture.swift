#if DEBUG
import Foundation

/// Screenshot runs only. The demo seed has no habits, so the Habits tab
/// and its editor would only ever be captured empty. `--habits-fixture`
/// gives four habits with eight weeks of history: a daily one reminded
/// half an hour before bed, a countable one, one on weekdays and one a
/// few times a week, with Stretch done at a steady time shortly before
/// bed so a reminder suggestion shows. Floss was let go yesterday with
/// "Not today" and water was done today as the 2-minute version. Beside
/// them, three reminders (see `lifeReminders`), and work hours with a
/// bedtime so "before bed" has a time to show.
enum HabitsFixture {
    static var isRequested: Bool {
        ProcessInfo.processInfo.arguments.contains("--habits-fixture")
            && UserDefaults.standard.bool(forKey: "com.peptidesai.app.screenshotMode.enabled")
    }

    static func habits(now: Date = Date(), calendar: Calendar = .current) -> [Habit] {
        let start = calendar.date(byAdding: .day, value: -60, to: now) ?? now
        return [
            Habit(name: "Floss before bed", iconSymbol: "moon.zzz.fill", tintHex: 0x6B8AFF,
                  reminderTime: Habit.reminderTime(hour: 20, minute: 0), reminderAnchor: .beforeBed(minutes: 30),
                  category: .health,
                  createdAt: start, sortIndex: 0),
            Habit(name: "Drink water", iconSymbol: "drop.fill", tintHex: 0x4CB8C4, targetValue: 8,
                  reminderTime: Habit.reminderTime(hour: 13, minute: 0), category: .health,
                  createdAt: start, sortIndex: 1),
            Habit(name: "Stretch", iconSymbol: "figure.cooldown", tintHex: 0x5BC489,
                  schedule: .weekdays(Set(HabitWeekday.weekdays)), category: .fitness,
                  createdAt: start, sortIndex: 2),
            Habit(name: "Read 20 pages", iconSymbol: "book.fill", tintHex: 0xD4A844,
                  schedule: .timesPerWeek(3), category: .learning,
                  createdAt: start, sortIndex: 3),
        ]
    }

    /// Monday to Friday, eight to five, a quarter of an hour away, in bed
    /// by 22:30.
    static func workSchedule(now: Date = Date()) -> WorkSchedule {
        var schedule = WorkSchedule.starter(updatedAt: now)
        schedule.isEnabled = true
        schedule.commuteMinutes = 15
        schedule.bedtimeMinutes = 22 * 60 + 30
        return schedule
    }

    /// One of each kind of reminder: a one-off this evening, a sliding
    /// repeat a few days out and a monthly bill a day overdue.
    static func lifeReminders(now: Date = Date(), calendar: Calendar = .current) -> [LifeReminder] {
        let today = calendar.startOfDay(for: now)
        func day(_ offset: Int, hour: Int, minute: Int = 0) -> Date {
            let date = calendar.date(byAdding: .day, value: offset, to: today) ?? today
            return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date) ?? date
        }
        let billDay = day(-1, hour: 9)
        return [
            LifeReminder(title: "Pick up parcel", iconSymbol: "cart.fill", dueAt: day(0, hour: 18, minute: 30)),
            LifeReminder(title: "Change bed sheets", iconSymbol: "bed.double.fill", dueAt: day(3, hour: 10),
                         repeatRule: .everyDays(14)),
            LifeReminder(title: "Pay bills", iconSymbol: "creditcard.fill", dueAt: billDay,
                         repeatRule: .monthly(day: calendar.component(.day, from: billDay))),
        ]
    }

    /// Most days done, a few missed, so the heatmap and streaks read as a
    /// real record rather than a solid block.
    static func entries(for habits: [Habit], now: Date = Date(), calendar: Calendar = .current) -> [HabitEntry] {
        var entries: [HabitEntry] = []
        for (index, habit) in habits.enumerated() {
            for back in 1...60 {
                guard let day = calendar.date(byAdding: .day, value: -back, to: now) else { continue }
                if index == 0 && back == 1 {
                    entries.append(HabitEntry(habitId: habit.id, date: day, value: 0, target: habit.targetValue,
                                              skipped: true, calendar: calendar))
                    continue
                }
                let skip = (back * (index + 3)) % 7 == 0 || (index == 3 && back % 2 == 0)
                guard !skip, habit.schedule.isDue(on: day, calendar: calendar) else { continue }
                let value = habit.targetValue ?? 1
                entries.append(HabitEntry(habitId: habit.id, date: day, value: value, target: habit.targetValue,
                                          loggedAt: stretchTime(index: index, back: back, day: day, calendar: calendar),
                                          calendar: calendar))
            }
        }
        if habits.count > 1 {
            let water = habits[1]
            entries.append(HabitEntry(habitId: water.id, date: now, value: water.targetValue ?? 1, target: water.targetValue,
                                      loggedAt: now, short: true, calendar: calendar))
        }
        return entries
    }

    /// Stretch, which has no reminder, is done at a steady time shortly
    /// before bed, so the Habits tab offers to remind it before bed.
    private static func stretchTime(index: Int, back: Int, day: Date, calendar: Calendar) -> Date? {
        guard index == 2 else { return nil }
        return calendar.date(bySettingHour: 21, minute: 40 + (back % 3) * 5, second: 0, of: day)
    }
}
#endif
