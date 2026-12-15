import WidgetKit
import SwiftUI

// MARK: - Timeline Entry

/// Flattened for the same reason `DoseEntry` is: the views render, they
/// don't derive. Volumes arrive already converted into `unitSuffix` so
/// no unit maths happens inside a body.
struct TrainingEntry: TimelineEntry {
    let date: Date
    /// Where the running workout's clock counts from: its start shifted
    /// by the time spent paused, so `Text(style: .timer)` agrees with the
    /// app after a pause and resume. Nil when no workout is running.
    let clockStart: Date?
    /// Elapsed seconds frozen at the open pause, or nil while the clock
    /// runs.
    let pausedElapsed: Int?
    let workoutsThisWeek: Int
    let weeklySets: Int
    let weeklyVolume: Double
    let unitSuffix: String
    let week: [TrainingDay]
    let lastName: String
    let lastWorkoutDay: Date?
    let lastSets: Int
    let lastVolume: Double
    let lastDurationMinutes: Int
    /// The payload couldn't be read: the views draw redacted, not empty.
    var isUnavailable = false
    /// Up the Smart Stack before the planned workout and during one.
    var relevance: TimelineEntryRelevance?

    var isActive: Bool { clockStart != nil }

    /// Nothing to look back on yet — the widget offers the first
    /// workout instead of an empty stat block.
    var hasHistory: Bool { lastWorkoutDay != nil }

    /// An unnamed session falls back to the weekday it happened on — the
    /// payload carries "" rather than a second optional.
    var lastTitle: String {
        guard let day = lastWorkoutDay else { return "" }
        return lastName.isEmpty ? day.formatted(.dateTime.weekday(.wide)) : lastName
    }

    /// "yesterday", "3 days ago", counted from this entry's date.
    var lastWorkoutRelative: String? {
        lastWorkoutDay.map { WidgetData.relativeDay($0, from: date) }
    }

    static var empty: TrainingEntry {
        TrainingEntry(
            date: .now, clockStart: nil, pausedElapsed: nil, workoutsThisWeek: 0,
            weeklySets: 0, weeklyVolume: 0, unitSuffix: "kg",
            week: TrainingDay.week(containing: .now, trained: []),
            lastName: "", lastWorkoutDay: nil, lastSets: 0, lastVolume: 0,
            lastDurationMinutes: 0
        )
    }

    static var placeholder: TrainingEntry {
        let calendar = Calendar.current
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: .now)?.start ?? .now
        let trained = [0, 2, 4]
            .compactMap { calendar.date(byAdding: .day, value: $0, to: weekStart) }
            .filter { $0 <= .now }
        return TrainingEntry(
            date: .now,
            clockStart: nil,
            pausedElapsed: nil,
            workoutsThisWeek: trained.count,
            weeklySets: 42,
            weeklyVolume: 12_480,
            unitSuffix: "kg",
            week: TrainingDay.week(containing: .now, trained: trained),
            lastName: "Push A",
            lastWorkoutDay: .now.addingTimeInterval(-86_400),
            lastSets: 16,
            lastVolume: 4_320,
            lastDurationMinutes: 58
        )
    }
}

/// One day of the Monday-to-Sunday strip.
struct TrainingDay: Hashable {
    let date: Date
    let trained: Bool
    let isToday: Bool
    let isFuture: Bool

    /// The seven days of the week containing `now`, in the user's
    /// calendar, each marked against the days a session started on.
    static func week(
        containing now: Date,
        trained: [Date],
        calendar: Calendar = .current
    ) -> [TrainingDay] {
        guard let interval = calendar.dateInterval(of: .weekOfYear, for: now) else { return [] }
        return (0..<7).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: interval.start) else {
                return nil
            }
            let isToday = calendar.isDate(day, inSameDayAs: now)
            return TrainingDay(
                date: day,
                trained: trained.contains { calendar.isDate($0, inSameDayAs: day) },
                isToday: isToday,
                isFuture: !isToday && day > now
            )
        }
    }
}

// MARK: - Timeline Provider

