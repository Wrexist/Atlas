import Foundation

/// "Empty your head": one line written in the evening close, shown as the
/// first row of the next morning's Now card until it's ticked off or the
/// morning ends. Device-local, like the close: it is free text the user
/// wrote for themselves, so it never syncs and never reaches the AI proxy,
/// Ask Atlas or the lock-screen widget.
struct CarryOverNote: Codable, Equatable, Sendable {
    let text: String
    /// The morning it shows on (`DayKey.dashed`).
    let dayKey: String

    /// The switch in Work & sleep; on until turned off.
    static let enabledKey = "atlas.carryOver.enabled"
    private static let key = "atlas.carryOver.v1"
    /// A close made before this hour is still last night's, so its note
    /// shows the same morning.
    static let nightEndHour = 4

    static func isEnabled(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: enabledKey) as? Bool ?? true
    }

    /// The morning a note written at `date` shows on.
    static func morning(after date: Date, calendar: Calendar) -> Date {
        let day = calendar.startOfDay(for: date)
        guard calendar.component(.hour, from: date) >= nightEndHour else { return day }
        return calendar.date(byAdding: .day, value: 1, to: day) ?? day
    }

    /// The note for `day`'s morning; nil without one or with the switch off.
    static func text(on day: Date, calendar: Calendar = .current, defaults: UserDefaults = .standard) -> String? {
        guard isEnabled(defaults: defaults),
              let data = defaults.data(forKey: key),
              let note = try? JSONDecoder().decode(CarryOverNote.self, from: data),
              note.dayKey == DayKey.dashed(day, calendar: calendar)
        else { return nil }
        return note.text
    }

    /// What a close made now would show tomorrow, for the sheet's field
    /// when the close is opened again.
    static func written(at date: Date, calendar: Calendar = .current, defaults: UserDefaults = .standard) -> String? {
        text(on: morning(after: date, calendar: calendar), calendar: calendar, defaults: defaults)
    }

    /// Keeps `text` for the morning after `date`; blank text removes the
    /// note. Re-plans the Now card the same way a close does.
    static func save(_ text: String, writtenAt date: Date, calendar: Calendar = .current, defaults: UserDefaults = .standard) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let note = CarryOverNote(text: trimmed, dayKey: DayKey.dashed(morning(after: date, calendar: calendar), calendar: calendar))
        if trimmed.isEmpty {
            defaults.removeObject(forKey: key)
        } else if let data = try? JSONEncoder().encode(note) {
            defaults.set(data, forKey: key)
        }
        NotificationCenter.default.post(name: .eveningCloseDidChange, object: nil)
    }

    /// The Now row's tick: the note is done and goes.
    static func markDone(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
        NotificationCenter.default.post(name: .eveningCloseDidChange, object: nil)
    }

    /// The tick's Undo: puts `text` back as `day`'s note.
    static func restore(_ text: String, on day: Date, calendar: Calendar = .current, defaults: UserDefaults = .standard) {
        let note = CarryOverNote(text: text, dayKey: DayKey.dashed(day, calendar: calendar))
        guard let data = try? JSONEncoder().encode(note) else { return }
        defaults.set(data, forKey: key)
        NotificationCenter.default.post(name: .eveningCloseDidChange, object: nil)
    }

    static func eraseAll(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
        defaults.removeObject(forKey: enabledKey)
    }
}
