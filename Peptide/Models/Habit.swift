import Foundation
import SwiftUI

/// A user-defined habit (Morning Workout, Read 20 pages, Drink 8 glasses,
/// 10k steps, …) that the user can tick off on a recurring schedule.
/// Modeled like Bevel / loggd.life — minimal canonical fields, with
/// computed analytics living on `HabitsService`.
///
/// Habits travel on `UserProfile` so they ride CloudKit sync alongside
/// the rest of the user's data. Deleting a habit removes it and its
/// entries for good (`DataStore.deleteHabit`).
struct Habit: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    var name: String
    /// SF Symbol name. Validated to a curated set at the edit-sheet
    /// boundary so a typo'd raw value doesn't render a blank box.
    var iconSymbol: String
    /// Stored as a 24-bit RGB integer so the on-disk JSON stays
    /// human-readable and Color is reconstructed lazily at the UI edge.
    /// SwiftUI Color isn't Codable on iOS without a custom wrapper.
    var tintHex: UInt32
    var schedule: HabitSchedule
    /// Optional numeric target (8 glasses, 10000 steps, 20 pages).
    /// `nil` means a boolean habit — one tap, done. When set, the
    /// user logs an integer value per day toward the target.
    var targetValue: Int?
    /// Reminder fires at this time on scheduled days. `nil` = no
    /// reminder. Read it through `reminderClock`, never as an instant:
    /// see `Habit.reminderTime(hour:minute:)` for the encoding.
    var reminderTime: Date?
    /// When the user last picked `reminderTime`. Only ticks after it
    /// teach the reminder a new time, so a time just set by hand holds
    /// until the user has done the habit a few more days (see
    /// `HabitTimeEngine`). Nil for habits saved before it was kept.
    var reminderSetAt: Date?
    /// Rings around the user's day instead of the clock: before bed,
    /// after waking or after work (see `HabitAnchorEngine`). Nil for a
    /// clock reminder. `reminderTime` stays set alongside it as the time
    /// for a day the anchor can't place.
    var reminderAnchor: HabitReminderAnchor?
    var category: HabitCategory
    let createdAt: Date
    /// List order. Smaller values sort first.
    var sortIndex: Int
    /// Hides the habit from every list, reminder and streak. Nothing in
    /// the app sets it today (Delete removes the habit outright); it is
    /// kept because synced copies and older app versions expect the key.
    var archived: Bool

    init(
        id: UUID = UUID(),
        name: String,
        iconSymbol: String,
        tintHex: UInt32,
        schedule: HabitSchedule = .daily,
        targetValue: Int? = nil,
        reminderTime: Date? = nil,
        reminderSetAt: Date? = nil,
        reminderAnchor: HabitReminderAnchor? = nil,
        category: HabitCategory = .health,
        createdAt: Date = Date(),
        sortIndex: Int = 0,
        archived: Bool = false
    ) {
        self.id = id
        self.name = name
        self.iconSymbol = iconSymbol
        self.tintHex = tintHex
        self.schedule = schedule
        self.targetValue = targetValue
        self.reminderTime = reminderTime
        self.reminderSetAt = reminderSetAt
        self.reminderAnchor = reminderAnchor
        self.category = category
        self.createdAt = createdAt
        self.sortIndex = sortIndex
        self.archived = archived
    }

    var tint: Color { HabitTintCatalog.color(for: tintHex) }

    /// Stores a wall-clock reminder time as minutes past the reference
    /// date, so it means "08:00 wherever I am", like dose and meal
    /// reminders, instead of an instant that moves with the time zone.
    static func reminderTime(hour: Int, minute: Int) -> Date {
        Date(timeIntervalSinceReferenceDate: TimeInterval(hour * 3600 + minute * 60))
    }

    /// Hour and minute the reminder fires at, in local wall-clock time.
    /// Values saved before the wall-clock encoding are real timestamps
    /// and keep their old reading in `calendar` until the habit is saved
    /// again.
    func reminderClock(calendar: Calendar = .current) -> (hour: Int, minute: Int)? {
        guard let reminderTime else { return nil }
        let offset = reminderTime.timeIntervalSinceReferenceDate
        if offset >= 0, offset < 86_400 {
            let minutes = Int(offset) / 60
            return (minutes / 60, minutes % 60)
        }
        return (calendar.component(.hour, from: reminderTime), calendar.component(.minute, from: reminderTime))
    }

    /// The reminder's wall-clock time as minutes after midnight.
    func reminderMinute(calendar: Calendar = .current) -> Int? {
        reminderClock(calendar: calendar).map { $0.hour * 60 + $0.minute }
    }

    /// True for habits with a numeric target (8 glasses, 10k steps).
    /// Drives the editor UI's value-input visibility.
    var isCountable: Bool { targetValue != nil }
}