struct TrainingTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> TrainingEntry { .placeholder }

    func getSnapshot(in context: Context, completion: @escaping (TrainingEntry) -> Void) {
        completion(context.isPreview ? .placeholder : entry(from: WidgetStore.load(), at: .now))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TrainingEntry>) -> Void) {
        let now = Date.now
        let payload = WidgetStore.load()
        let current = entry(from: payload, at: now)
        var entries = [current]
        // WidgetKit may run the reload late; this entry moves today's
        // dot along at midnight, and on a new week resets the week's
        // figures, regardless.
        if case .loaded(let data) = payload {
            entries.append(entry(from: payload, at: WidgetData.nextMidnight(after: now)))
            // An entry where the window before the planned workout opens,
            // so the Smart Stack can rotate Training up on time.
            entries += WidgetRelevanceEngine.trainingStarts(data.dayPlan, after: now)
                .map { entry(from: payload, at: $0) }
            entries.sort { $0.date < $1.date }
        }
        // A running workout's timer ticks on its own; the reload is only
        // there to catch the finish, so it stays cheap either way.
        let next = payload.reloadDate(after: now, minutes: current.isActive ? 15 : 30)
        completion(Timeline(entries: entries, policy: .after(next)))
    }

    private func entry(from payload: WidgetPayload, at date: Date) -> TrainingEntry {
        let data: WidgetData
        switch payload {
        case .missing: return .empty
        case .unreadable:
            var entry = TrainingEntry.placeholder
            entry.isUnavailable = true
            return entry
        case .loaded(let loaded): data = loaded.forDisplay(at: date)
        }
        let last = data.lastWorkout
        return TrainingEntry(
            date: date,
            clockStart: data.activeWorkoutClockStart,
            pausedElapsed: data.activeWorkoutPausedElapsed,
            workoutsThisWeek: data.workoutsThisWeek,
            weeklySets: data.weeklySetCount,
            weeklyVolume: data.volumeInUserUnit(data.weeklyVolumeKg),
            unitSuffix: data.weightSuffix,
            week: TrainingDay.week(containing: date, trained: data.trainingDaysThisWeek),
            lastName: last?.name ?? "",
            lastWorkoutDay: last?.day,
            lastSets: last?.setCount ?? 0,
            lastVolume: data.volumeInUserUnit(last?.volumeKg ?? 0),
            lastDurationMinutes: last?.durationMinutes ?? 0,
            relevance: WidgetRelevanceEngine
                .training(data.dayPlan, workoutActive: data.workoutInProgress, at: date)
                .timelineRelevance
        )
    }
}

// MARK: - Pieces

private let trainingTint = WidgetPalette.training
private let trainingGlyph = "figure.strengthtraining.traditional"

/// Monday to Sunday, a dot per day: filled where a session started,
/// ringed for today, faded for days still to come. The week's rhythm at
/// a glance, which a count alone can't show.
private struct WeekStrip: View {
    let days: [TrainingDay]
    var showsLetters = true
    var dot: CGFloat = 12

    var body: some View {
        HStack(spacing: 0) {
            ForEach(days, id: \.date) { day in
                VStack(spacing: 3) {
                    Color.clear
                        .raisedDisc(day.trained ? trainingTint : WidgetPalette.track)
                        .overlay {
                            if day.isToday && !day.trained {
                                Circle().strokeBorder(trainingTint, lineWidth: 1.5)
                            }
                        }
                        .frame(width: dot, height: dot)
                        .opacity(day.isFuture ? 0.5 : 1)
                        .widgetAccentable(day.trained || day.isToday)
                    if showsLetters {
                        Text(day.date.formatted(.dateTime.weekday(.narrow)))
                            .font(.caption2.weight(day.isToday ? .bold : .medium))
                            .foregroundStyle(day.isToday ? .primary : .secondary)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Trained \(days.filter(\.trained).count) of 7 days this week"))
    }
}

/// The running workout's clock, or the frozen time while it's paused —
/// matching the Live Activity instead of ticking on past it.
private struct WorkoutClock: View {
    let entry: TrainingEntry
    let font: Font

    var body: some View {
        Group {
            if let paused = entry.pausedElapsed {
                Text(Self.frozenTime(paused))
            } else if let start = entry.clockStart {
                Text(start, style: .timer)
            }
        }
        .font(font)
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }

    /// H:MM:SS from the first hour on, M:SS before it, like the running timer.
    static func frozenTime(_ seconds: Int) -> String {
        Duration.seconds(seconds).formatted(
            .time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond)
        )
    }
}

private struct ActiveWorkoutBlock: View {
    let entry: TrainingEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            WorkoutClock(entry: entry, font: .system(.largeTitle, design: .rounded, weight: .bold))
                .foregroundStyle(entry.pausedElapsed == nil ? trainingTint : Color.secondary)
                .widgetAccentable()
            Label(
                entry.pausedElapsed == nil ? LocalizedStringKey("In progress") : "Paused",
                systemImage: entry.pausedElapsed == nil ? "record.circle" : "pause.circle.fill"
            )
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
        }
    }
}

private struct SessionCount: View {
    let count: Int

