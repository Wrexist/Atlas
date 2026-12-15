import Foundation

/// When the next blood test is due, from the lab history alone: six months
/// after the latest draw, or three months after a marker whose latest
/// value sat outside its typical range, whichever comes first. A
/// reminder to book, never a clinical recommendation. Pure, so it tests
/// without the notification centre.
enum LabRetestEngine {

    struct Due: Equatable, Sendable {
        let date: Date
        /// The most recent draw of any marker.
        let lastDraw: Date
        /// Markers whose latest value sat outside the typical range, in
        /// `LabPanel.allCases` order.
        let outOfRange: [LabPanel]
    }

    static let routineMonths = 6
    static let outOfRangeMonths = 3
    /// The reminder comes this many days before the due date, so there is
    /// time to book.
    static let reminderLeadDays = 7
    static let reminderHour = 10

    /// Nil without a lab value.
    static func due(history: [LabValue], sex: BiologicalSex, calendar: Calendar) -> Due? {
        guard let lastDraw = history.map(\.date).max(),
              let routine = calendar.date(byAdding: .month, value: routineMonths, to: lastDraw) else { return nil }
        let latestPerPanel = Dictionary(grouping: history, by: \.panel)
            .compactMapValues { values in values.max { $0.date < $1.date } }
        let outside = latestPerPanel.values.filter(isOutOfRange(sex: sex))
        let recheckDates = outside.compactMap { calendar.date(byAdding: .month, value: outOfRangeMonths, to: $0.date) }
        let panels = Set(outside.map(\.panel))
        return Due(
            date: (recheckDates + [routine]).min() ?? routine,
            lastDraw: lastDraw,
            outOfRange: LabPanel.allCases.filter(panels.contains)
        )
    }

    /// `reminderLeadDays` before the due date at `reminderHour`; nil once
    /// that has passed, so the one reminder is never planned twice.
    static func reminderDate(for due: Due, now: Date, calendar: Calendar) -> Date? {
        guard let day = calendar.date(byAdding: .day, value: -reminderLeadDays, to: due.date),
              let date = calendar.date(bySettingHour: reminderHour, minute: 0, second: 0, of: day),
              date > now else { return nil }
        return date
    }

    private static func isOutOfRange(sex: BiologicalSex) -> (LabValue) -> Bool {
        { value in
            guard let range = value.panel.typicalRange(for: sex) else { return false }
            return !range.contains(value.value)
        }
    }
}