/// When a habit is "due". Daily is the common case; weekday-specific
/// covers gym splits, and times-per-week supports flexible commitments
/// like "lift 3x/week, any day".
enum HabitSchedule: Codable, Hashable, Sendable {
    case daily
    case weekdays(Set<HabitWeekday>)
    case timesPerWeek(Int)

    var displayName: String {
        switch self {
        case .daily:                          return String(localized: "Daily")
        case .weekdays(let days):
            if days.count == 7 { return String(localized: "Daily") }
            if days == Set(HabitWeekday.weekdays) { return String(localized: "Weekdays") }
            if days == Set(HabitWeekday.weekend) { return String(localized: "Weekends") }
            return days
                .sorted(by: { $0.calendarOrder < $1.calendarOrder })
                .map { $0.mediumName() }
                .joined(separator: ", ")
        case .timesPerWeek(let n):            return String(localized: "\(n)×/week")
        }
    }

    /// `.timesPerWeek` streaks count weeks that met the target, not days.
    var countsStreakInWeeks: Bool {
        if case .timesPerWeek = self { return true }
        return false
    }

    /// True when the schedule wants the user to tick this habit on
    /// the given calendar day. `.timesPerWeek` always returns true —
    /// the engagement gate is the weekly count, not the specific day.
    func isDue(on date: Date, calendar: Calendar = .current) -> Bool {
        switch self {
        case .daily:
            return true
        case .weekdays(let days):
            // Fail closed: an unresolvable weekday should not mark a
            // weekday-scheduled habit due every day.
            return HabitWeekday.from(date: date, calendar: calendar)
                .map { days.contains($0) } ?? false
        case .timesPerWeek:
            return true
        }
    }
}

/// A habit reminder tied to a moment of the user's day: some minutes
/// before tonight's bedtime, after waking, or after the shift ends and
/// the commute home. Which minute that is changes day by day, so
/// `HabitAnchorEngine` places it per date.
enum HabitReminderAnchor: Codable, Hashable, Sendable {
    case beforeBed(minutes: Int)
    case afterWake(minutes: Int)
    case afterWork(minutes: Int)

    enum Kind: String, CaseIterable, Identifiable, Sendable {
        case beforeBed, afterWake, afterWork
        var id: String { rawValue }
    }

    /// The offsets the editor offers.
    static let offsetChoices = [15, 30, 45, 60]

    init(_ kind: Kind, minutes: Int) {
        switch kind {
        case .beforeBed: self = .beforeBed(minutes: minutes)
        case .afterWake: self = .afterWake(minutes: minutes)
        case .afterWork: self = .afterWork(minutes: minutes)
        }
    }

    /// A new anchor of `kind` at its usual offset.
    static func standard(_ kind: Kind) -> HabitReminderAnchor {
        switch kind {
        case .beforeBed: return .beforeBed(minutes: 30)
        case .afterWake: return .afterWake(minutes: 15)
        case .afterWork: return .afterWork(minutes: 30)
        }
    }

    var kind: Kind {
        switch self {
        case .beforeBed: return .beforeBed
        case .afterWake: return .afterWake
        case .afterWork: return .afterWork
        }
    }

    var minutes: Int {
        switch self {
        case .beforeBed(let minutes), .afterWake(let minutes), .afterWork(let minutes):
            return minutes
        }
    }

    /// "Before bed": the anchor alone, for a habit's row.
    var title: String {
        switch kind {
        case .beforeBed: return String(localized: "Before bed")
        case .afterWake: return String(localized: "After waking")
        case .afterWork: return String(localized: "After work")
        }
    }