    var body: some View {
        Text(label)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .contentTransition(.numericText(value: Double(count)))
            .lineLimit(1)
    }

    /// Days trained this week — the days-per-week goal's unit, so two
    /// workouts on one day read as one — with the count set large in the
    /// training tint. Plural forms come from the catalog.
    private var label: AttributedString {
        var text = AttributedString(localized: "\(count) days trained")
        if let number = text.range(of: count.formatted()) {
            text[number].font = .system(.largeTitle, design: .rounded, weight: .bold).monospacedDigit()
            text[number].foregroundColor = trainingTint
        }
        return text
    }
}

/// A user with history but nothing yet this week: point back at the last
/// session instead of a large blue zero.
private struct FreshWeekBlock: View {
    let entry: TrainingEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Fresh week")
                .font(.headline)
            if let relative = entry.lastWorkoutRelative {
                Text("Last: \(entry.lastTitle), \(relative)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
    }
}

private struct FirstWorkoutPrompt: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: "dumbbell.fill")
                .font(.title2)
                .foregroundStyle(trainingTint)
                .widgetAccentable()
            Text("No workouts yet")
                .font(.headline)
            Text("Tap to start your first session.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

private struct StatPair: View {
    let value: String
    let label: LocalizedStringKey
    /// `value` as it should be spoken, where the shown form is
    /// ambiguous aloud ("58m" can be read as "58 meters").
    var spokenValue: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value)
                .font(.subheadline.weight(.bold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label))
        .accessibilityValue(Text(spokenValue ?? value))
    }
}

private func header(_ entry: TrainingEntry) -> WidgetHeader {
    WidgetHeader(
        glyph: trainingGlyph,
        title: entry.isActive ? "Workout" : "This week",
        tint: trainingTint
    )
}

// MARK: - Home screen

private struct SmallTrainingView: View {
    let entry: TrainingEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header(entry)
            Spacer(minLength: 6)
            if entry.isActive {
                ActiveWorkoutBlock(entry: entry)
                Spacer(minLength: 0)
            } else if !entry.hasHistory {
                FirstWorkoutPrompt()
                Spacer(minLength: 0)
            } else {
                if entry.workoutsThisWeek == 0 {
                    FreshWeekBlock(entry: entry)
                } else {
                    SessionCount(count: entry.workoutsThisWeek)
                }
                Spacer(minLength: 6)
                WeekStrip(days: entry.week)
            }
        }
        .widgetBackdrop(trainingTint)
    }
}

private struct MediumTrainingView: View {
    let entry: TrainingEntry

    var body: some View {
        Group {
            if !entry.isActive && !entry.hasHistory {
                // One empty state across the full width, not two half
                // ones next to a "0 sessions" column.
                VStack(alignment: .leading, spacing: 0) {
                    header(entry)
                    Spacer(minLength: 0)
                    FirstWorkoutPrompt()
                    Spacer(minLength: 0)
                }
            } else {
                HStack(spacing: 16) {
                    weekColumn
                    Divider()
                    lastWorkoutColumn
                }
            }
        }
        .widgetBackdrop(trainingTint)
    }

