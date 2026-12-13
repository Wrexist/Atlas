import Foundation
import UserNotifications

/// How hard a reminder asks for attention. Medication outranks a meal,
/// a meal outranks a habit, and what can wait (the fridge's use-by, the
/// Sunday recap, "Still fasting?", "The pause is over") arrives quietly
/// in Notification Center, so Atlas's sound keeps meaning something.
/// `.passive` needs no entitlement, unlike `.timeSensitive`.
enum NotificationUrgency: Sendable {
    case dose
    case routine
    case light
    case canWait

    /// The "Quiet notifications for things that can wait" setting's
    /// `UserDefaults` key; on until turned off.
    static let quietSettingKey = "atlas.notifications.quietCanWait"

    static func isQuietEnabled(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: quietSettingKey) as? Bool ?? true
    }

    /// Ranks a notification inside a stack and in the scheduled summary.
    var relevanceScore: Double {
        switch self {
        case .dose: 1.0
        case .routine: 0.8
        case .light: 0.5
        case .canWait: 0.1
        }
    }

    /// Passive only for what can wait, and only while the setting is on.
    func interruptionLevel(quiet: Bool) -> UNNotificationInterruptionLevel {
        self == .canWait && quiet ? .passive : .active
    }

    func apply(to content: UNMutableNotificationContent, defaults: UserDefaults = .standard) {
        content.relevanceScore = relevanceScore
        content.interruptionLevel = interruptionLevel(quiet: Self.isQuietEnabled(defaults: defaults))
    }
}
