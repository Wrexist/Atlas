import SwiftUI
import WidgetKit

/// The snapshot the Watch app mirrors into its App Group container, read
/// the same way the dose, score and vitals providers read it.
enum WatchSnapshotFile {
    static func read() -> WatchData? {
        guard let url = FileManager.default
                .containerURL(forSecurityApplicationGroupIdentifier: AppGroup.identifier)?
                .appendingPathComponent("watch_data.json"),
              let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(WatchData.self, from: data)
    }

    /// The workout the Watch runs by itself, which the phone's snapshot
    /// never carries. Absent unless one is running.
    static func readOfflineWorkout() -> WatchOfflineWorkoutMirror? {
        guard let url = FileManager.default
                .containerURL(forSecurityApplicationGroupIdentifier: AppGroup.identifier)?
                .appendingPathComponent(WatchWorkoutSnapshot.offlineFileName),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(WatchOfflineWorkoutMirror.self, from: data)
    }
}

// MARK: - Workout

struct WatchWorkoutEntry: TimelineEntry {
    let date: Date
    let workout: WatchWorkoutSnapshot?
    let training: WatchTrainingSnapshot?
    /// False before the phone's first push: no count to show yet, which
    /// is not the same as "0 this week".
    var synced = true
    /// Up the Smart Stack before the planned workout and during one.
    var relevance: TimelineEntryRelevance?

    static let placeholder: WatchWorkoutEntry = {
        let bench = WatchWorkoutSnapshot.Exercise(
            id: UUID(), name: "Bench Press", restSeconds: 90,
            sets: (1...4).map { index in
                WatchWorkoutSnapshot.SetRow(
                    id: UUID(), index: index, weightKg: 80, reps: 8,
                    completed: index <= 2, isWarmup: false, logsReps: true
                )
            }
        )
        return WatchWorkoutEntry(
            date: .now,
            workout: WatchWorkoutSnapshot(
                sessionId: UUID(), name: "Push",
                timerStartedAt: .now.addingTimeInterval(-24 * 60),
                pausedElapsedSeconds: nil,
                exercises: [bench], selectedExerciseID: bench.id, rest: nil
            ),
            training: nil
        )
    }()
}

/// The workout in progress, or this week's training between workouts.
/// The Watch app reloads every timeline on each push from the phone, so
/// set changes arrive that way; the timeline only has to flip a rest into
/// "lifting" when its countdown runs out.
struct WatchWorkoutProvider: TimelineProvider {
    func placeholder(in context: Context) -> WatchWorkoutEntry { .placeholder }

    func getSnapshot(in context: Context, completion: @escaping (WatchWorkoutEntry) -> Void) {
        completion(context.isPreview ? .placeholder : entry(at: .now))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WatchWorkoutEntry>) -> Void) {
        let now = Date.now
        var entries = [entry(at: now)]
        if let workout = entries[0].workout, workout.isResting(at: now), let rest = workout.rest {
            entries.append(entry(at: rest.endsAt))
        }
        // A forgotten Watch-run workout falls back to the weekly glance on
        // time, even when the Watch app isn't opened to retire it.
        if let offline = WatchSnapshotFile.readOfflineWorkout(), offline.isShown(at: now) {
            entries.append(entry(at: offline.hiddenAt))
        }
        // The week's count resets on the week boundary even if the reload
        // runs late.
        if let weekEnd = Calendar.current.dateInterval(of: .weekOfYear, for: now)?.end {
            entries.append(entry(at: weekEnd))
        }
        // An entry where the window before the planned workout opens, so
        // the Smart Stack can bring the complication up on time.
        entries += WidgetRelevanceEngine.trainingStarts(WatchSnapshotFile.read()?.dayPlan, after: now)
            .map { entry(at: $0) }
        let next = Calendar.current.date(byAdding: .minute, value: 30, to: now) ?? now
        completion(Timeline(entries: entries.sorted { $0.date < $1.date }, policy: .after(next)))
    }

    /// A workout the Watch runs by itself comes first, the phone's
    /// snapshot never carries it, unless it has sat untouched long enough
    /// to count as abandoned.
    private func entry(at date: Date) -> WatchWorkoutEntry {
        let data = WatchSnapshotFile.read()?.forDisplay(at: date)
        let offline = WatchSnapshotFile.readOfflineWorkout().flatMap { $0.isShown(at: date) ? $0.snapshot : nil }
        let workout = offline ?? data?.workout
        return WatchWorkoutEntry(
            date: date,
            workout: workout,
            training: data?.training,
            synced: data != nil,
            relevance: WidgetRelevanceEngine
                .training(data?.dayPlan, workoutActive: workout != nil, at: date)
                .timelineRelevance
        )
    }
}