    private var weekColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            header(entry)
            Spacer(minLength: 6)
            if entry.isActive {
                ActiveWorkoutBlock(entry: entry)
            } else if entry.workoutsThisWeek == 0 {
                FreshWeekBlock(entry: entry)
            } else {
                SessionCount(count: entry.workoutsThisWeek)
                Text("\(entry.weeklySets) sets · \(WidgetFormat.volume(entry.weeklyVolume, suffix: entry.unitSuffix))")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            WeekStrip(days: entry.week)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var lastWorkoutColumn: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Last workout")
                .font(.caption2.weight(.semibold))
                .textCase(.uppercase)
                .tracking(0.5)
                .foregroundStyle(.secondary)
            if let relative = entry.lastWorkoutRelative {
                Text(entry.lastTitle)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(relative)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                HStack(spacing: 10) {
                    StatPair(value: "\(entry.lastSets)", label: "sets")
                    StatPair(
                        value: WidgetFormat.duration(minutes: entry.lastDurationMinutes),
                        label: "time",
                        spokenValue: WidgetFormat.spokenDuration(minutes: entry.lastDurationMinutes)
                    )
                    StatPair(value: WidgetFormat.volume(entry.lastVolume, suffix: entry.unitSuffix), label: "volume")
                }
            } else {
                Text("Your first finished session lands here.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Lock screen

private struct CircularTrainingView: View {
    let entry: TrainingEntry

    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                // While a workout runs the glyph names the clock beside
                // it; otherwise the count carries its own label.
                Image(systemName: entry.pausedElapsed == nil ? trainingGlyph : "pause.fill")
                    .font(.caption)
                    .accessibilityLabel(entry.pausedElapsed == nil ? Text("Workout time") : Text("Workout paused"))
                    .accessibilityHidden(!entry.isActive)
                if entry.isActive {
                    WorkoutClock(entry: entry, font: .caption.weight(.bold))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 4)
                } else {
                    Text("\(entry.workoutsThisWeek)")
                        .font(.system(.title3, design: .rounded, weight: .bold))
                        .contentTransition(.numericText(value: Double(entry.workoutsThisWeek)))
                        .accessibilityLabel(Text("\(entry.workoutsThisWeek) days trained this week"))
                }
            }
            .widgetAccentable()
            .accessibilityElement(children: .combine)
        }
    }
}

private struct RectangularTrainingView: View {
    let entry: TrainingEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(headline, systemImage: entry.pausedElapsed == nil ? trainingGlyph : "pause.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .widgetAccentable()
            if entry.isActive {
                WorkoutClock(entry: entry, font: .headline)
            } else {
                Text("\(entry.workoutsThisWeek) days trained")
                    .font(.headline)
                WeekStrip(days: entry.week, showsLetters: false, dot: 8)
            }
        }
        .lineLimit(1)
    }

    private var headline: LocalizedStringKey {
        guard entry.isActive else { return "This week" }
        return entry.pausedElapsed == nil ? "Workout" : "Paused"
    }
}

private struct InlineTrainingView: View {
    let entry: TrainingEntry

    var body: some View {
        if entry.isActive {
            Label {
                if let paused = entry.pausedElapsed {
                    Text("Paused at \(WorkoutClock.frozenTime(paused))")
                } else if let start = entry.clockStart {
                    Text("Workout \(Text(start, style: .timer))")
                }
            } icon: {
                Image(systemName: trainingGlyph)
            }
        } else {
            Label("\(entry.workoutsThisWeek) days trained this week", systemImage: trainingGlyph)
        }
    }
}

// MARK: - Widget

struct TrainingWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TrainingEntry

    var body: some View {
        switch family {
        case .systemMedium: MediumTrainingView(entry: entry)
        case .accessoryCircular: CircularTrainingView(entry: entry).accessoryBackdrop()
        case .accessoryRectangular: RectangularTrainingView(entry: entry).accessoryBackdrop()
        case .accessoryInline: InlineTrainingView(entry: entry).accessoryBackdrop()
        default: SmallTrainingView(entry: entry)
        }
    }
}

struct TrainingWidget: Widget {
    let kind = WidgetData.trainingWidgetKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: TrainingTimelineProvider()) { entry in
            TrainingWidgetView(entry: entry)
                .redacted(reason: entry.isUnavailable ? .placeholder : [])
                .widgetURL(WidgetDeepLink.train)
        }
        .configurationDisplayName("Training")
        .description("Your week at a glance, your last workout, and a live timer while you train.")
        .supportedFamilies([
            .systemSmall, .systemMedium,
            .accessoryCircular, .accessoryRectangular, .accessoryInline,
        ])
    }
}