    /// "30 min before bed": the anchor with its offset.
    var phrase: String {
        switch self {
        case .beforeBed(let minutes):
            return String(localized: "\(minutes) min before bed", comment: "Habit reminder anchor, e.g. 30 min before bed")
        case .afterWake(let minutes):
            return String(localized: "\(minutes) min after waking", comment: "Habit reminder anchor, e.g. 15 min after waking")
        case .afterWork(let minutes):
            return String(localized: "\(minutes) min after work", comment: "Habit reminder anchor, e.g. 30 min after the shift ends and the commute home")
        }
    }
}

enum HabitWeekday: Int, Codable, Hashable, Sendable, CaseIterable {
    case sunday = 1, monday, tuesday, wednesday, thursday, friday, saturday

    static let weekdays: [HabitWeekday] = [.monday, .tuesday, .wednesday, .thursday, .friday]
    static let weekend:  [HabitWeekday] = [.saturday, .sunday]

    /// Sunday-first calendar component → enum.
    static func from(date: Date, calendar: Calendar = .current) -> HabitWeekday? {
        HabitWeekday(rawValue: calendar.component(.weekday, from: date))
    }

    /// Locale-aware initial, e.g. "W" in English, "O" (onsdag) in Swedish.
    var shortName: String {
        Calendar.current.veryShortStandaloneWeekdaySymbols[rawValue - 1]
    }

    /// Abbreviated name ("Tue", "tis"), unambiguous where the initials
    /// of Tuesday and Thursday collide — for a habit's list of days.
    func mediumName(calendar: Calendar = .current) -> String {
        calendar.shortStandaloneWeekdaySymbols[rawValue - 1]
    }

    var fullName: String {
        switch self {
        case .sunday:    return String(localized: "Sunday")
        case .monday:    return String(localized: "Monday")
        case .tuesday:   return String(localized: "Tuesday")
        case .wednesday: return String(localized: "Wednesday")
        case .thursday:  return String(localized: "Thursday")
        case .friday:    return String(localized: "Friday")
        case .saturday:  return String(localized: "Saturday")
        }
    }

    /// Monday-first ordering for visual sorting of day pills.
    var calendarOrder: Int {
        switch self {
        case .monday:    return 1
        case .tuesday:   return 2
        case .wednesday: return 3
        case .thursday:  return 4
        case .friday:    return 5
        case .saturday:  return 6
        case .sunday:    return 7
        }
    }
}

enum HabitCategory: String, Codable, Hashable, Sendable, CaseIterable, Identifiable {
    case health, fitness, mindfulness, learning, productivity, custom
    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .health:        return String(localized: "Health")
        case .fitness:       return String(localized: "Fitness")
        case .mindfulness:   return String(localized: "Mindfulness")
        case .learning:      return String(localized: "Learning")
        case .productivity:  return String(localized: "Productivity")
        case .custom:        return String(localized: "Custom")
        }
    }

    var icon: String {
        switch self {
        case .health:        return "heart.fill"
        case .fitness:       return "figure.run"
        case .mindfulness:   return "leaf.fill"
        case .learning:      return "book.fill"
        case .productivity:  return "checklist"
        case .custom:        return "sparkles"
        }
    }
}

