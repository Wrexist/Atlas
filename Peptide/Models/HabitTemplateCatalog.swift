import Foundation

/// A ready-made habit or reminder from the template library. A habit
/// template keeps a streak; a reminder template is a chore that comes
/// back and is ticked off. One with a reminder never switches it on by
/// itself: it opens the editor with the reminder chosen, and the user
/// saves it.
struct HabitCatalogTemplate: Identifiable, Sendable {
    enum Group: String, CaseIterable, Identifiable, Sendable {
        case morning, evening, home, health, admin

        var id: String { rawValue }

        var title: LocalizedStringResource {
            switch self {
            case .morning: return "Morning"
            case .evening: return "Evening"
            case .home:    return "Home"
            case .health:  return "Health"
            case .admin:   return "Life admin"
            }
        }

        var icon: String {
            switch self {
            case .morning: return "sunrise"
            case .evening: return "moon"
            case .home:    return "house"
            case .health:  return "heart"
            case .admin:   return "tray"
            }
        }
    }

    /// When a habit template rings: at a clock time, or around the day.
    enum HabitReminder: Hashable, Sendable {
        case clock(hour: Int, minute: Int)
        case anchor(HabitReminderAnchor)
    }

    enum Kind: Sendable {
        case habit(schedule: HabitSchedule, target: Int?, reminder: HabitReminder?)
        case reminder(repeatRule: LifeReminderRepeat, hour: Int, minute: Int)
    }

    let id: String
    let title: LocalizedStringResource
    let iconSymbol: String
    let tintHex: UInt32
    let category: HabitCategory
    let group: Group
    let kind: Kind

    /// The title in the reader's language.
    var name: String { String(localized: title) }

    /// One with a reminder opens the editor so the user sees and saves the
    /// reminder; the rest are added in one tap.
    var opensEditor: Bool {
        switch kind {
        case .habit(_, _, let reminder): return reminder != nil
        case .reminder: return true
        }
    }

    /// "Before bed · Daily", "Morning · Daily", "Every 14 days".
    var summary: String {
        switch kind {
        case .habit(let schedule, _, let reminder):
            switch reminder {
            case .anchor(let anchor)?:
                return "\(anchor.title) · \(schedule.displayName)"
            case .clock(let hour, _)?:
                let slot = hour < 11 ? String(localized: "Morning")
                    : hour < 17 ? String(localized: "Afternoon")
                    : String(localized: "Evening")
                return "\(slot) · \(schedule.displayName)"
            case nil:
                return schedule.displayName
            }
        case .reminder(let rule, _, _):
            return rule.displayName
        }
    }

    /// The habit this template makes, or nil for a reminder template. An
    /// anchored reminder keeps a clock time for a day the anchor can't
    /// place, as the editor does.
    func makeHabit() -> Habit? {
        guard case .habit(let schedule, let target, let reminder) = kind else { return nil }
        let reminderTime: Date?
        let anchor: HabitReminderAnchor?
        switch reminder {
        case .clock(let hour, let minute)?:
            reminderTime = Habit.reminderTime(hour: hour, minute: minute)
            anchor = nil
        case .anchor(let placed)?:
            reminderTime = Habit.reminderTime(hour: placed.kind == .afterWake ? 8 : 20, minute: 0)
            anchor = placed
        case nil:
            reminderTime = nil
            anchor = nil
        }
        return Habit(
            name: name,
            iconSymbol: iconSymbol,
            tintHex: tintHex,
            schedule: schedule,
            targetValue: target,
            reminderTime: reminderTime,
            reminderAnchor: anchor,
            category: category
        )
    }