struct WatchWorkoutEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: WatchWorkoutEntry

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular: circular
            case .accessoryInline: inline
            default: rectangular
            }
        }
        .containerBackground(for: .widget) { Color.clear }
    }

    private var restInterval: ClosedRange<Date>? {
        guard let workout = entry.workout, workout.isResting(at: entry.date), let rest = workout.rest else { return nil }
        return rest.endsAt.addingTimeInterval(-max(rest.totalSeconds, 1))...rest.endsAt
    }

    // MARK: Circular

    @ViewBuilder
    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            if let workout = entry.workout {
                Circle()
                    .trim(from: 0, to: max(0.001, setProgress(workout)))
                    .stroke(WatchPalette.training, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(3)
                if workout.isPaused {
                    Image(systemName: "pause.fill")
                        .font(.title3)
                        .widgetAccentable()
                } else if let restInterval {
                    Text(timerInterval: restInterval, countsDown: true)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 6)
                        .widgetAccentable()
                } else if workout.totalSets == 0 {
                    Image(systemName: "dumbbell.fill")
                        .font(.title3)
                        .widgetAccentable()
                } else {
                    VStack(spacing: -2) {
                        Text("\(workout.completedSets)")
                            .font(.title3.weight(.bold))
                            .widgetAccentable()
                        Text("/\(workout.totalSets)")
                            .font(.caption2)
                    }
                }
            } else {
                VStack(spacing: -1) {
                    Image(systemName: "dumbbell.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(WatchPalette.training)
                    Text(entry.synced ? (entry.training?.workoutsThisWeek ?? 0).formatted() : "—")
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .widgetAccentable()
                    Text("WEEK")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    // MARK: Rectangular

    @ViewBuilder
    private var rectangular: some View {
        if let workout = entry.workout {
            VStack(alignment: .leading, spacing: 1) {
                Label(workoutName(workout),
                      systemImage: "figure.strengthtraining.traditional")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(WatchPalette.training)
                    .lineLimit(1)
                Group {
                    if let paused = workout.pausedElapsedSeconds {
                        Text("Paused · \(Duration.seconds(paused).formatted(.time(pattern: WatchFormat.elapsedPattern(seconds: paused))))")
                    } else if let restInterval {
                        Text("Rest \(Text(timerInterval: restInterval, countsDown: true))")
                    } else {
                        Text(workout.timerStartedAt, style: .timer)
                    }
                }
                .font(.title3.weight(.bold))
                .monospacedDigit()
                .widgetAccentable()
                Text(detail(workout))
                    .font(.caption2)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 1) {
                Label("Training", systemImage: "dumbbell.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(WatchPalette.training)
                if entry.synced {
                    Text("\(entry.training?.workoutsThisWeek ?? 0) days this week")
                        .font(.headline)
                        .widgetAccentable()
                    Text(lastWorkoutLine)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text("Open Winday on iPhone")
                        .font(.headline)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Inline

    @ViewBuilder
    private var inline: some View {
        if let workout = entry.workout {
            if workout.totalSets == 0 {
                Text(workoutName(workout))
            } else {
                Text("\(workout.completedSets)/\(workout.totalSets) sets · \(workoutName(workout))")
            }
        } else if entry.synced {
            Text("\(entry.training?.workoutsThisWeek ?? 0) days trained this week")
        } else {
            Text("Open Winday on iPhone")
        }
    }

    // MARK: Helpers

    private func setProgress(_ workout: WatchWorkoutSnapshot) -> Double {
        guard workout.totalSets > 0 else { return 0 }
        return min(1, Double(workout.completedSets) / Double(workout.totalSets))
    }

    private func workoutName(_ workout: WatchWorkoutSnapshot) -> String {
        workout.name.isEmpty ? String(localized: "Workout") : workout.name
    }

    /// "Bench Press · 5/12 sets": what's on the bar, then how far through.
    /// A quick workout started on the Watch has no sets until the first
    /// exercise is added, so it says that rather than "0/0 sets".
    private func detail(_ workout: WatchWorkoutSnapshot) -> String {
        guard workout.totalSets > 0 else { return String(localized: "No exercises yet") }
        let sets = String(localized: "\(workout.completedSets)/\(workout.totalSets) sets")
        guard let exercise = workout.upNext?.exercise.name else { return sets }
        return "\(exercise) · \(sets)"
    }

    private var lastWorkoutLine: String {
        guard let last = entry.training?.lastWorkout else { return String(localized: "No workouts yet") }
        let day = last.dayLabel(at: entry.date)
        return last.name.isEmpty ? String(localized: "Last: \(day)") : "\(last.name) · \(day)"
    }

    private var spoken: String {
        guard let workout = entry.workout else {
            guard entry.synced else { return String(localized: "Open Winday on iPhone") }
            return String(localized: "\(entry.training?.workoutsThisWeek ?? 0) days trained this week")
        }
        if workout.isPaused { return String(localized: "Workout paused") }
        if workout.totalSets == 0 { return String(localized: "No exercises yet") }
        if restInterval != nil { return String(localized: "Resting, \(workout.completedSets) of \(workout.totalSets) sets done") }
        return String(localized: "\(workout.completedSets) of \(workout.totalSets) sets done")
    }
}

struct WatchWorkoutWidget: Widget {
    let kind = WatchWorkoutSnapshot.complicationKind
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: WatchWorkoutProvider()) { entry in
            WatchWorkoutEntryView(entry: entry)
                .widgetURL(WatchPage.workout.url)
        }
        .configurationDisplayName("Workout")
        .description("Your workout in progress, or this week's training.")
        .supportedFamilies([.accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

// MARK: - Nutrition

struct WatchNutritionEntry: TimelineEntry {
    let date: Date
    let nutrition: WatchNutritionSnapshot?
    /// False before the phone's first push, so the face asks for a sync
    /// rather than a meal.
    var synced = true
    /// Up the Smart Stack around a meal not yet logged.
    var relevance: TimelineEntryRelevance?

    static let placeholder = WatchNutritionEntry(
        date: .now,
        nutrition: WatchNutritionSnapshot(
            caloriesToday: 1_480, calorieTarget: 2_200,
            proteinToday: 96, proteinTarget: 150,
            mealLoggingStreak: 6, mealEntriesToday: 3
        )
    )
}

/// Today's calories and protein. A snapshot from an earlier day reads as
/// an empty day, and a second entry at midnight empties a full one, so the
/// face never carries yesterday's totals into the morning.
struct WatchNutritionProvider: TimelineProvider {
    func placeholder(in context: Context) -> WatchNutritionEntry { .placeholder }

    func getSnapshot(in context: Context, completion: @escaping (WatchNutritionEntry) -> Void) {
        completion(context.isPreview ? .placeholder : currentEntry())
    }

    /// Between the two, an entry where each meal's window opens, so the
    /// Smart Stack can bring the complication up on time.
    func getTimeline(in context: Context, completion: @escaping (Timeline<WatchNutritionEntry>) -> Void) {
        let now = Date.now
        let calendar = Calendar.current
        let data = WatchSnapshotFile.read()
        let midnight = calendar.startOfDay(for: calendar.date(byAdding: .day, value: 1, to: now) ?? now)
        let moments = ([now, midnight] + WidgetRelevanceEngine.nutritionStarts(data?.dayPlan, after: now)).sorted()
        completion(Timeline(entries: moments.map { entry(data, at: $0) }, policy: .atEnd))
    }

    private func currentEntry() -> WatchNutritionEntry {
        entry(WatchSnapshotFile.read(), at: .now)
    }

    private func entry(_ data: WatchData?, at date: Date) -> WatchNutritionEntry {
        WatchNutritionEntry(
            date: date,
            nutrition: data?.forDisplay(at: date).nutrition,
            synced: data != nil,
            relevance: WidgetRelevanceEngine.nutrition(data?.dayPlan, at: date).timelineRelevance
        )
    }
}

struct WatchNutritionEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: WatchNutritionEntry

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular: circular
            case .accessoryInline: inline
            default: rectangular
            }
        }
        .containerBackground(for: .widget) { Color.clear }
    }

    @ViewBuilder
    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            if let nutrition = entry.nutrition {
                ring(nutrition.calorieProgress, color: WatchPalette.calories, inset: 3)
                ring(nutrition.proteinProgress, color: WatchPalette.protein, inset: 9)
                Text(nutrition.caloriesToday, format: .number)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .minimumScaleFactor(0.6)
                    .padding(.horizontal, 13)
                    .widgetAccentable()
            } else {
                Image(systemName: "fork.knife")
                    .font(.title3)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private func ring(_ progress: Double, color: Color, inset: CGFloat) -> some View {
        Circle()
            .trim(from: 0, to: max(0.001, progress))
            .stroke(color, style: StrokeStyle(lineWidth: 4, lineCap: .round))
            .rotationEffect(.degrees(-90))
            .padding(inset)
    }

    @ViewBuilder
    private var rectangular: some View {
        if let nutrition = entry.nutrition {
            VStack(alignment: .leading, spacing: 2) {
                macroRow(
                    symbol: "flame.fill",
                    value: nutrition.calorieTarget > 0
                        ? "\(nutrition.caloriesToday.formatted()) / \(nutrition.calorieTarget.formatted()) kcal"
                        : "\(nutrition.caloriesToday.formatted()) kcal",
                    progress: nutrition.calorieProgress,
                    color: WatchPalette.calories
                )
                macroRow(
                    symbol: "bolt.fill",
                    value: nutrition.proteinTarget > 0
                        ? "\(nutrition.proteinToday) / \(nutrition.proteinTarget) g"
                        : "\(nutrition.proteinToday) g",
                    progress: nutrition.proteinProgress,
                    color: WatchPalette.protein
                )
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
        } else {
            VStack(alignment: .leading, spacing: 1) {
                Label("Nutrition", systemImage: "fork.knife")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(WatchPalette.calories)
                Text(entry.synced ? LocalizedStringKey("Log a meal on iPhone") : "Open Winday on iPhone")
                    .font(.headline)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func macroRow(symbol: String, value: String, progress: Double, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Label(value, systemImage: symbol)
                .font(.system(.footnote, design: .rounded, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .widgetAccentable()
            ProgressView(value: progress)
                .tint(color)
        }
    }

    @ViewBuilder
    private var inline: some View {
        if let nutrition = entry.nutrition {
            Text("\(nutrition.caloriesToday.formatted()) kcal · \(nutrition.proteinToday) g protein")
        } else {
            Text("Winday Nutrition")
        }
    }

    private var spoken: String {
        guard let nutrition = entry.nutrition else {
            return entry.synced ? String(localized: "No meals logged") : String(localized: "Open Winday on iPhone")
        }
        return String(localized: "\(nutrition.caloriesToday) calories, \(nutrition.proteinToday) grams protein")
    }
}

struct WatchNutritionWidget: Widget {
    let kind = "WatchNutritionWidget"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: WatchNutritionProvider()) { entry in
            WatchNutritionEntryView(entry: entry)
                .widgetURL(WatchPage.nutrition.url)
        }
        .configurationDisplayName("Calories & Protein")
        .description("Today's calories and protein against your targets.")
        .supportedFamilies([.accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}
