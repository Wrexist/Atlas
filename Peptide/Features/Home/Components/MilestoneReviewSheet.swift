import SwiftUI

/// The training period's milestone look-back, opened from the Now card's
/// "Day 28: see how it went": the four weeks in a few numbers, one honest
/// line, then two short questions saved with the field notes. Done marks
/// it so it never comes back; Not now hides it for today.
struct MilestoneReviewSheet: View {
    /// The program day reviewed. Identifiable so Today can present it
    /// with `.sheet(item:)`.
    struct Prompt: Identifiable {
        let day: Int
        var id: Int { day }
    }

    let day: Int
    let onDone: () -> Void

    @Environment(DataStore.self) private var dataStore
    @State private var library = ExerciseLibrary.shared
    @State private var summary: MilestoneReviewEngine.Summary?
    @State private var keep = ""
    @State private var chafing = ""
    @State private var noteCount = FieldNoteStore.shared.notes.count
    @State private var exportFiles: [URL] = []

    private var unit: MeasurementUnit { dataStore.profile.bodyMetrics.unit }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    if let summary {
                        numbers(summary)
                        Text(summary.verdict.line)
                            .font(AppFont.body)
                            .foregroundStyle(AppColor.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    questions
                    if noteCount > 0 {
                        shakeNotes
                    }
                }
                .padding(.horizontal, Spacing.screenPadding)
                .padding(.vertical, Spacing.lg)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(AppColor.background.ignoresSafeArea())
            .navigationTitle(String(localized: "\(day / 7) weeks", comment: "Milestone review sheet title, e.g. 4 weeks"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Not now", action: notNow)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: finish)
                }
            }
            .task { await load() }
            // A swipe must not throw away a half-written answer.
            .interactiveDismissDisabled(!keep.isEmpty || !chafing.isEmpty)
        }
    }

    private func numbers(_ summary: MilestoneReviewEngine.Summary) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            statRow("Minimum days", value: summary.pausedDays > 0
                ? String(localized: "\(summary.minimumDaysMet) of \(summary.day - summary.pausedDays) days, \(summary.pausedDays) paused")
                : String(localized: "\(summary.minimumDaysMet) of \(summary.day) days"))
            statRow("Workouts", value: "\(summary.workouts)")
            if let change = summary.weightChangeKg {
                statRow("Weight since day 1", value: signed(change))
            }
            if let protein = summary.proteinDaysOnTarget {
                statRow("Protein on target", value: String(localized: "\(protein) of \(summary.day) days"))
            }
            if !summary.lifts.isEmpty {
                Text("Lifts since day 1")
                    .font(AppFont.headline)
                    .foregroundStyle(AppColor.textPrimary)
                    .padding(.top, Spacing.sm)
                    .accessibilityAddTraits(.isHeader)
                ForEach(summary.lifts, id: \.exerciseID) { lift in
                    liftRow(lift)
                }
            }
        }
        .padding(Spacing.cardPadding)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
    }

    private func statRow(_ title: LocalizedStringKey, value: String) -> some View {
        HStack(spacing: Spacing.md) {
            Text(title)
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textSecondary)
            Spacer(minLength: Spacing.sm)
            Text(verbatim: value)
                .font(AppFont.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(AppColor.textPrimary)
        }
        .accessibilityElement(children: .combine)
    }

    private func liftRow(_ lift: MilestoneReviewEngine.Lift) -> some View {
        HStack(spacing: Spacing.md) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(verbatim: library.lookup(id: lift.exerciseID)?.displayName ?? lift.exerciseID)
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textPrimary)
                Text("\(unit.weightLabel(lift.latestKg)) e1RM")
                    .font(AppFont.footnote)
                    .foregroundStyle(AppColor.textSecondary)
            }
            Spacer(minLength: Spacing.sm)
            Text(verbatim: signed(lift.changeKg))
                .font(AppFont.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(AppColor.textPrimary)
        }
        .accessibilityElement(children: .combine)
    }

    private var questions: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            answerField("What do you want to keep?", text: $keep)
            answerField("What's chafing?", text: $chafing)
            Text("Saved with your notes on this phone.")
                .font(AppFont.footnote)
                .foregroundStyle(AppColor.textSecondary)
        }
    }

    private func answerField(_ prompt: LocalizedStringKey, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(prompt)
                .font(AppFont.headline)
                .foregroundStyle(AppColor.textPrimary)
            // The question above is the label; no placeholder repeats it.
            TextField(text: text, prompt: Text(verbatim: ""), axis: .vertical) { Text(prompt) }
                .lineLimit(2...5)
                .font(AppFont.body)
                .padding(Spacing.md)
                .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        }
    }

    private var shakeNotes: some View {
        HStack(spacing: Spacing.md) {
            Text("Saved notes: \(noteCount)")
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textSecondary)
            Spacer(minLength: Spacing.sm)
            ShareLink(items: exportFiles) {
                Label("Share all", systemImage: "square.and.arrow.up")
            }
            .font(AppFont.subheadline.weight(.semibold))
        }
        .frame(minHeight: Spacing.minimumHitTarget)
    }

    /// "+6.0 kg", "−1.2 kg", or "±0.0 kg" when it rounds away.
    private func signed(_ kilograms: Double) -> String {
        let amount = unit.weightLabel(abs(kilograms), fractionDigits: 1)
        let sign = amount == unit.weightLabel(0, fractionDigits: 1) ? "±" : (kilograms < 0 ? "−" : "+")
        return sign + amount
    }

    private func load() async {
        let calendar = Calendar.current
        let profile = dataStore.profile
        exportFiles = FieldNoteStore.shared.exportFiles()
        if let plan = profile.program {
            summary = MilestoneReviewEngine.summary(
                day: day,
                plan: plan,
                now: Date(),
                metDayKeys: dataStore.minimumDay.metDayKeys,
                pausedDayKeys: profile.routinePause?.dayKeys ?? [],
                sessions: dataStore.finishedWorkoutHistory(),
                weights: profile.weightHistory,
                proteinTargetG: profile.nutritionTargets?.proteinG,
                proteinG: { dataStore.consumption(for: $0).proteinG },
                calendar: calendar
            )
        }
        await library.load()
    }

    private func notNow() {
        MilestoneReviewRecord.snooze(on: Date())
        onDone()
    }

    private func finish() {
        saveAnswers()
        if let plan = dataStore.profile.program {
            MilestoneReviewRecord.markDone(MilestoneReviewEngine.key(plan, day: day))
        }
        Haptics.notify(.success)
        onDone()
    }

    /// One note holding both answers, so it reads as one review when shared.
    private func saveAnswers() {
        let answers: [(question: String, answer: String)] = [
            (String(localized: "What do you want to keep?"), keep),
            (String(localized: "What's chafing?"), chafing),
        ]
        let parts: [String] = answers.compactMap { item -> String? in
            let answer = item.answer.trimmingCharacters(in: .whitespacesAndNewlines)
            return answer.isEmpty ? nil : item.question + "\n" + answer
        }
        guard !parts.isEmpty else { return }
        FieldNoteStore.shared.add(
            text: parts.joined(separator: "\n\n"),
            screen: String(localized: "Day \(day) review", comment: "Screen name on a saved milestone review note. The value is the program day."),
            screenshot: nil
        )
    }
}

extension MilestoneReviewEngine.Verdict {
    var line: String {
        switch self {
        case .steady:
            String(localized: "Most days held. Keep the same pace.", comment: "Milestone review — most days met the minimum")
        case .partly:
            String(localized: "About half the days held. That's enough to build on.", comment: "Milestone review — around half the days met the minimum")
        case .thin:
            String(localized: "Fewer days than planned. Restart from the minimum, not from zero.", comment: "Milestone review — few days met the minimum")
        }
    }
}