    /// The reminder this template makes, or nil for a habit template. It
    /// is first due at its time today if that is still ahead, else
    /// tomorrow, moved on to the rule's weekday or day of the month.
    func makeReminder(now: Date, calendar: Calendar = .current) -> LifeReminder? {
        guard case .reminder(let rule, let hour, let minute) = kind,
              let today = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: now)
        else { return nil }
        let first = today > now ? today : calendar.date(byAdding: .day, value: 1, to: today) ?? today
        return LifeReminder(
            title: name,
            iconSymbol: iconSymbol,
            dueAt: LifeReminderEngine.aligned(first, to: rule, calendar: calendar),
            repeatRule: rule,
            createdAt: now,
            updatedAt: now,
            timeOfDay: hour * 60 + minute
        )
    }

    /// Already on the user's lists under its name in the app's language or in English.
    func isAdded(among names: Set<String>) -> Bool {
        names.contains(Self.normalized(name)) || names.contains(Self.normalized(title.key))
    }

    /// The names a template is matched against: every habit and every
    /// reminder still open.
    static func takenNames(habits: [Habit], reminders: [LifeReminder]) -> Set<String> {
        Set(habits.map { normalized($0.name) } + reminders.map { normalized($0.title) })
    }

    static func normalized(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

/// The template library: about thirty everyday habits and chores in five
/// groups. Training is left to Atlas's own workouts.
enum HabitTemplateCatalog {
    static func templates(in group: HabitCatalogTemplate.Group) -> [HabitCatalogTemplate] {
        all.filter { $0.group == group }
    }

    /// The six shown on an empty Habits tab: easy first wins, half of
    /// them one tap.
    static let featuredIDs = ["make-bed", "walk", "floss", "meditate", "screens-off", "vitamins"]

    static var featured: [HabitCatalogTemplate] {
        featuredIDs.compactMap { id in all.first { $0.id == id } }
    }

    private static func habit(
        _ id: String,
        _ title: LocalizedStringResource,
        icon: String,
        tint: UInt32,
        category: HabitCategory,
        group: HabitCatalogTemplate.Group,
        reminder: HabitCatalogTemplate.HabitReminder? = nil
    ) -> HabitCatalogTemplate {
        HabitCatalogTemplate(
            id: id, title: title, iconSymbol: icon, tintHex: tint, category: category, group: group,
            kind: .habit(schedule: .daily, target: nil, reminder: reminder)
        )
    }

    private static func chore(
        _ id: String,
        _ title: LocalizedStringResource,
        icon: String,
        tint: UInt32,
        group: HabitCatalogTemplate.Group,
        repeats rule: LifeReminderRepeat,
        hour: Int,
        minute: Int = 0
    ) -> HabitCatalogTemplate {
        HabitCatalogTemplate(
            id: id, title: title, iconSymbol: icon, tintHex: tint, category: .productivity, group: group,
            kind: .reminder(repeatRule: rule, hour: hour, minute: minute)
        )
    }

    static let all: [HabitCatalogTemplate] = [
        // Morning
        habit("brush-teeth-morning", "Brush teeth in the morning", icon: "mouth.fill", tint: 0x4CB8C4,
              category: .health, group: .morning, reminder: .anchor(.afterWake(minutes: 15))),
        habit("water-morning", "Drink a glass of water", icon: "drop.fill", tint: 0x6B8AFF,
              category: .health, group: .morning, reminder: .anchor(.afterWake(minutes: 15))),
        habit("make-bed", "Make the bed", icon: "bed.double.fill", tint: 0x9B72CF,
              category: .productivity, group: .morning),
        habit("vitamins", "Take vitamins", icon: "pills.fill", tint: 0xD4A844,
              category: .health, group: .morning, reminder: .clock(hour: 8, minute: 0)),
        habit("stretch", "Stretch 5 min", icon: "figure.cooldown", tint: 0x5BC489,
              category: .fitness, group: .morning),
        // Evening
        habit("brush-teeth-evening", "Brush teeth at night", icon: "mouth.fill", tint: 0x4CB8C4,
              category: .health, group: .evening, reminder: .anchor(.beforeBed(minutes: 30))),
        habit("floss", "Floss", icon: "sparkles", tint: 0xE89BC4,
              category: .health, group: .evening, reminder: .anchor(.beforeBed(minutes: 30))),
        habit("charge-watch", "Charge your watch", icon: "applewatch", tint: 0x8E9499,
              category: .productivity, group: .evening, reminder: .anchor(.beforeBed(minutes: 45))),
        habit("lay-out-clothes", "Lay out tomorrow's clothes", icon: "tshirt.fill", tint: 0xCFA68B,
              category: .productivity, group: .evening, reminder: .clock(hour: 20, minute: 0)),
        habit("read-evening", "Read 20 min", icon: "book.fill", tint: 0xC59FFF,
              category: .learning, group: .evening, reminder: .anchor(.beforeBed(minutes: 45))),
        habit("screens-off", "Screens off", icon: "iphone.slash", tint: 0x9B72CF,
              category: .mindfulness, group: .evening, reminder: .anchor(.beforeBed(minutes: 60))),
        // Home
        chore("bed-sheets", "Change bed sheets", icon: "bed.double.fill", tint: 0x9B72CF,
              group: .home, repeats: .everyDays(14), hour: 10),
        chore("vacuum", "Vacuum", icon: "house.fill", tint: 0xCFA68B,
              group: .home, repeats: .weekly(.saturday), hour: 11),
        chore("water-plants", "Water the plants", icon: "leaf.fill", tint: 0x5BC489,
              group: .home, repeats: .everyDays(5), hour: 18),
        chore("rubbish", "Take out the rubbish", icon: "trash.fill", tint: 0x8E9499,
              group: .home, repeats: .weekly(.thursday), hour: 19),
        chore("laundry", "Do the laundry", icon: "washer.fill", tint: 0x6B8AFF,
              group: .home, repeats: .weekly(.sunday), hour: 10),
        chore("bathroom", "Clean the bathroom", icon: "shower.fill", tint: 0x4CB8C4,
              group: .home, repeats: .weekly(.saturday), hour: 10),
        habit("dishwasher", "Empty the dishwasher", icon: "dishwasher.fill", tint: 0x4CB8C4,
              category: .productivity, group: .home, reminder: .clock(hour: 20, minute: 0)),
        // Health
        habit("walk", "Walk 10 min", icon: "shoeprints.fill", tint: 0x5BC489,
              category: .fitness, group: .health),
        habit("meditate", "Meditate 10 min", icon: "leaf.fill", tint: 0x9B72CF,
              category: .mindfulness, group: .health),
        habit("daylight", "Daylight in the morning", icon: "sun.max.fill", tint: 0xFFB347,
              category: .health, group: .health, reminder: .anchor(.afterWake(minutes: 30))),
        chore("toothbrush-head", "New toothbrush head", icon: "mouth.fill", tint: 0x4CB8C4,
              group: .health, repeats: .everyDays(90), hour: 10),
        // Life admin
        chore("bills", "Pay bills", icon: "creditcard.fill", tint: 0xD4A844,
              group: .admin, repeats: .monthly(day: 25), hour: 18),
        chore("plan-week", "Plan the week", icon: "calendar", tint: 0x6B8AFF,
              group: .admin, repeats: .weekly(.sunday), hour: 19),
        chore("call-family", "Call family", icon: "phone.fill", tint: 0x5BC489,
              group: .admin, repeats: .weekly(.sunday), hour: 17),
    ]
}
