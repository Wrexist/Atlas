import Foundation

/// Single dose marker rendered on the Track-tab calendar. Carries enough
/// state for the day cell to render the right-coloured dot (logged),
/// outlined ring (scheduled) or muted ring (missed: a past dose day with
/// nothing logged) plus the per-day detail panel to list the matching
/// cards.
struct CalendarDoseMark: Identifiable, Hashable {
    enum Kind: Hashable { case logged, missed, scheduled }

    let kind: Kind
    let day: Date
    let peptideID: UUID
    let peptideName: String
    /// The compound's real category, so the dot, band and panel vial pick
    /// the same palette as the filter pill instead of a name-inferred one.
    let peptideCategory: PeptideCategory
    let peptideAbbreviation: String
    let protocolID: UUID
    let dose: String
    /// The entry's formatted time for a real entry; the schedule's stored
    /// "h:mm a" key for a synthetic mark.
    let time: String?
    let injectionSite: String?
    /// Set when the mark came from a real ProtocolEntry. Nil for synthetic
    /// marks, which `DataStore.materializeEntry` can turn into one.
    let entryID: UUID?
    /// Status of the owning protocol at the time the mark was built.
    /// Synthetic scheduled marks are only emitted for `.active`, but a
    /// logged entry from a now-paused or completed protocol still shows
    /// on the calendar — render it with a muted treatment so the user
    /// can distinguish historical from active doses.
    let protocolStatus: ProtocolStatus

    /// True when the day panel can open this dose to log or edit it: a real
    /// entry, or a synthetic one whose slot time is known.
    var canOpen: Bool { entryID != nil || time != nil }

    /// Derived from content rather than minted per build, so a rebuilt map
    /// keeps the same identities and `ForEach` can diff and animate it.
    /// Unique per day: logged marks differ by entry, and synthetic marks
    /// are emitted at most once per compound per dose time per day.
    var id: String {
        "\(kind)-\(day.timeIntervalSinceReferenceDate)-\(peptideID)-\(entryID?.uuidString ?? "")-\(time ?? "")"
    }
}

/// Builds a per-day map of marks across both logged entries and scheduled
/// future doses for a given month. Logged comes from `dataStore.entries`
/// directly; scheduled is synthesized by walking each active protocol's
/// schedule (daysOfWeek + cycle window) and emitting one mark per
/// peptide × dose time × day for the dose times that don't already have
/// an entry (so the calendar doesn't double-stamp). A dose
/// day before `today` with nothing logged is `.missed`, not scheduled.
enum DoseDayMap {