/// One day's worth of progress on one habit. Boolean habits write
/// `value: 1` once; countable habits write the current count toward
/// `Habit.targetValue`. The date is normalized to start-of-day so a
/// late-night tap and an early-morning tap fall in the same bucket.
struct HabitEntry: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let habitId: UUID
    /// Start-of-day timestamp in the user's current calendar.
    let date: Date
    var value: Int
    /// The habit's target when this day was logged. A later target change
    /// re-judges only days without one, so editing the goal can't rewrite
    /// history. Nil on entries written before targets were stamped.
    var target: Int?
    var notes: String?
    /// When the day's habit was done: the tick, or the tap that reached
    /// the target. Kept so reminders can learn when the user really does
    /// it. Nil for a day logged afterwards and for entries saved before
    /// times were kept.
    var loggedAt: Date?
    /// "Not today": a day let go on purpose. Its value stays 0 and it
    /// neither counts as done nor breaks the streak, as a paused day for
    /// this habit only. Nil on entries from builds without it.
    var skipped: Bool?
    /// Done as the 2-minute version: counts as done, shown lighter in
    /// the heatmap. Nil on entries from builds without it.
    var short: Bool?

    init(
        id: UUID = UUID(),
        habitId: UUID,
        date: Date,
        value: Int = 1,
        target: Int? = nil,
        notes: String? = nil,
        loggedAt: Date? = nil,
        skipped: Bool? = nil,
        short: Bool? = nil,
        calendar: Calendar = .current
    ) {
        self.id = id
        self.habitId = habitId
        // Honor the documented start-of-day contract so a caller that
        // forgets to normalize can't create duplicate same-day entries.
        // Takes the reader's calendar so the day matches the one
        // `HabitsService` later buckets it into.
        self.date = calendar.startOfDay(for: date)
        self.value = value
        self.target = target
        self.notes = notes
        self.loggedAt = loggedAt
        self.skipped = skipped
        self.short = short
    }

    var isSkipped: Bool { skipped == true }
    var isShort: Bool { short == true }

    /// `now` when the habit was done on its own day, nil for a day
    /// logged afterwards.
    static func completionTime(of day: Date, now: Date, calendar: Calendar = .current) -> Date? {
        calendar.isDate(day, inSameDayAs: now) ? now : nil
    }
}

/// Hand-curated icon set surfaced in the habit editor's icon picker.
/// Keeps the set small so the user picks quickly instead of paging
/// through 4000 SF Symbols.
enum HabitIconCatalog {
    static let all: [String] = [
        // fitness
        "figure.strengthtraining.traditional", "figure.run", "figure.yoga", "figure.cooldown",
        "dumbbell.fill", "sportscourt.fill", "figure.pool.swim", "bicycle",
        // wellness
        "drop.fill", "leaf.fill", "moon.zzz.fill", "bed.double.fill",
        "heart.fill", "lungs.fill", "brain.head.profile.fill", "pills.fill",
        // learning / mind
        "book.fill", "graduationcap.fill", "lightbulb.fill", "headphones",
        "mic.fill", "pencil.and.outline",
        // productivity
        "checkmark.circle.fill", "list.bullet.rectangle.fill", "calendar", "clock.fill",
        // misc
        "sparkles", "sun.max.fill", "flame.fill", "bolt.fill",
        "shoeprints.fill", "fork.knife",
        // home & errands, for reminders
        "house.fill", "washer.fill", "trash.fill", "cart.fill",
        "creditcard.fill", "phone.fill", "scissors",
        // daily care, for templates
        "mouth.fill", "applewatch", "tshirt.fill", "iphone.slash",
        "shower.fill", "dishwasher.fill",
    ]

    /// Spoken name for an icon in the picker. VoiceOver would otherwise
    /// read the raw SF Symbol name ("figure dot run").
    static func accessibilityName(for symbol: String) -> String {
        switch symbol {
        case "figure.strengthtraining.traditional": String(localized: "Strength training")
        case "figure.run":                          String(localized: "Running")
        case "figure.yoga":                         String(localized: "Yoga")
        case "figure.cooldown":                     String(localized: "Stretching")
        case "dumbbell.fill":                       String(localized: "Dumbbell")
        case "sportscourt.fill":                    String(localized: "Sports court")
        case "figure.pool.swim":                    String(localized: "Swimming")
        case "bicycle":                             String(localized: "Cycling")
        case "drop.fill":                           String(localized: "Water")
        case "leaf.fill":                           String(localized: "Leaf")
        case "moon.zzz.fill":                       String(localized: "Sleep")
        case "bed.double.fill":                     String(localized: "Bed")
        case "heart.fill":                          String(localized: "Heart")
        case "lungs.fill":                          String(localized: "Breathing")
        case "brain.head.profile.fill":             String(localized: "Mind")
        case "pills.fill":                          String(localized: "Pills")
        case "book.fill":                           String(localized: "Reading")
        case "graduationcap.fill":                  String(localized: "Study")
        case "lightbulb.fill":                      String(localized: "Idea")
        case "headphones":                          String(localized: "Listening")
        case "mic.fill":                            String(localized: "Speaking")
        case "pencil.and.outline":                  String(localized: "Writing")
        case "checkmark.circle.fill":               String(localized: "Checkmark")
        case "list.bullet.rectangle.fill":          String(localized: "Checklist")
        case "calendar":                            String(localized: "Calendar")
        case "clock.fill":                          String(localized: "Clock")
        case "sparkles":                            String(localized: "Sparkles")
        case "sun.max.fill":                        String(localized: "Sun")
        case "flame.fill":                          String(localized: "Flame")
        case "bolt.fill":                           String(localized: "Energy")
        case "shoeprints.fill":                     String(localized: "Walking")
        case "fork.knife":                          String(localized: "Meals")
        case "house.fill":                          String(localized: "Home")
        case "washer.fill":                         String(localized: "Laundry")
        case "trash.fill":                          String(localized: "Trash")
        case "cart.fill":                           String(localized: "Shopping")
        case "creditcard.fill":                     String(localized: "Bills")
        case "phone.fill":                          String(localized: "Phone call")
        case "scissors":                            String(localized: "Haircut")
        case "mouth.fill":                          String(localized: "Teeth")
        case "applewatch":                          String(localized: "Smartwatch")
        case "tshirt.fill":                         String(localized: "Clothes")
        case "iphone.slash":                        String(localized: "Screens off")
        case "shower.fill":                         String(localized: "Bathroom")
        case "dishwasher.fill":                     String(localized: "Dishwasher")
        default:                                    String(localized: "Icon")
        }
    }
}

