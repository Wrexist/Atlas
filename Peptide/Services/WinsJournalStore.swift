import Foundation
import Observation

/// The wins journal, one JSON file in Documents. On-device only, like the
/// health journal: the user's own words about their day never sync.
@MainActor @Observable
final class WinsJournalStore {
    static let shared: WinsJournalStore = {
        #if DEBUG
        if WinsFixture.isRequested { return WinsJournalStore(fileURL: nil, days: WinsFixture.days()) }
        #endif
        return WinsJournalStore()
    }()

    /// Newest first.
    private(set) var days: [WinsDay] = []

    @ObservationIgnored private let fileURL: URL?

    init(fileURL: URL? = WinsJournalStore.defaultFileURL) {
        self.fileURL = fileURL
        days = load()
    }

    /// Held in memory only: a screenshot run's seeded days.
    private init(fileURL: URL?, days: [WinsDay]) {
        self.fileURL = fileURL
        self.days = days.sorted { $0.day > $1.day }
    }

    nonisolated static var defaultFileURL: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("wins-journal.json")
    }

    /// Matched by calendar day, not by instant.
    func day(on date: Date, calendar: Calendar = .current) -> WinsDay? {
        let key = HealthJournalEntry.dayKey(for: date, calendar: calendar)
        return days.first { $0.dayKey == key }
    }

    /// Adds a win the user wrote or picked. Blank text adds nothing.
    func addWin(_ text: String, on date: Date = .now, calendar: Calendar = .current) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        update(on: date, calendar: calendar) { $0.added.append(WinsDay.AddedWin(text: trimmed, addedAt: date)) }
    }

    func removeWin(id: UUID, on date: Date = .now, calendar: Calendar = .current) {
        update(on: date, calendar: calendar) { $0.added.removeAll { $0.id == id } }
    }

    /// The single savor answer for `date`'s day; nil clears it.
    func setSavor(_ savor: WinsDay.Savor?, on date: Date = .now, calendar: Calendar = .current) {
        update(on: date, calendar: calendar) { $0.savors = savor.map { [$0] } ?? [] }
    }

    /// Done on the close: when, and the day's one good thing when it was
    /// asked (nil leaves it as it is; blank clears it).
    func close(oneGoodThing: String?, at date: Date = .now, calendar: Calendar = .current) {
        update(on: date, calendar: calendar) { day in
            if let oneGoodThing {
                let trimmed = oneGoodThing.trimmingCharacters(in: .whitespacesAndNewlines)
                day.oneGoodThing = trimmed.isEmpty ? nil : trimmed
            }
            day.closedAt = date
        }
    }

    /// A backup's journal, merged by `DeviceLocalBackup`.
    func restore(_ restored: [WinsDay]) {
        days = restored.sorted { $0.day > $1.day }
        persist()
    }

    /// "Delete all data" — the journal must not survive an erase.
    func deleteAll() {
        days = []
        if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
    }

    // MARK: - Writing

    /// Edits `date`'s day, creating it first; a day left empty is dropped.
    private func update(on date: Date, calendar: Calendar, _ change: (inout WinsDay) -> Void) {
        let key = HealthJournalEntry.dayKey(for: date, calendar: calendar)
        var day = days.first(where: { $0.dayKey == key }) ?? WinsDay(day: calendar.startOfDay(for: date), calendar: calendar)
        change(&day)
        days.removeAll { $0.dayKey == key }
        if !day.isEmpty {
            days.append(day)
            days.sort { $0.day > $1.day }
        }
        persist()
    }

    // MARK: - Disk

    private func load() -> [WinsDay] {
        guard let fileURL, let data = try? Data(contentsOf: fileURL) else { return [] }
        do {
            return try JSONDecoder().decode([WinsDay].self, from: data).sorted { $0.day > $1.day }
        } catch {
            AppLog.persistence.error("Wins journal unreadable: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    private func persist() {
        guard let fileURL else { return }
        do {
            try JSONEncoder().encode(days).write(to: fileURL, options: [.atomic, .completeFileProtection])
            // `.atomic` replaces the file, and the exclusion flag lives
            // on the file, not the path.
            var url = fileURL
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try url.setResourceValues(values)
        } catch {
            AppLog.persistence.error("Wins journal not saved: \(error.localizedDescription, privacy: .public)")
        }
    }
}
