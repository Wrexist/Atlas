import SwiftUI

/// The journal on the Biology tab: one tap sets today's mood, a note
/// says why, and Ask Atlas can read the last two weeks next to the
/// signals. Once today's check-in exists the mood is its mood, the same
/// one Today asks for, so the question is answered once; before that the
/// pick is kept in the journal. The notes stay on this device. Moods
/// logged in Apple Health (State of Mind) fill the days Atlas has no
/// answer for, captioned "From Health"; they are never written back.
struct HealthJournalCard: View {
    var healthMoods: [HealthMood] = []
    var onReflect: () -> Void

    @Environment(DataStore.self) private var dataStore
    @State private var store = HealthJournalStore.shared
    @State private var editingNote = false
    @State private var showHistory = false

    /// Today's journal day, its mood read from today's check-in. Nil
    /// until either holds something for today.
    private var today: HealthJournalEntry? {
        let entries = store.entry(on: .now).map { [$0] } ?? []
        let outcomes = dataStore.outcome().map { [$0] } ?? []
        return HealthJournalEntry.withCheckInMoods(entries, outcomes: outcomes, addingCheckInDays: true).first
    }

    /// Today's mood and where it came from: Atlas's when today has one,
    /// else Health's.
    private var todayMood: StateOfMindEngine.Day? {
        let atlas = today.map { [$0] } ?? []
        return StateOfMindEngine.days(atlas: atlas, health: healthMoods, calendar: .current)[Calendar.current.startOfDay(for: .now)]
    }

    /// Days only Health has a mood for, oldest first.
    private var healthFilledDays: [StateOfMindEngine.Day] {
        let atlas = HealthJournalEntry.withCheckInMoods(
            store.entries,
            outcomes: dataStore.profile.outcomeHistory,
            addingCheckInDays: true
        )
        return StateOfMindEngine.healthFilledDays(atlas: atlas, health: healthMoods, calendar: .current)
    }

    /// The latest few of them before today, newest first.
    private var earlierHealthDays: [StateOfMindEngine.Day] {
        let earlier = healthFilledDays.filter { !Calendar.current.isDateInToday($0.date) }
        return Array(earlier.suffix(Self.earlierHealthDayLimit).reversed())
    }

    private static let earlierHealthDayLimit = 3