/// Hand-curated tint set surfaced in the editor's color picker. The
/// stored `UInt32` is the habit's identity and its dark-scheme hue; each
/// swatch also carries a deepened light stop, because the habit prints its
/// tint as 11pt text and fills behind a checkmark on light surfaces too.
/// Light stops hold 4.5:1 on every surface and on the habit's 12% wash.
enum HabitTintCatalog {
    private struct Swatch {
        let hex: UInt32
        let light: UInt
        let dark: UInt
    }

    private static let swatches: [Swatch] = [
        Swatch(hex: 0xCF7272, light: 0xAD3B3B, dark: 0xD27A7A), // red
        Swatch(hex: 0xE89BC4, light: 0xB22972, dark: 0xE89BC4), // pink
        Swatch(hex: 0xC59FFF, light: 0x7340C8, dark: 0xC59FFF), // violet
        Swatch(hex: 0x9B72CF, light: 0x7C46C0, dark: 0xA783D5), // purple
        Swatch(hex: 0x6B8AFF, light: 0x2F55D4, dark: 0x6B8AFF), // blue
        Swatch(hex: 0x4CB8C4, light: 0x266D74, dark: 0x4CB8C4), // cyan
        Swatch(hex: 0x5BC489, light: 0x287047, dark: 0x5BC489), // green
        Swatch(hex: 0xD4A844, light: 0x7C5F1D, dark: 0xD4A844), // amber
        Swatch(hex: 0xFFB347, light: 0x915500, dark: 0xFFB347), // orange
        Swatch(hex: 0xCFA68B, light: 0x895838, dark: 0xCFA68B), // brown
        Swatch(hex: 0x8E9499, light: 0x5F6569, dark: 0x8E9499), // graphite
    ]

    static let all: [UInt32] = swatches.map(\.hex)

    /// Spoken name for a swatch, so VoiceOver can tell them apart.
    static func name(for hex: UInt32) -> String {
        switch hex {
        case 0xCF7272: String(localized: "Red")
        case 0xE89BC4: String(localized: "Pink")
        case 0xC59FFF: String(localized: "Violet")
        case 0x9B72CF: String(localized: "Purple")
        case 0x6B8AFF: String(localized: "Blue")
        case 0x4CB8C4: String(localized: "Cyan")
        case 0x5BC489: String(localized: "Green")
        case 0xD4A844: String(localized: "Amber")
        case 0xFFB347: String(localized: "Orange")
        case 0xCFA68B: String(localized: "Brown")
        case 0x8E9499: String(localized: "Graphite")
        default:       String(localized: "Color")
        }
    }

    /// The adaptive colour for a stored tint. A hex outside the catalog
    /// (older data) renders as-is in both schemes.
    static func color(for hex: UInt32) -> Color {
        guard let swatch = swatches.first(where: { $0.hex == hex }) else {
            return Color(hex: UInt(hex))
        }
        return Color(light: swatch.light, dark: swatch.dark)
    }
}
