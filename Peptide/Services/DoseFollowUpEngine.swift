import Foundation

/// "Remind again after 30 min": one extra ring for a dose still not
/// logged half an hour after its time, for protocols that opt in. The
/// dose reminder rings once, and one that lands mid-task is easily
/// swiped away. Planned as dated one-shots for the next few doses, so
/// every re-plan (app open, background, a logged dose) keeps them
/// current; a logged slot drops its follow-up.
///
/// The opt-in lives in `UserDefaults` by protocol id rather than on the
/// synced protocol, so it needs no CloudKit schema change.
enum DoseFollowUpEngine {
    static let delayMinutes = 30
    /// Follow-ups planned per protocol at a time.
    static let lookahead = 2

    static func settingKey(for protocolID: UUID) -> String {
        "atlas.doseFollowUp.\(protocolID.uuidString)"
    }

    /// Off until turned on for the protocol.
    static func isEnabled(for protocolID: UUID, defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: settingKey(for: protocolID))
    }

    static func setEnabled(_ enabled: Bool, for protocolID: UUID, defaults: UserDefaults = .standard) {
        if enabled {
            defaults.set(true, forKey: settingKey(for: protocolID))
        } else {
            defaults.removeObject(forKey: settingKey(for: protocolID))
        }
    }

    /// When the follow-ups ring: `delayMinutes` after each of the next
    /// `lookahead` dose times whose follow-up is still ahead and whose
    /// slot isn't logged. `isLogged` gets the dose time.
    static func fireDates(doseTimes: [Date], now: Date, isLogged: (Date) -> Bool) -> [Date] {
        let delay = TimeInterval(delayMinutes * 60)
        return Array(Set(doseTimes))
            .sorted()
            .filter { $0.addingTimeInterval(delay) > now && !isLogged($0) }
            .prefix(lookahead)
            .map { $0.addingTimeInterval(delay) }
    }
}