    /// Days Ask Atlas can reflect on: the journal days its brief carries,
    /// noted days, check-in days and days filled from Health alike.
    private var reflectableDayCount: Int {
        let outcomes = dataStore.profile.outcomeHistory
        return BiologyBriefEngine.recentJournal(journal: store.entries, outcomes: outcomes).count
            + BiologyBriefEngine.recentHealthDays(journal: store.entries, outcomes: outcomes, healthMoods: healthMoods).count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack(alignment: .firstTextBaseline) {
                HomeSectionHeader(title: "Journal", subtitle: "Anything worth noting today?", marked: true)
                if !store.entries.isEmpty || !healthFilledDays.isEmpty {
                    Button("See all") { showHistory = true }
                        .font(AppFont.subheadline)
                        .fontWeight(.semibold)
                        .foregroundStyle(AppColor.accentPrimary)
                        .minimumHitArea()
                        .buttonStyle(.plain)
                        .fixedSize()
                }
            }

            GlassCard {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    VStack(alignment: .leading, spacing: Spacing.sm) {
                        moodPicker
                        if todayMood?.source == .health {
                            FromHealthCaption()
                        }
                    }
                    if let today {
                        noteRow(today)
                    }
                    if !earlierHealthDays.isEmpty {
                        VStack(alignment: .leading, spacing: Spacing.sm) {
                            ForEach(earlierHealthDays, id: \.date) { day in
                                HealthMoodDayRow(day: day)
                            }
                        }
                    }
                    if reflectableDayCount >= 3 {
                        Button(action: onReflect) {
                            Label("Find patterns in your journal", systemImage: "sparkles")
                                .font(AppFont.scaled(16, weight: .semibold))
                                .foregroundStyle(AppColor.accentPrimary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .minimumHitArea()
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .biologyCardReveal()
        .sheet(isPresented: $editingNote) {
            if let today {
                HealthJournalNoteSheet(entry: today) { note in
                    store.save(mood: today.mood, note: note)
                }
                .liquidGlassPresentation(detents: [.medium, .large])
            }
        }
        .sheet(isPresented: $showHistory) {
            HealthJournalHistorySheet(healthMoods: healthMoods)
                .environment(dataStore)
                .liquidGlassPresentation()
        }
    }

    private var moodPicker: some View {
        HStack(spacing: Spacing.xs) {
            ForEach(HealthJournalEntry.Mood.allCases, id: \.self) { mood in
                let selected = todayMood?.mood == mood
                Button {
                    Haptics.selection()
                    AppAnimation.with(AppAnimation.springSnappy) {
                        if !dataStore.logMood(mood.rawValue) {
                            store.save(mood: mood, note: store.entry(on: .now)?.note ?? "")
                        }
                    }
                } label: {
                    VStack(spacing: Spacing.xs) {
                        // Today's pick is the one filled disc, in the
                        // page's accent: the label names the mood, so a
                        // hue per mood would only add a palette.
                        Image(systemName: mood.icon)
                            .font(AppFont.scaled(20, weight: .semibold))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(selected ? AppColor.onAccent : AppColor.textSecondary)
                            .frame(width: 44, height: 44)
                            .background {
                                Circle().fill(selected ? AppColor.accentFill : AppColor.surfaceSecondary)
                            }
                            .scaleEffect(selected ? 1.08 : 1)
                        Text(mood.label)
                            .font(AppFont.scaled(11, weight: selected ? .semibold : .regular))
                            .foregroundStyle(AppColor.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(ScalePressStyle(pressedScale: 0.94))
                .accessibilityLabel(Text(mood.label))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private func noteRow(_ entry: HealthJournalEntry) -> some View {
        Button { editingNote = true } label: {
            HStack(spacing: Spacing.sm) {
                Image(systemName: entry.note.isEmpty ? "square.and.pencil" : "text.quote")
                    .font(AppFont.scaled(13, weight: .semibold))
                    .foregroundStyle(AppColor.textSecondary)
                    .accessibilityHidden(true)
                Text(entry.note.isEmpty ? String(localized: "Add a note about today") : entry.note)
                    .font(AppFont.scaled(16))
                    .foregroundStyle(entry.note.isEmpty ? AppColor.textSecondary : AppColor.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(AppFont.scaled(11, weight: .semibold))
                    .foregroundStyle(AppColor.textTertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

extension HealthJournalEntry.Mood {
    var label: String {
        switch self {
        case .awful: String(localized: "Awful")
        case .low:   String(localized: "Low")
        case .okay:  String(localized: "Okay")
        case .good:  String(localized: "Good")
        case .great: String(localized: "Great")
        }
    }

    var icon: String {
        switch self {
        case .awful: "cloud.bolt.rain.fill"
        case .low:   "cloud.rain.fill"
        case .okay:  "cloud.sun.fill"
        case .good:  "sun.max.fill"
        case .great: "sparkles"
        }
    }

    /// Red through amber and grey to green. `good` is a yellow-green between
    /// `okay` and `great`: it was the sleep gold, which sat 1.1:1 from
    /// `low`'s amber and made a good day look like a bad one.
    var tint: Color {
        switch self {
        case .awful: AppColor.negative
        case .low:   AppColor.warning
        case .okay:  AppColor.textSecondary
        case .good:  AppColor.positive.mix(with: AppColor.warning, by: 0.35)
        case .great: AppColor.positive
        }
    }
}

/// Writes or edits the note for one journal day.
struct HealthJournalNoteSheet: View {
    let entry: HealthJournalEntry
    let onSave: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var note: String
    @FocusState private var focused: Bool

    init(entry: HealthJournalEntry, onSave: @escaping (String) -> Void) {
        self.entry = entry
        self.onSave = onSave
        _note = State(initialValue: entry.note)
    }

    var body: some View {
        NavigationStack {
            EditorPage {
                EditorSection(footer: Text("Stays on this device. Ask Winday reads it only when you allow it.")) {
                    EditorStackedRow("Note") {
                        TextField("Sleep, stress, training, how your body feels…", text: $note, axis: .vertical)
                            .lineLimit(4...10)
                            .focused($focused)
                    }
                }
            }
            .navigationTitle(entry.day.formatted(.dateTime.weekday(.wide).day().month()))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(note)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear { focused = true }
        }
    }
}

/// "From Health" under a mood Atlas read from Apple Health's State of Mind.
struct FromHealthCaption: View {
    var body: some View {
        Label("From Health", systemImage: "heart.text.square")
            .font(AppFont.scaled(11, weight: .medium))
            .foregroundStyle(AppColor.textTertiary)
    }
}

/// One day whose mood came from Apple Health: the mood, the feelings
/// logged with it, and where it came from.
struct HealthMoodDayRow: View {
    let day: StateOfMindEngine.Day

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.md) {
            Image(systemName: day.mood.icon)
                .font(AppFont.scaled(16, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(day.mood.tint)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(day.date.formatted(.dateTime.weekday(.abbreviated).day().month()))
                    .font(AppFont.scaled(16, weight: .semibold))
                    .foregroundStyle(AppColor.textPrimary)
                Text(moodLine)
                    .font(AppFont.scaled(13))
                    .foregroundStyle(AppColor.textSecondary)
                FromHealthCaption()
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private var moodLine: String {
        ([day.mood.label] + day.labels).joined(separator: " · ")
    }
}

/// Every journal day, newest first, with swipe to delete and Undo. Each
/// day's mood is that day's check-in mood. Days only Apple Health has a
/// mood for sit between them, captioned and not deletable: they live in
/// Health, not in the journal.
struct HealthJournalHistorySheet: View {
    var healthMoods: [HealthMood] = []

    @Environment(\.dismiss) private var dismiss
    @Environment(DataStore.self) private var dataStore
    @State private var store = HealthJournalStore.shared
    @State private var deleted: [HealthJournalEntry] = []
    @State private var isUndoShowing = false
    @State private var undoToastID = 0

    private enum Row: Identifiable {
        case journal(HealthJournalEntry)
        case health(StateOfMindEngine.Day)

        var id: String {
            switch self {
            case .journal(let entry): entry.id.uuidString
            case .health(let day): "health-\(day.date.timeIntervalSinceReferenceDate)"
            }
        }

        var day: Date {
            switch self {
            case .journal(let entry): entry.day
            case .health(let day): day.date
            }
        }
    }

    /// Health fills only days with neither a journal entry nor a check-in,
    /// so a check-in day without a note stays out of the list as before.
    private var rows: [Row] {
        let outcomes = dataStore.profile.outcomeHistory
        let entries = HealthJournalEntry.withCheckInMoods(store.entries, outcomes: outcomes, addingCheckInDays: false)
        let answered = HealthJournalEntry.withCheckInMoods(store.entries, outcomes: outcomes, addingCheckInDays: true)
        let fromHealth = StateOfMindEngine.healthFilledDays(atlas: answered, health: healthMoods, calendar: .current)
        return (entries.map(Row.journal) + fromHealth.map(Row.health)).sorted { $0.day > $1.day }
    }

    var body: some View {
        let visible = rows
        return NavigationStack {
            List {
                ForEach(visible) { row in
                    switch row {
                    case .journal(let entry):
                        journalRow(entry)
                    case .health(let day):
                        HealthMoodDayRow(day: day)
                            .padding(.vertical, Spacing.xxs)
                            .editorListRow()
                            .deleteDisabled(true)
                    }
                }
                .onDelete { offsets in
                    delete(offsets.compactMap { offset -> UUID? in
                        if case .journal(let entry) = visible[offset] { return entry.id }
                        return nil
                    })
                }
            }
            .editorListStyle()
            .overlay {
                if visible.isEmpty {
                    EmptyStateView(
                        icon: "book.closed",
                        title: "No entries yet",
                        message: "Your daily mood and notes show up here.",
                        style: .compact
                    )
                    .padding(Spacing.screenPadding)
                }
            }
            .overlay(alignment: .top) {
                SyncToast(
                    isShowing: $isUndoShowing,
                    message: "Journal day deleted",
                    autoDismissAfter: AppAnimation.logSuccessAutoCloseDelay,
                    action: .init(label: "Undo", perform: undoDelete),
                    presentationID: undoToastID
                )
                .padding(.top, Spacing.sm)
            }
            .navigationTitle("Journal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func journalRow(_ entry: HealthJournalEntry) -> some View {
        HStack(alignment: .top, spacing: Spacing.md) {
            Image(systemName: entry.mood.icon)
                .font(AppFont.scaled(16, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(entry.mood.tint)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(entry.day.formatted(.dateTime.weekday(.abbreviated).day().month()))
                    .font(AppFont.scaled(16, weight: .semibold))
                    .foregroundStyle(AppColor.textPrimary)
                Text(entry.mood.label)
                    .font(AppFont.scaled(13))
                    .foregroundStyle(AppColor.textSecondary)
                if !entry.note.isEmpty {
                    Text(entry.note)
                        .font(AppFont.scaled(16))
                        .foregroundStyle(AppColor.textPrimary)
                }
            }
        }
        .padding(.vertical, Spacing.xxs)
        .accessibilityElement(children: .combine)
        .editorListRow()
    }

    /// A swipe is easy to make by accident, and a journal day is the
    /// user's own words, so it comes back with one tap.
    private func delete(_ ids: [UUID]) {
        let removed = ids.compactMap { store.delete(id: $0) }
        guard !removed.isEmpty else { return }
        // A second swipe while the toast is up keeps the first day undoable.
        deleted = isUndoShowing ? deleted + removed : removed
        undoToastID += 1
        isUndoShowing = true
    }

    private func undoDelete() {
        deleted.forEach(store.reinsert)
        deleted = []
    }
}

extension HealthJournalCard {
    /// The screenshot simulator has no Watch moods. These fall on days
    /// the demo's fortnight of check-ins doesn't reach, so the journal
    /// shows them as filled from Health.
    static var demoHealthMoods: [HealthMood] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        func at(_ dayOffset: Int, hour: Int) -> Date {
            calendar.date(byAdding: DateComponents(day: dayOffset, hour: hour), to: today) ?? today
        }
        return [
            HealthMood(date: at(-18, hour: 21), kind: .daily, valence: 0.7,
                       labels: [String(localized: "Grateful"), String(localized: "Happy")]),
            HealthMood(date: at(-17, hour: 12), kind: .momentary, valence: -0.35, labels: [String(localized: "Stressed")]),
            HealthMood(date: at(-17, hour: 18), kind: .momentary, valence: -0.15, labels: [String(localized: "Drained")]),
            HealthMood(date: at(-15, hour: 21), kind: .daily, valence: 0.45,
                       labels: [String(localized: "Calm"), String(localized: "Content")]),
        ]
    }
}
