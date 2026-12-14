import Foundation
@preconcurrency import UserNotifications

/// "Energy dip around 14:45", half an hour ahead of a dip the energy
/// curve sees coming (see `BodyEnergyEngine.dip`): the afternoon low or a
/// big meal's drowsy spell, with what helps and whether a coffee still
/// fits before sleep. At most one a day, planned again on every energy
/// refresh, so a changed dip moves it. One pending request, counted with
/// the other schedulers' (`NotificationService.isOwnedByAnotherScheduler`).
/// Held through a pause like the everyday reminders. Never asks for
/// permission.
@MainActor
enum EnergyDipReminderScheduler {

    nonisolated static let identifier = "atlas.energy.dip"
    /// Whether the user wants it; on until switched off on the Energy sheet.
    nonisolated static let enabledKey = "atlas.energyDipReminder.enabled"
    /// When today's reminder is set to ring, so one that has rung isn't
    /// planned again for a later dip the same day.
    private static let plannedKey = "atlas.energyDipReminder.planned"
    nonisolated static let leadTime: TimeInterval = 30 * 60
    /// Closer than this, the reminder would arrive as the dip does.
    nonisolated static let minimumNotice: TimeInterval = 5 * 60

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    static func reconcile(day: BodyEnergyEngine.Day?, pause: RoutinePause?, now: Date = Date()) async {
        let calendar = Calendar.current
        let planned = UserDefaults.standard.object(forKey: plannedKey) as? Date
        if let planned, planned <= now, calendar.isDate(planned, inSameDayAs: now) { return }
        guard isEnabled, let day, let fire = fireDate(day.dip, now: now),
              !PauseEngine.isHeld(fire, until: PauseEngine.heldUntil(.daily, pause: pause, now: now)),
              let dip = day.dip
        else {
            cancel()
            return
        }
        if planned == fire { return }
        guard await isAuthorised else { return }

        let content = UNMutableNotificationContent()
        content.title = String(
            localized: "Energy dip around \(clock(dip.date))",
            comment: "Notification title half an hour before a predicted dip in energy. The value is a time, e.g. 14:45."
        )
        content.body = body(dip, lastCup: day.lastCup, fire: fire)
        content.sound = .default
        NotificationUrgency.light.apply(to: content)
        content.threadIdentifier = identifier
        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
        do {
            try await UNUserNotificationCenter.current().add(UNNotificationRequest(
                identifier: identifier,
                content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            ))
            NotificationService.shared.trackExternalReminder(identifier, isPending: true)
            UserDefaults.standard.set(fire, forKey: plannedKey)
        } catch {
            AppLog.notifications.error("Energy dip reminder add failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Half an hour before the dip, if that's still ahead.
    nonisolated static func fireDate(_ dip: BodyEnergyEngine.Dip?, now: Date) -> Date? {
        guard let dip else { return nil }
        let fire = dip.date.addingTimeInterval(-leadTime)
        return fire >= now.addingTimeInterval(minimumNotice) ? fire : nil
    }

    static func cancel() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifier])
        NotificationService.shared.trackExternalReminder(identifier, isPending: false)
        let planned = UserDefaults.standard.object(forKey: plannedKey) as? Date
        if let planned, planned > Date() { UserDefaults.standard.removeObject(forKey: plannedKey) }
    }

    /// Cancels and forgets the switch and today's plan, for erase-all.
    static func eraseAll() {
        cancel()
        UserDefaults.standard.removeObject(forKey: enabledKey)
        UserDefaults.standard.removeObject(forKey: plannedKey)
    }

    private static func body(_ dip: BodyEnergyEngine.Dip, lastCup: Date?, fire: Date) -> String {
        let help: String = switch dip.cause {
        case .meal, .sugar:
            String(localized: "From the meal. A 10-minute walk now softens it.", comment: "Energy dip reminder: the dip comes from a meal")
        case .caffeine:
            String(localized: "The caffeine is wearing off. Daylight or a short walk helps.", comment: "Energy dip reminder: the dip comes from caffeine wearing off")
        case .alcohol:
            String(localized: "From the alcohol. Water and a walk help more than coffee.", comment: "Energy dip reminder: the dip comes from alcohol")
        default:
            String(localized: "The afternoon low. Daylight or a 10-minute walk helps.", comment: "Energy dip reminder: the body clock's afternoon low")
        }
        guard dip.cause != .alcohol, let lastCup, lastCup >= fire else { return help }
        return help + " " + String(
            localized: "A coffee before \(clock(lastCup)) still leaves sleep alone.",
            comment: "Energy dip reminder: the latest a coffee still lets the user sleep well. The value is a time, e.g. 14:30."
        )
    }

    private static func clock(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    private static var isAuthorised: Bool {
        get async {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            switch settings.authorizationStatus {
            case .authorized, .ephemeral, .provisional:
                return true
            default:
                return false
            }
        }
    }
}
