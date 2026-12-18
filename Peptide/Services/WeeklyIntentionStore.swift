import Foundation
import Observation

/// The week's plans from the weekly check-in, one JSON file in Documents.
/// On-device only, like the wins journal: an obstacle the user named is
/// their own business and never syncs.
@MainActor @Observable
final class WeeklyIntentionStore {
    static let shared = WeeklyIntentionStore()

    /// Weeks kept: enough to carry a plan over and look back a quarter.
    static let keptWeeks = 12

    /// Newest week first.
    private(set) var intentions: [WeeklyIntention] = []

    @ObservationIgnored private let fileURL: URL?

    init(fileURL: URL? = WeeklyIntentionStore.defaultFileURL) {
        #if DEBUG
        // A screenshot run's seeded plan, held in memory only.
        if WeeklyPlanFixture.isRequested {
            self.fileURL = nil
            intentions = WeeklyPlanFixture.intentions()
            return
        }
        #endif
        self.fileURL = fileURL
        intentions = load()
    }

    nonisolated static var defaultFileURL: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("weekly-intentions.json")
    }

    /// The plan for the ISO week holding `date`.
    func intention(forWeekOf date: Date, calendar: Calendar = .current) -> WeeklyIntention? {
        let key = WeeklyIntentionEngine.weekKey(for: date, calendar: calendar)
        return intentions.first { $0.weekKey == key }
    }

    /// Sets the week's one plan, replacing any made for it before.
    func set(_ intention: WeeklyIntention) {
        intentions.removeAll { $0.weekKey == intention.weekKey }
        intentions.append(intention)
        intentions = Array(intentions.sorted { $0.weekStart > $1.weekStart }.prefix(Self.keptWeeks))
        persist()
    }

    /// How the week went, saved on its plan.
    func setOutcome(_ outcome: WeeklyIntention.Outcome, forWeekKey weekKey: String) {
        guard let index = intentions.firstIndex(where: { $0.weekKey == weekKey }) else { return }
        intentions[index].outcome = outcome
        persist()
    }

    /// A backup's plans, merged by `DeviceLocalBackup`.
    func restore(_ restored: [WeeklyIntention]) {
        intentions = Array(restored.sorted { $0.weekStart > $1.weekStart }.prefix(Self.keptWeeks))
        persist()
    }

    /// "Delete all data": no plan survives an erase.
    func deleteAll() {
        intentions = []
        if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
    }

    // MARK: - Disk

    private func load() -> [WeeklyIntention] {
        guard let fileURL, let data = try? Data(contentsOf: fileURL) else { return [] }
        do {
            return try JSONDecoder().decode([WeeklyIntention].self, from: data).sorted { $0.weekStart > $1.weekStart }
        } catch {
            AppLog.persistence.error("Weekly plans unreadable: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    private func persist() {
        guard let fileURL else { return }
        do {
            try JSONEncoder().encode(intentions).write(to: fileURL, options: [.atomic, .completeFileProtection])
            // `.atomic` replaces the file, and the exclusion flag lives
            // on the file, not the path.
            var url = fileURL
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try url.setResourceValues(values)
        } catch {
            AppLog.persistence.error("Weekly plans not saved: \(error.localizedDescription, privacy: .public)")
        }
    }
}
