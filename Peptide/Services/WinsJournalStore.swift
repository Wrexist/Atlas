import Foundation
import Observation

/// The wins journal, one JSON file in Documents. On-device only, like the
/// health journal: the user's own words about their day never sync.
@MainActor @Observable
final class WinsJournalStore {
    static let shared = WinsJournalStore()

    /// Newest first.
    private(set) var days: [WinsDay] = []

    @ObservationIgnored private let fileURL: URL?

    init(fileURL: URL? = WinsJournalStore.defaultFileURL) {
        #if DEBUG
        // A screenshot run's seeded days, held in memory only.
        if WinsFixture.isRequested {
            self.fileURL = nil
            days = WinsFixture.days().sorted { $0.day > $1.day }
            return
        }
        #endif
        self.fileURL = fileURL
        days = load()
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

    /// The close's "one good thing" for `date`'s day; blank clears it, so
    /// a close that skips it leaves no record.
    func setOneGoodThing(_ text: String, on date: Date = .now, calendar: Calendar = .current) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        update(on: date, calendar: calendar) { $0.oneGoodThing = trimmed.isEmpty ? nil : trimmed }
    }

    /// The result shown when `date`'s day was closed; a second close
    /// the same evening replaces it.
    func setDayResult(_ result: DayResult, on date: Date = .now, calendar: Calendar = .current) {
        update(on: date, calendar: calendar) { $0.dayResult = result }
    }

    /// The results of the `count` days before `date`, yesterday first;
    /// nil for a day not closed.
    func results(before date: Date, count: Int, calendar: Calendar = .current) -> [DayResult?] {
        let start = calendar.startOfDay(for: date)
        return (1...max(1, count)).map { offset in
            calendar.date(byAdding: .day, value: -offset, to: start).flatMap { day(on: $0, calendar: calendar)?.dayResult }
        }
    }

    /// The comeback earned by `date`'s close. Set once: a second close the
    /// same evening keeps the first award.
    func setComeback(points: Int, on date: Date = .now, calendar: Calendar = .current) {
        update(on: date, calendar: calendar) { $0.comebackPoints = $0.comebackPoints ?? points }
    }

    /// The latest day before `date`'s day that was closed with a score.
    func lastClosedDay(before date: Date, calendar: Calendar = .current) -> Date? {
        let start = calendar.startOfDay(for: date)
        return days.first { $0.day < start && $0.dayResult?.closedAt != nil }?.day
    }

    /// Every closed day's score before `date`'s day.
    func scores(before date: Date, calendar: Calendar = .current) -> [Int] {
        let key = HealthJournalEntry.dayKey(for: date, calendar: calendar)
        let start = calendar.startOfDay(for: date)
        return days.filter { $0.dayKey != key && $0.day < start }.compactMap { $0.dayResult?.score }
    }

    /// A backup's journal, merged by `DeviceLocalBackup`.
    func restore(_ restored: [WinsDay]) {
        days = restored.filter { !$0.isEmpty }.sorted { $0.day > $1.day }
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
