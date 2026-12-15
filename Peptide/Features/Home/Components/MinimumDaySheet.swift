import SwiftUI

/// The minimum day: this week's count, the running total, and the small
/// things that count. Opened from the Minimum day tile on Today.
struct MinimumDaySheet: View {
    /// Today's steps; nil without Health, which leaves the walk unmeasured.
    let todaySteps: Double?

    @Environment(DataStore.self) private var dataStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let summary = dataStore.minimumDaySummary(todaySteps: todaySteps)
        let input = dataStore.minimumDayInput(for: Date(), steps: todaySteps)
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                header
                weekCard(summary)
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    Text("What counts")
                        .font(AppFont.headline)
                        .foregroundStyle(AppColor.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    VStack(spacing: 0) {
                        ForEach(MinimumDay.Part.allCases, id: \.self) { part in
                            partRow(part, state: MinimumDayEngine.state(of: part, in: input))
                        }
                        if hasOwnPartChoices {
                            ownPartRow(state: MinimumDayEngine.ownPartState(in: input))
                        }
                    }
                    .padding(.horizontal, Spacing.cardPadding)
                    .glassSurface(cornerRadius: Spacing.cardCornerRadius)
                    if !countsAnything(input) {
                        Text("Pick at least one part that Winday can check, or no day counts.")
                            .font(AppFont.footnote)
                            .foregroundStyle(AppColor.warning)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Text("Your minimum-day count never goes down. Once a month, a missed day is covered for your streaks by itself.")
                    .font(AppFont.footnote)
                    .foregroundStyle(AppColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, Spacing.screenPadding)
            .padding(.top, Spacing.xxl)
            .padding(.bottom, Spacing.lg)
        }
        .liquidGlassPresentation(detents: [.medium, .large])
    }

    /// False when every chosen part is unmeasured (or none is chosen), so
    /// no day can ever be met.
    private func countsAnything(_ input: MinimumDayEngine.DayInput) -> Bool {
        dataStore.minimumDay.parts.contains { MinimumDayEngine.state(of: $0, in: input) != .unmeasured }
            || MinimumDayEngine.ownPartState(in: input) != .unmeasured
    }

    /// The medicine is offered while a protocol runs, a habit while any is kept.
    private var hasOwnPartChoices: Bool {
        !dataStore.activeProtocols.isEmpty || !dataStore.activeHabits.isEmpty
    }

    /// The pick as the menu shows it: a habit since removed reads as off.
    private var ownChoice: MinimumDayEngine.OwnChoice {
        let choice = MinimumDayEngine.choice(of: dataStore.minimumDay.ownPart)
        switch choice {
        case .habit(let id) where !dataStore.activeHabits.contains(where: { $0.id == id }): return .off
        case .doses where dataStore.activeProtocols.isEmpty: return .off
        default: return choice
        }
    }

