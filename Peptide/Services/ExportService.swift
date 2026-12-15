import Foundation
@preconcurrency import UIKit

@MainActor
final class ExportService {
    static let shared = ExportService()
    private init() {}

    /// Total-entry cutoff under which the PDF paginates every entry
    /// for a protocol. Above this, the report shows only the recent
    /// `pdfRecentEntryLimit` and references the CSV for the rest.
    /// 90 fits ~3 months of daily dosing in a single PDF section
    /// without the medical-report becoming unreadable.
    nonisolated static let pdfFullDetailLimit: Int = 90

    /// How many recent entries to keep when total > pdfFullDetailLimit.
    /// 30 ≈ one screen / one printed page; the monthly summary above
    /// covers the missing window.
    nonisolated static let pdfRecentEntryLimit: Int = 30

    /// Hoisted out of `monthlyBuckets` — allocating a DateFormatter per
    /// call is the expensive part of an otherwise cheap reduce.
    /// `nonisolated(unsafe)`: the PDF renders off the main actor, and
    /// DateFormatter is thread-safe for formatting; it is never mutated
    /// after this initializer. Its locale follows the language the
    /// report's text resolves to, so month names match the copy around them.
    nonisolated(unsafe) private static let monthFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
        f.dateFormat = "LLLL yyyy"
        return f
    }()

    /// The entries a report counts: a dose still ahead today isn't
    /// missed yet, as in the weekly recap, so a pending one later than
    /// `now` is left out of the totals and the table.
    nonisolated static func reportableEntries(_ entries: [ProtocolEntry], now: Date) -> [ProtocolEntry] {
        entries.filter { $0.completed || $0.date <= now }
    }

    /// Returns one row per month covered by `entries`, newest-first.
    /// Months with zero activity are suppressed. Used by the PDF
    /// monthly-summary block to give the reader a trend view that
    /// stays complete regardless of how many entry rows the body
    /// truncates.
    nonisolated static func monthlyBuckets(for entries: [ProtocolEntry]) -> [PDFMonthlyBucket] {
        guard !entries.isEmpty else { return [] }
        let cal = Calendar.current
        // Drop entries whose month-start can't be derived (would only
        // happen with a severely broken calendar). The previous
        // fallback to the raw `entry.date` produced a bucket keyed on
        // a full timestamp, which the LLLL-yyyy formatter rendered as
        // a day-level label and sorted incoherently.
        let bucketable: [(Date, ProtocolEntry)] = entries.compactMap { entry in
            let comps = cal.dateComponents([.year, .month], from: entry.date)
            guard let monthStart = cal.date(from: comps) else { return nil }
            return (monthStart, entry)
        }
        let grouped = Dictionary(grouping: bucketable, by: \.0)
            .mapValues { $0.map(\.1) }
        return grouped
            .map { monthStart, group -> PDFMonthlyBucket in
                let logged = group.filter(\.completed).count
                let total = group.count
                let pct = Self.compliancePercent(done: logged, total: total)
                return PDFMonthlyBucket(
                    monthStart: monthStart,
                    label: Self.monthFormatter.string(from: monthStart),
                    logged: logged,
                    missed: total - logged,
                    compliancePct: pct
                )
            }
            .sorted { $0.monthStart > $1.monthStart }
    }

    /// Rounded, not truncated, so 2 of 3 reads 67% as it does on the
    /// share card and in the app.
    nonisolated static func compliancePercent(done: Int, total: Int) -> Int {
        guard total > 0 else { return 0 }
        return Int((Double(done) / Double(total) * 100).rounded())
    }

    struct PDFMonthlyBucket: Equatable {
        let monthStart: Date
        let label: String
        let logged: Int
        let missed: Int
        let compliancePct: Int
    }

    // MARK: - CSV Export

    /// `yyyy-MM-dd` in the user's time zone. The bare `.iso8601` style
    /// formats in GMT, which put an evening entry in the Americas on the
    /// next day next to a local-time Time column.
    nonisolated static func calendarDay(_ date: Date, timeZone: TimeZone = .current) -> String {
        date.formatted(Date.ISO8601FormatStyle(timeZone: timeZone).year().month().day())
    }

    func exportProtocolsCSV(protocols: [PeptideProtocol], entries: [ProtocolEntry]) -> String {
        var csv = "Date,Protocol,Peptide,Scheduled Dose,Actual Dose,Time,Injection Site,Completed,Notes\n"

        let sortedEntries = entries.sorted { $0.date > $1.date }

        for entry in sortedEntries {
            let protocolName = protocols.first { $0.id == entry.protocolId }?.name ?? "Unknown"
            let dateStr = Self.calendarDay(entry.date)
            // When the dose was actually taken, matching the PDF row.
            let timeStr = (entry.actualTime ?? entry.date).formatted(.dateTime.hour().minute())
            let actualDose = entry.actualDose ?? entry.dose
            let site = entry.injectionSite ?? ""

            let fields = [
                dateStr,
                csvQuote(protocolName),
                csvQuote(entry.peptide.abbreviation),
                csvQuote(entry.dose),
                csvQuote(actualDose),
                timeStr,
                csvQuote(site),
                "\(entry.completed)",
                csvQuote(entry.notes),
            ]
            csv += fields.joined(separator: ",") + "\n"
        }

        return csv
    }

    // MARK: - Labs

    /// CSV of every blood-work entry. Columns chosen to round-trip
    /// cleanly to a doctor's spreadsheet workflow: ISO date first
    /// (sortable in any tool), panel display name + canonical
    /// unit pair, value, optional source + note. The full lab name
    /// (not the short chip-label) is used so the export reads
    /// without mental decoding ("Total testosterone" vs. "Total T").
    func exportLabsCSV(labs: [LabValue]) -> String {
        var csv = "Date,Panel,Value,Unit,Source,Notes\n"
        let sorted = labs.sorted { $0.date > $1.date }
        for entry in sorted {
            let dateStr = Self.calendarDay(entry.date)
            let value = formatLabValue(entry.value)
            let fields = [
                dateStr,
                csvQuote(entry.panel.displayName),
                csvQuote(value),
                csvQuote(entry.panel.canonicalUnit),
                csvQuote(entry.source ?? ""),
                csvQuote(entry.note ?? ""),
            ]
            csv += fields.joined(separator: ",") + "\n"
        }
        return csv
    }

    // MARK: - Meals

    /// CSV of every meal log entry. Columns: ISO date + time,
    /// meal category, food name, calories, macros in grams, source
    /// (search / barcode / photo / custom). One row per logged
    /// meal so a nutritionist can pivot the table by category +
    /// week without splitting cells.
    func exportMealsCSV(meals: [MealEntry]) -> String {
        var csv = "Date,Time,Category,Name,Calories,Protein,Carbs,Fat,Source\n"
        let sorted = meals.sorted { $0.date > $1.date }
        for entry in sorted {
            let dateStr = Self.calendarDay(entry.date)
            let timeStr = entry.date.formatted(.dateTime.hour().minute())
            let fields = [
                dateStr,
                timeStr,
                csvQuote(entry.category.displayName),
                csvQuote(entry.name),
                "\(entry.calories)",
                "\(entry.proteinG)",
                "\(entry.carbsG)",
                "\(entry.fatG)",
                csvQuote(entry.source.rawValue),
            ]
            csv += fields.joined(separator: ",") + "\n"
        }
        return csv
    }

    // MARK: - Outcome check-ins

    /// CSV of every daily wellness check-in. Five 1-5 scores per
    /// row plus the optional note. Lets the user paste their
    /// history into a spreadsheet and overlay it against any
    /// other column they're already tracking (training load,
    /// supplement schedule, etc.).
    func exportOutcomesCSV(outcomes: [OutcomeEntry]) -> String {
        var csv = "Date,Energy,Sleep,Recovery,Mood,Focus,Note\n"
        let sorted = outcomes.sorted { $0.date > $1.date }
        for entry in sorted {
            let dateStr = Self.calendarDay(entry.date)
            let fields = [
                dateStr,
                "\(entry.energy)",
                "\(entry.sleepQuality)",
                "\(entry.recovery)",
                "\(entry.mood)",
                "\(entry.focus)",
                csvQuote(entry.note ?? ""),
            ]
            csv += fields.joined(separator: ",") + "\n"
        }
        return csv
    }

    // MARK: - Workouts

    /// CSV of every completed set in every finished workout, one row per
    /// set; a finished workout without logged sets gets one row of its own. Workout-level columns (name, duration, note) repeat on each
    /// row so a coach can filter or pivot by exercise without losing the
    /// session context. Date is ISO 8601 with the local offset so the
    /// column sorts correctly and still reads as the lifter's wall clock.
    /// `exerciseName` resolves library ids; the caller passes
    /// `ExerciseLibrary.displayName(for:)` once the library has loaded.
    func exportWorkoutsCSV(
        sessions: [WorkoutSession],
        exerciseName: (String) -> String,
        timeZone: TimeZone = .current
    ) -> String {
        var csv = "Date,Workout,Exercise,Set,Reps,Weight (kg),RPE,Measurement,Load,Seconds,Meters,Set Type,Superset,Duration (min),Set Note,Workout Note\n"
        let dateStyle = Date.ISO8601FormatStyle(timeZoneSeparator: .colon, timeZone: timeZone)
        let finished = sessions.filter { !$0.isActive }.sorted { $0.startedAt > $1.startedAt }
        for session in finished {
            let dateStr = session.startedAt.formatted(dateStyle)
            let minutes = "\(session.elapsedSeconds() / 60)"
            // Quick-logged workouts carry no sets, only a note; keep them
            // as one session-level row so the export doesn't drop them.
            if !session.exercises.contains(where: { $0.sets.contains(where: \.completed) }) {
                let fields: [String] = [dateStr, csvQuote(session.displayName)] + Array(repeating: "", count: 11) + [minutes, "", csvQuote(session.note ?? "")]
                csv += fields.joined(separator: ",") + "\n"
                continue
            }
            for entry in session.exercises.sorted(by: { $0.index < $1.index }) {
                let superset = session.supersetLetter(for: entry.id) ?? ""
                for set in entry.sets.sorted(by: { $0.index < $1.index }) where set.completed {
                    let measurement = set.measurement
                    let kind: String = measurement?.kind.rawValue ?? SetEntry.Measurement.Kind.repetitions.rawValue
                    let load: String = measurement?.load.rawValue ?? SetEntry.Measurement.Load.recorded.rawValue
                    let seconds: String = measurement?.seconds.map { formatPlainNumber($0) } ?? ""
                    let meters: String = measurement?.meters.map { formatPlainNumber($0) } ?? ""
                    let rpe: String = set.rpe.map { formatPlainNumber($0) } ?? ""
                    let fields: [String] = [
                        dateStr,
                        csvQuote(session.displayName),
                        csvQuote(exerciseName(entry.exerciseID)),
                        "\(set.index)",
                        "\(set.reps)",
                        formatPlainNumber(set.weightKg),
                        rpe,
                        // Timed, distance and assisted sets keep their real
                        // values here; Weight (kg) of an assisted set is the
                        // assistance, which Measurement says.
                        kind,
                        load,
                        seconds,
                        meters,
                        set.isWarmup ? "Warm-up" : "Working",
                        superset,
                        minutes,
                        csvQuote(set.note ?? ""),
                        csvQuote(session.note ?? ""),
                    ]
                    csv += fields.joined(separator: ",") + "\n"
                }
            }
        }
        return csv
    }

    /// Up to two decimals with a `.` separator whatever the user's locale:
    /// a Swedish "62,5" would split into two cells.
    private func formatPlainNumber(_ value: Double) -> String {
        value.formatted(
            .number
                .precision(.fractionLength(0...2))
                .grouping(.never)
                .locale(Locale(identifier: "en_US_POSIX"))
        )
    }

    /// Smart number formatter for lab CSV cells. Whole numbers
    /// drop the decimal so "600" exports as "600" not "600.0";
    /// fractional values keep two decimals so a 0.85 ng/mL TSH
    /// reads honestly. Falls back through `String(value)` for
    /// values smaller than 0.01 to avoid scientific notation.
    private func formatLabValue(_ value: Double) -> String {
        if value.truncatingRemainder(dividingBy: 1) == 0 {
            return String(format: "%.0f", value)
        }
        if abs(value) < 0.01 {
            return String(value)
        }
        return String(format: "%.2f", value)
    }

    // MARK: - JSON Backup

    /// v2 backups carry the Train tab (sessions, routines, custom
    /// exercises, PRs) and custom peptides alongside the v1 payload.
    /// v1 omitted all of it, which made "full backup" a silent lie:
    /// export → reinstall → import was the designated no-iCloud
    /// recovery path, and it lost the user's entire workout history.
    /// The training parameters default to empty so callers that only
    /// have protocol data (tests, fixtures) keep working, but the
    /// production call site must pass everything.
    /// `nonisolated` so the export flow can encode years of history off
    /// the main thread; it touches nothing but its Sendable arguments.
    nonisolated func exportFullBackup(
        protocols: [PeptideProtocol],
        entries: [ProtocolEntry],
        profile: UserProfile,
        workoutSessions: [WorkoutSession] = [],
        routines: [Routine] = [],
        customExercises: [CustomExercise] = [],
        personalRecords: [PersonalRecord] = [],
        customPeptides: [Peptide] = [],
        fasts: [FastSession] = [],
        healthWeightIDs: [UUID] = [],
        deviceLocal: DeviceLocalBackup? = nil
    ) -> Data? {
        encodeFullBackup(AppBackup(
            exportDate: Date(),
            version: "2.0",
            protocols: protocols,
            entries: entries,
            profile: profile,
            workoutSessions: workoutSessions,
            routines: routines,
            customExercises: customExercises,
            personalRecords: personalRecords,
            customPeptides: customPeptides,
            fasts: fasts,
            healthWeightIDs: healthWeightIDs,
            deviceLocal: deviceLocal
        ))
    }

    /// Encodes a backup gathered by `AppBackup.current(from:exportDate:)`.
    /// `nonisolated` so years of history encode off the main thread.
    nonisolated func encodeFullBackup(_ backup: AppBackup) -> Data? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            return try encoder.encode(backup)
        } catch {
            AppLog.export.error("exportFullBackup encode failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    // MARK: - PDF Export

    /// `nonisolated` so the export flow can render many protocols off the
    /// main thread; it reads only its value-type arguments.
    // swiftlint:disable:next function_body_length
    nonisolated func exportPDF(protocols: [PeptideProtocol], entries: [ProtocolEntry], profile: UserProfile, now: Date = Date()) throws -> Data {
        let entries = Self.reportableEntries(entries, now: now)
        let pageWidth: CGFloat = 612
        let pageHeight: CGFloat = 792
        let margin: CGFloat = 48
        let contentWidth = pageWidth - margin * 2
        let pageRect = CGRect(x: 0, y: 0, width: pageWidth, height: pageHeight)

        let format = UIGraphicsPDFRendererFormat()
        let reportTitle = String(localized: "Winday Protocol Report", comment: "PDF export title")
        format.documentInfo = [
            kCGPDFContextTitle as String: reportTitle,
            kCGPDFContextAuthor as String: "Winday",
        ]

        let renderer = UIGraphicsPDFRenderer(bounds: pageRect, format: format)

        let data = renderer.pdfData { ctx in
            var y: CGFloat = margin

            // MARK: Helpers

            func startPage() {
                ctx.beginPage()
                y = margin
            }

            /// True when it started a new page, so a table can repeat its header.
            @discardableResult
            func checkPageBreak(for height: CGFloat) -> Bool {
                guard y + height > pageHeight - margin - 20 else { return false }
                startPage()
                return true
            }

            @discardableResult
            func drawText(
                _ text: String,
                font: UIFont,
                color: UIColor = .black,
                x: CGFloat = margin,
                width: CGFloat = contentWidth,
                align: NSTextAlignment = .left
            ) -> CGFloat {
                let style = NSMutableParagraphStyle()
                style.alignment = align
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .foregroundColor: color,
                    .paragraphStyle: style,
                ]
                let bounds = text.boundingRect(
                    with: CGSize(width: width, height: 2000),
                    options: .usesLineFragmentOrigin,
                    attributes: attrs,
                    context: nil
                )
                let h = ceil(bounds.height)
                text.draw(in: CGRect(x: x, y: y, width: width, height: h), withAttributes: attrs)
                return h
            }

            // Measures text height without drawing — used to pre-compute row height
            // so checkPageBreak gets the real value before any drawing occurs.
            func measureText(_ text: String, font: UIFont, width: CGFloat) -> CGFloat {
                let attrs: [NSAttributedString.Key: Any] = [.font: font]
                let bounds = text.boundingRect(
                    with: CGSize(width: width, height: 2000),
                    options: .usesLineFragmentOrigin,
                    attributes: attrs,
                    context: nil
                )
                return ceil(bounds.height)
            }

            func drawRule(color: UIColor = UIColor(white: 0.82, alpha: 1)) {
                color.setFill()
                UIBezierPath(rect: CGRect(x: margin, y: y, width: contentWidth, height: 0.5)).fill()
                y += 0.5
            }

            // MARK: Fonts & colors

            let titleFont   = UIFont.boldSystemFont(ofSize: 20)
            let sectionFont = UIFont.boldSystemFont(ofSize: 12)
            let labelFont   = UIFont.systemFont(ofSize: 9, weight: .semibold)
            let bodyFont    = UIFont.systemFont(ofSize: 9)
            let captionFont = UIFont.systemFont(ofSize: 8)

            let accentColor = UIColor(red: 0.38, green: 0.60, blue: 1.0, alpha: 1)
            let mutedColor  = UIColor(white: 0.50, alpha: 1)
            let greenColor  = UIColor(red: 0.18, green: 0.72, blue: 0.42, alpha: 1)
            let redColor    = UIColor(red: 0.85, green: 0.30, blue: 0.30, alpha: 1)

            // Table column x-positions
            let cDate: CGFloat = margin
            let cPep: CGFloat = margin + 72
            let cDose: CGFloat = margin + 187
            let cTime: CGFloat = margin + 267
            let cSite: CGFloat = margin + 342
            let cDone: CGFloat = margin + 442

            // MARK: Page 1 — header + summary

            startPage()

            let titleH = drawText(reportTitle, font: titleFont, color: accentColor)
            y += titleH + 4

            let userName = profile.name.trimmingCharacters(in: .whitespaces).isEmpty
                ? String(localized: "Winday User", comment: "PDF export — fallback when the profile has no name")
                : profile.name
            let dateStr = Date().formatted(date: .long, time: .omitted)
            let subH = drawText(
                String(localized: "\(userName)  ·  Exported \(dateStr)", comment: "PDF export subtitle — name and export date"),
                font: captionFont, color: mutedColor
            )
            y += subH + 12

            drawRule(color: accentColor.withAlphaComponent(0.5))
            y += 14

            let sumTH = drawText(String(localized: "SUMMARY", comment: "PDF export section heading"), font: sectionFont)
            y += sumTH + 8

            let completedDoses = entries.filter(\.completed).count
            let compliancePct  = Self.compliancePercent(done: completedDoses, total: entries.count)
            let activeCount    = protocols.filter { $0.status == .active }.count

            for (label, value) in [
                (String(localized: "Active Protocols"), String(localized: "\(activeCount) of \(protocols.count)")),
                (String(localized: "Doses Logged"), String(localized: "\(completedDoses) of \(entries.count)")),
                (String(localized: "Overall Adherence"), "\(compliancePct)%"),
            ] {
                let h = drawText(label, font: bodyFont, color: mutedColor)
                drawText(value, font: labelFont, x: pageWidth - margin - 60, width: 60, align: .right)
                y += h + 5
            }

            y += 12
            drawRule()
            y += 14

            // MARK: Per-protocol sections

            for proto in protocols {
                let protoEntries = entries
                    .filter { $0.protocolId == proto.id }
                    .sorted { $0.date > $1.date }
                let done = protoEntries.filter(\.completed).count
                let pct  = Self.compliancePercent(done: done, total: protoEntries.count)

                checkPageBreak(for: 80)

                // Protocol header. The name stops short of the 60 pt status
                // column so a long name wraps instead of running into it.
                let proH = drawText(proto.name, font: sectionFont, width: contentWidth - 70)
                drawText(proto.status.displayName, font: captionFont,
                         color: mutedColor, x: pageWidth - margin - 60, width: 60, align: .right)
                y += proH + 3

                let startStr   = proto.startDate.formatted(date: .abbreviated, time: .omitted)
                let peptideStr = proto.peptides.map(\.abbreviation).joined(separator: ", ")
                let metaH = drawText(
                    String(localized: "Started \(startStr)  ·  \(proto.cycleLengthWeeks)w cycle  ·  \(pct)% adherence",
                           comment: "PDF export — protocol start date, cycle length in weeks, adherence percent"),
                    font: captionFont, color: mutedColor
                )
                y += metaH + 2
                let pepH = drawText(peptideStr, font: captionFont, color: mutedColor)
                y += pepH + 8

                // Monthly summary block — always present, lossless.
                // Drawn before the per-entry table so users skimming
                // the PDF for trends don't need to scroll through
                // hundreds of rows. Months with zero activity are
                // suppressed.
                let monthlyBuckets = Self.monthlyBuckets(for: protoEntries)
                if !monthlyBuckets.isEmpty {
                    let summaryHeaderH = drawText(String(localized: "MONTHLY SUMMARY", comment: "PDF export section heading"),
                        font: labelFont, color: mutedColor)
                    y += summaryHeaderH + 3
                    drawRule()
                    y += 5
                    for bucket in monthlyBuckets {
                        checkPageBreak(for: 18)
                        let lineH = drawText(
                            String(localized: "\(bucket.label)  ·  \(bucket.logged) logged · \(bucket.missed) missed · \(bucket.compliancePct)% adherence",
                                   comment: "PDF export — month, logged doses, missed doses, adherence percent"),
                            font: captionFont
                        )
                        y += lineH + 3
                    }
                    y += 6
                }

                guard !protoEntries.isEmpty else {
                    let emptyH = drawText(String(localized: "No entries recorded.", comment: "PDF export — protocol with no entries"), font: captionFont, color: mutedColor)
                    y += emptyH + 10
                    drawRule()
                    y += 14
                    continue
                }

                // Table header row — kept with the first entry row and
                // repeated on every page the table continues onto.
                let headerColumns: [(String, CGFloat, CGFloat)] = [
                    (String(localized: "DATE", comment: "PDF export table column"), cDate, 68.0),
                    (String(localized: "PEPTIDE", comment: "PDF export table column"), cPep, 110.0),
                    (String(localized: "DOSE", comment: "PDF export table column"), cDose, 75.0),
                    (String(localized: "TIME", comment: "PDF export table column"), cTime, 70.0),
                    (String(localized: "SITE", comment: "PDF export table column"), cSite, 95.0),
                    (String(localized: "DONE", comment: "PDF export table column"), cDone, 40.0),
                ]
                let headerHeight = headerColumns
                    .map { measureText($0.0, font: labelFont, width: $0.2) }
                    .max() ?? 12
                func drawTableHeader() {
                    drawRule()
                    y += 4
                    for (text, x, width) in headerColumns {
                        drawText(text, font: labelFont, color: mutedColor, x: x, width: width)
                    }
                    y += headerHeight + 3
                    drawRule()
                    y += 5
                }
                checkPageBreak(for: 4 + headerHeight + 3 + 5 + 1 + 18)
                drawTableHeader()

                // Entry rows. Two modes based on volume:
                //   - ≤ Self.pdfFullDetailLimit (90): paginate every
                //     entry. Multi-page output but lossless.
                //   - > limit: show only the 30 most-recent and
                //     cross-reference the CSV export for the rest.
                // The prior implementation hard-capped at 60 with no
                // monthly summary and no CSV pointer, which silently
                // dropped data for any daily-dosing user past two
                // months of history.
                let entriesToRender = protoEntries.count <= Self.pdfFullDetailLimit
                    ? Array(protoEntries)
                    : Array(protoEntries.prefix(Self.pdfRecentEntryLimit))

                for entry in entriesToRender {
                    let dateVal = entry.date.formatted(date: .abbreviated, time: .omitted)
                    let timeVal = (entry.actualTime ?? entry.date).formatted(.dateTime.hour().minute())
                    let doseVal = entry.actualDose ?? entry.dose
                    let siteVal = entry.injectionSite.map { raw in
                        InjectionSite(rawValue: raw).map { String(localized: $0.displayName) } ?? raw
                    } ?? "—"
                    let doneVal = entry.completed
                        ? String(localized: "Yes", comment: "PDF export — dose taken")
                        : String(localized: "No", comment: "PDF export — dose not taken")

                    let rowH = [
                        measureText(dateVal, font: bodyFont, width: 68),
                        measureText(entry.peptide.abbreviation, font: bodyFont, width: 110),
                        measureText(doseVal, font: bodyFont, width: 75),
                        measureText(timeVal, font: bodyFont, width: 70),
                        measureText(siteVal, font: bodyFont, width: 95),
                        measureText(doneVal, font: bodyFont, width: 40),
                    ].max() ?? 14
                    if checkPageBreak(for: rowH + 3) {
                        drawTableHeader()
                    }

                    for (text, x, width) in [
                        (dateVal, cDate, 68.0),
                        (entry.peptide.abbreviation, cPep, 110.0),
                        (doseVal, cDose, 75.0),
                        (timeVal, cTime, 70.0),
                        (siteVal, cSite, 95.0),
                    ] {
                        drawText(text, font: bodyFont, x: x, width: width)
                    }
                    let doneColor: UIColor = entry.completed ? greenColor : redColor
                    drawText(doneVal, font: bodyFont, color: doneColor, x: cDone, width: 40)
                    y += rowH + 3
                }

                if protoEntries.count > entriesToRender.count {
                    let hidden = protoEntries.count - entriesToRender.count
                    let moreH = drawText(
                        String(localized: "… \(hidden) earlier entries · use the CSV export in Profile → Settings → Data Export for the complete log",
                               comment: "PDF export — entries left out of the table"),
                        font: captionFont, color: mutedColor
                    )
                    y += moreH + 3
                }

                y += 10
                drawRule()
                y += 14
            }

            // Footer
            y = pageHeight - margin + 6
            drawText(
                String(localized: "Generated by Winday  ·  \(Date().formatted(date: .abbreviated, time: .shortened))",
                       comment: "PDF export footer — generation date and time"),
                font: captionFont, color: mutedColor, align: .center
            )
        }

        guard !data.isEmpty else {
            AppLog.export.error("exportPDF produced empty data")
            throw ExportError.pdfGenerationFailed
        }
        return data
    }

    // MARK: - File URLs

    /// Strips path separators from a caller-supplied filename so a
    /// future code path can't pass `"../../Library/Preferences/..."`
    /// and write outside the temp directory. All current callers use
    /// safe literals, but the API was wide enough to be a latent
    /// path-traversal surface.
    private static func safeFilename(_ filename: String) -> String {
        let cleaned = (filename as NSString).lastPathComponent
        return cleaned.isEmpty ? "atlas-export" : cleaned
    }

    func writeCSV(_ content: String, filename: String) -> URL? {
        write(Data(content.utf8), filename: filename, kind: "CSV")
    }

    func writeJSON(_ data: Data, filename: String) -> URL? {
        write(data, filename: filename, kind: "JSON")
    }

    func writePDF(_ data: Data, filename: String) -> URL? {
        write(data, filename: filename, kind: "PDF")
    }

    /// Export files live in their own temp subfolder so they can be swept
    /// as a set: the share sheet hands the file to another app, and
    /// nothing tells us reliably when that app has finished reading it.
    /// Each new export clears the previous ones instead, so at most one
    /// export (the one just shared) is ever left on disk.
    static var exportDirectory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("Exports", isDirectory: true)
    }

    /// Removes every export file. Called before each new export and by
    /// "Delete all data".
    func clearExports() {
        let directory = Self.exportDirectory
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        do {
            try FileManager.default.removeItem(at: directory)
        } catch {
            AppLog.export.error("clearExports failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func write(_ data: Data, filename: String, kind: String) -> URL? {
        let safe = Self.safeFilename(filename)
        clearExports()
        let directory = Self.exportDirectory
        let url = directory.appendingPathComponent(safe)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            // `UnlessOpen` rather than `complete`: the receiving share
            // extension (Files, AirDrop, a cloud-drive upload) may still be
            // streaming the file when the user locks the phone. Complete
            // protection would revoke that open handle ~10 s after lock and
            // fail the transfer; `UnlessOpen` keeps an already-open handle
            // readable while still refusing any new open while locked.
            try data.write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
            return url
        } catch {
            AppLog.export.error("write\(kind, privacy: .public) \(safe, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private func csvQuote(_ raw: String) -> String {
        // Meal names come from Open Food Facts and AI scans; a leading
        // formula character would execute when the CSV opens in a spreadsheet.
        let isFormula = raw.first.map { "=+-@\t\r".contains($0) } == true && Double(raw) == nil
        let value = isFormula ? "'" + raw : raw
        if value.contains(",") || value.contains("\"") || value.contains("\n") || value.contains("\r") {
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return value
    }
}

struct AppBackup: Codable, Sendable {
    let exportDate: Date
    let version: String
    let protocols: [PeptideProtocol]
    let entries: [ProtocolEntry]
    let profile: UserProfile
    // v2 additions. Optional so a v1 backup (which has none of these
    // keys) still decodes; `nil` means "this backup predates training
    // data" and the import leaves the live training store untouched,
    // while `[]` in a v2 backup genuinely means "user had none".
    var workoutSessions: [WorkoutSession]?
    var routines: [Routine]?
    var customExercises: [CustomExercise]?
    var personalRecords: [PersonalRecord]?
    var customPeptides: [Peptide]?
    /// Fasting history. Optional for the same reason: `nil` (a backup
    /// from before fasts were carried) leaves the live fasts alone.
    var fasts: [FastSession]?
    /// The weigh-ins in `profile.weightHistory` that came from Apple
    /// Health. A restore keeps them on the device it lands on instead of
    /// writing them to the synced profile. Nil in older backups.
    var healthWeightIDs: [UUID]?
    /// This device's stores that never sync. Nil in older backups, and a
    /// restore then leaves them as they are.
    var deviceLocal: DeviceLocalBackup?

    init(
        exportDate: Date,
        version: String,
        protocols: [PeptideProtocol],
        entries: [ProtocolEntry],
        profile: UserProfile,
        workoutSessions: [WorkoutSession]? = nil,
        routines: [Routine]? = nil,
        customExercises: [CustomExercise]? = nil,
        personalRecords: [PersonalRecord]? = nil,
        customPeptides: [Peptide]? = nil,
        fasts: [FastSession]? = nil,
        healthWeightIDs: [UUID]? = nil,
        deviceLocal: DeviceLocalBackup? = nil
    ) {
        self.exportDate = exportDate
        self.version = version
        self.protocols = protocols
        self.entries = entries
        self.profile = profile
        self.workoutSessions = workoutSessions
        self.routines = routines
        self.customExercises = customExercises
        self.personalRecords = personalRecords
        self.customPeptides = customPeptides
        self.fasts = fasts
        self.healthWeightIDs = healthWeightIDs
        self.deviceLocal = deviceLocal
    }
}

extension AppBackup {
    /// Everything a full backup holds, read from the live stores. The
    /// manual export, the daily restore point and the pre-restore safety
    /// copy all gather through here, so a store added to backups lands in
    /// every copy. Callers await `DataStore.awaitEntryBackfill()` first so
    /// a copy taken right after a cold launch holds the whole history.
    @MainActor
    static func current(from dataStore: DataStore, exportDate: Date) -> AppBackup {
        let profile = dataStore.profile
        return AppBackup(
            exportDate: exportDate,
            version: "2.0",
            protocols: dataStore.protocols,
            entries: dataStore.entries,
            profile: profile,
            workoutSessions: dataStore.allWorkoutSessionsForBackup(),
            routines: dataStore.routinesForBackup(),
            customExercises: dataStore.customExercisesForBackup(),
            personalRecords: dataStore.personalRecordsForBackup(),
            customPeptides: dataStore.customPeptides,
            fasts: SwiftDataRepository.shared.loadFasts(),
            healthWeightIDs: SwiftDataRepository.shared.healthWeightImportIDs(in: profile),
            deviceLocal: DeviceLocalBackup.current()
        )
    }
}

enum ExportError: Error, LocalizedError {
    case pdfGenerationFailed

    var errorDescription: String? {
        switch self {
        case .pdfGenerationFailed: "PDF report could not be generated."
        }
    }
}