    static func build(
        for monthDate: Date,
        entries: [ProtocolEntry],
        protocols: [PeptideProtocol],
        today: Date = Date(),
        calendar: Calendar = .current
    ) -> [Date: [CalendarDoseMark]] {
        let cal = calendar
        let startOfToday = cal.startOfDay(for: today)
        let openKind: (Date) -> CalendarDoseMark.Kind = { day in
            day < startOfToday ? .missed : .scheduled
        }
        let grid = CalendarMonth.grid(for: monthDate, firstWeekday: cal.firstWeekday, calendar: cal)
        guard let monthStart = grid.first, let monthEnd = grid.last else { return [:] }

        var result: [Date: [CalendarDoseMark]] = [:]
        // Minute of day of each real entry's scheduled slot, by day and
        // compound, so a materialized slot hides only its own synthetic
        // mark and not the compound's other doses that day.
        var entryMinutes: [Date: [UUID: Set<Int>]] = [:]

        // Index protocols by ID so we can attach the owning protocol's
        // current status to each logged mark. Used by the detail panel
        // to render historical/paused entries with a muted style.
        let protocolStatusByID = Dictionary(
            protocols.map { ($0.id, $0.status) },
            uniquingKeysWith: { first, _ in first }
        )

        // Real entries inside the visible window, grouped by day. Only a
        // completed entry counts as logged; an open one is missed once
        // its day has passed and scheduled until then.
        for entry in entries {
            let day = cal.startOfDay(for: entry.date)
            guard day >= monthStart && day <= monthEnd else { continue }
            let mark = CalendarDoseMark(
                kind: entry.completed ? .logged : openKind(day),
                day: day,
                peptideID: entry.peptide.id,
                peptideName: entry.peptide.name,
                peptideCategory: entry.peptide.category,
                peptideAbbreviation: entry.peptide.abbreviation,
                protocolID: entry.protocolId,
                dose: entry.displayDose.isEmpty ? String(localized: "Dose not set") : entry.displayDose,
                time: timeString(for: entry.actualTime ?? entry.date, calendar: cal),
                injectionSite: entry.injectionSite,
                entryID: entry.id,
                protocolStatus: protocolStatusByID[entry.protocolId] ?? .active
            )
            result[day, default: []].append(mark)
            entryMinutes[day, default: [:]][entry.peptide.id, default: []]
                .insert(minuteOfDay(entry.date, calendar: cal))
        }

        // Scheduled — for every day in the grid, emit one mark per
        // (active-protocol × peptide × dose time) when the peptide's own
        // schedule (its override, else the protocol default — weekly or
        // every-N-days) lands on that day inside the cycle window. A dose
        // time already covered by a real entry is skipped, and so is a
        // compound another protocol already emitted marks for, so the dot
        // row doesn't show two of the same colour.
        for day in grid {
            for proto in protocols where proto.status == .active {
                // A day it sat paused had nothing due, so it isn't missed.
                guard CyclePhaseEngine.isOnCycle(day, protocol: proto, calendar: cal),
                      !proto.wasPaused(on: day, calendar: cal)
                else { continue }
                for peptide in proto.peptides {
                    let schedule = proto.schedule(for: peptide.id)
                    guard schedule.isActive(on: day, protocolStart: proto.startDate, calendar: cal)
                    else { continue }
                    // One mark per daily dose, so a twice-daily compound
                    // shows two dots and both times, like today's entries.
                    let dose = proto.dose(for: peptide.id)
                    let times: [String?] = schedule.preferredTimes.isEmpty
                        ? [nil]
                        : schedule.preferredTimes.map(Optional.some)
                    let existing = result[day]?.filter { $0.peptideID == peptide.id } ?? []
                    // Another active protocol in this loop already emitted
                    // the shared compound, or real entries fill every slot.
                    if existing.contains(where: { $0.entryID == nil }) || existing.count >= times.count { continue }
                    let takenMinutes = entryMinutes[day]?[peptide.id] ?? []
                    for time in times {
                        // A partly logged day (one slot materialized from
                        // the day panel) keeps its other slots openable.
                        if let time, let minute = minuteOfDay(time), takenMinutes.contains(minute) { continue }
                        let mark = CalendarDoseMark(
                            kind: openKind(day),
                            day: day,
                            peptideID: peptide.id,
                            peptideName: peptide.name,
                            peptideCategory: peptide.category,
                            peptideAbbreviation: peptide.abbreviation,
                            protocolID: proto.id,
                            // Never the database research range: that would present a
                            // reference figure as the user's own dose (Guideline 1.4.1).
                            dose: dose.isEmpty ? String(localized: "Dose not set") : dose,
                            time: time,
                            injectionSite: nil,
                            entryID: nil,
                            // Synthetic marks only emit for active
                            // protocols (the loop's `where` clause).
                            protocolStatus: .active
                        )
                        result[day, default: []].append(mark)
                    }
                }
            }
        }

        return result
    }

    private static func timeString(for date: Date, calendar: Calendar) -> String {
        date.formatted(.dateTime.hour().minute())
    }

    private static func minuteOfDay(_ date: Date, calendar: Calendar) -> Int {
        calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
    }

    /// Minute of day of a schedule's stored "h:mm a" dose time.
    private static func minuteOfDay(_ storedTime: String) -> Int? {
        guard let date = storedTimeParser.date(from: storedTime) else { return nil }
        return minuteOfDay(date, calendar: storedTimeCalendar)
    }

    private static let storedTimeCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }()

    private static let storedTimeParser: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "h:mm a"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = storedTimeCalendar.timeZone
        return formatter
    }()
}