    /// The medicine or one habit, as one more part beside the parts
    /// above. It counts from the day it's picked. The picker goes under
    /// the text at accessibility sizes, where beside it would wrap both
    /// one letter a line.
    private func ownPartRow(state: MinimumDayEngine.PartState) -> some View {
        let choice = ownChoice
        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    ownPartLabel(choice: choice, state: state)
                    ownPartPicker(choice: choice)
                }
            } else {
                HStack(spacing: Spacing.md) {
                    ownPartLabel(choice: choice, state: state)
                    Spacer(minLength: Spacing.sm)
                    ownPartPicker(choice: choice)
                }
            }
        }
        .frame(minHeight: Spacing.minimumHitTarget)
        .padding(.vertical, Spacing.sm)
        .accessibilityIdentifier("minimum-day-own-part")
    }

    private func ownPartLabel(choice: MinimumDayEngine.OwnChoice, state: MinimumDayEngine.PartState) -> some View {
        HStack(spacing: Spacing.md) {
            IconTile(Self.icon(for: choice), size: Spacing.minimumHitTarget)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text("Your own part")
                    .font(AppFont.body)
                    .foregroundStyle(AppColor.textPrimary)
                Text(ownPartDetail(for: choice, state: state))
                    .font(AppFont.footnote)
                    .foregroundStyle(state == .done && choice != .off ? AppColor.success : AppColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func ownPartPicker(choice: MinimumDayEngine.OwnChoice) -> some View {
        Picker("Your own part", selection: Binding(
            get: { choice },
            set: { picked in
                Haptics.selection()
                dataStore.setMinimumDayOwnPart(picked)
            }
        )) {
            Text("None").tag(MinimumDayEngine.OwnChoice.off)
            if !dataStore.activeProtocols.isEmpty {
                medicineOption.tag(MinimumDayEngine.OwnChoice.doses)
            }
            ForEach(dataStore.activeHabits) { habit in
                Text(verbatim: habit.name).tag(MinimumDayEngine.OwnChoice.habit(habit.id))
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .tint(AppColor.accentPrimary)
    }

    /// The one running protocol by its name; with several, the doses of
    /// any of them count, so the option stays generic.
    private var medicineOption: Text {
        let running = dataStore.activeProtocols
        if running.count == 1, let only = running.first {
            return Text(verbatim: only.name)
        }
        return Text("Medicine")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("Minimum day")
                .font(AppFont.title3)
                .foregroundStyle(AppColor.textPrimary)
            Text("The small floor for a bad day. A day at the minimum is a whole day, and five a week keeps the week.")
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func weekCard(_ summary: MinimumDayEngine.Summary) -> some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Group {
                if summary.metThisWeek > 0 {
                    Text("\(summary.shownThisWeek) of \(summary.weeklyGoal) days this week")
                } else {
                    Text(Self.emptyWeekHeadline(summary.status))
                }
            }
            .font(AppFont.headline)
            .foregroundStyle(AppColor.textPrimary)
            GlassProgressBar(progress: summary.weekProgress)
                .accessibilityHidden(true)
            totalLine(summary)
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textSecondary)
        }
        .padding(Spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        .accessibilityElement(children: .combine)
    }

    /// Anchored to the program's day 1 when there is one. Hidden while
    /// the count is zero.
    @ViewBuilder
    private func totalLine(_ summary: MinimumDayEngine.Summary) -> some View {
        if let since = summary.sinceStart {
            if since.count > 0 {
                Text("^[\(since.count) day](inflect: true) at the minimum since \(since.start, format: .dateTime.day().month(.wide))")
            }
        } else if summary.total > 0 {
            Text("^[\(summary.total) day](inflect: true) at the minimum in total")
        }
    }

    private func partRow(_ part: MinimumDay.Part, state: MinimumDayEngine.PartState) -> some View {
        Toggle(isOn: Binding(
            get: { dataStore.minimumDay.parts.contains(part) },
            set: { isOn in
                var parts = dataStore.minimumDay.parts
                if isOn { parts.insert(part) } else { parts.remove(part) }
                Haptics.selection()
                dataStore.setMinimumDayParts(parts)
            }
        )) {
            HStack(spacing: Spacing.md) {
                IconTile(Self.icon(for: part), size: Spacing.minimumHitTarget)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(Self.title(for: part))
                        .font(AppFont.body)
                        .foregroundStyle(AppColor.textPrimary)
                    Text(Self.detail(for: part, state: state))
                        .font(AppFont.footnote)
                        .foregroundStyle(state == .done ? AppColor.success : AppColor.textSecondary)
                }
            }
        }
        .tint(AppColor.accentPrimary)
        .frame(minHeight: Spacing.minimumHitTarget)
        .padding(.vertical, Spacing.sm)
    }

    /// The headline while the week has no met day yet, matching the Today
    /// tile's footnote for the same status. Monday after a met Sunday is
    /// still on track but starts a new week.
    private static func emptyWeekHeadline(_ status: MinimumDayEngine.Status) -> LocalizedStringKey {
        switch status {
        case .start: "Do the minimum to count today"
        case .newDay: "New day. Do the minimum"
        case .doneToday: "Done today"
        case .newWeek, .keepGoing: "New week. Start with the minimum"
        }
    }

    private static func icon(for part: MinimumDay.Part) -> String {
        switch part {
        case .logFood: "fork.knife"
        case .protein: "fish.fill"
        case .walk: "figure.walk"
        case .checkIn: "checkmark.circle"
        }
    }

    private static func icon(for choice: MinimumDayEngine.OwnChoice) -> String {
        switch choice {
        case .off: "plus.circle"
        case .doses: "pills.fill"
        case .habit: "checkmark.seal"
        }
    }

    private func ownPartDetail(for choice: MinimumDayEngine.OwnChoice, state: MinimumDayEngine.PartState) -> LocalizedStringKey {
        switch (choice, state) {
        case (.off, _): offeredOwnParts
        case (_, .done): "Done today"
        case (_, .notYet): "Not yet today"
        case (.doses, .unmeasured): "No dose planned today, skipped"
        case (_, .unmeasured): "Not due today, skipped"
        }
    }

    /// Names only what the menu offers: the medicine while a protocol
    /// runs, a habit while any is kept.
    private var offeredOwnParts: LocalizedStringKey {
        switch (dataStore.activeProtocols.isEmpty, dataStore.activeHabits.isEmpty) {
        case (false, false): "Adds your medicine or a habit as one more part of your minimum day. Switch off a part above to swap it."
        case (false, true): "Adds your medicine as one more part of your minimum day. Switch off a part above to swap it."
        case (true, _): "Adds a habit as one more part of your minimum day. Switch off a part above to swap it."
        }
    }

    private static func title(for part: MinimumDay.Part) -> LocalizedStringKey {
        switch part {
        case .logFood: "Log something you ate"
        case .protein: "Reach your protein target"
        case .walk: "Walk 10 minutes"
        case .checkIn: "Do the daily check-in"
        }
    }

    private static func detail(for part: MinimumDay.Part, state: MinimumDayEngine.PartState) -> LocalizedStringKey {
        switch state {
        case .done: "Done today"
        case .notYet: "Not yet today"
        case .unmeasured: part == .walk ? "Needs Apple Health, skipped until then" : "Needs a protein target, skipped until then"
        }
    }
}
