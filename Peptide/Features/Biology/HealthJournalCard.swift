import SwiftUI

/// The journal on the Biology tab: one tap sets today's mood, a note
/// says why, and Ask Atlas can read the last two weeks next to the
/// signals. Once today's check-in exists the mood is its mood, the same
/// one Today asks for, so the question is answered once; before that the
/// pick is kept in the journal. The notes stay on this device.
struct HealthJournalCard: View {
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

    /// Days Ask Atlas can reflect on: noted days and check-in days alike,
    /// since a mood picked here may be stored as the check-in.
    private var reflectableDayCount: Int {
        HealthJournalEntry.withCheckInMoods(
            store.entries,
            outcomes: dataStore.profile.outcomeHistory,
            addingCheckInDays: true
        ).count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack(alignment: .firstTextBaseline) {
                HomeSectionHeader(title: "Journal", subtitle: "Anything worth noting today?")
                if !store.entries.isEmpty {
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
                    moodPicker
                    if let today {
                        noteRow(today)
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
            HealthJournalHistorySheet()
                .environment(dataStore)
                .liquidGlassPresentation()
        }
    }

    private var moodPicker: some View {
        HStack(spacing: Spacing.xs) {
            ForEach(HealthJournalEntry.Mood.allCases, id: \.self) { mood in
                let selected = today?.mood == mood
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
            Form {
                Section {
                    TextField("Sleep, stress, training, how your body feels…", text: $note, axis: .vertical)
                        .lineLimit(4...10)
                        .focused($focused)
                } footer: {
                    Text("Stays on this device. Ask Atlas reads it only when you allow it.")
                }
            }
            .glassFormStyle()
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
                }
            }
            .onAppear { focused = true }
        }
    }
}

/// Every journal day, newest first, with swipe to delete and Undo. Each
/// day's mood is that day's check-in mood.
struct HealthJournalHistorySheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(DataStore.self) private var dataStore
    @State private var store = HealthJournalStore.shared
    @State private var deleted: [HealthJournalEntry] = []
    @State private var isUndoShowing = false
    @State private var undoToastID = 0

    var body: some View {
        let entries = HealthJournalEntry.withCheckInMoods(
            store.entries,
            outcomes: dataStore.profile.outcomeHistory,
            addingCheckInDays: false
        )
        return NavigationStack {
            List {
                ForEach(entries) { entry in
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
                    .accessibilityElement(children: .combine)
                    .listRowBackground(Color.clear)
                }
                .onDelete { offsets in
                    delete(offsets.map { entries[$0].id })
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppColor.background)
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
