import SwiftUI

/// The minimum day: this week's count, the running total, and the small
/// things that count. Opened from the Minimum day tile on Today.
struct MinimumDaySheet: View {
    /// Today's steps; nil without Health, which leaves the walk unmeasured.
    let todaySteps: Double?

    @Environment(DataStore.self) private var dataStore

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
                    }
                    .padding(.horizontal, Spacing.cardPadding)
                    .glassSurface(cornerRadius: Spacing.cardCornerRadius)
                    if !countsAnything(input) {
                        Text("Pick at least one part that Atlas can check, or no day counts.")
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
                    Text("\(summary.shownThisWeek) of \(MinimumDay.weeklyGoal) days this week")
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
