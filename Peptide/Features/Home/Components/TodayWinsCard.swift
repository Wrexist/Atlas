import SwiftUI

/// Today's wins: what the user did today, in a short list, with one tap
/// to add a win of their own and, in the evening, to close the day. The
/// count joins the header from three wins; an empty day names one small
/// next step instead of a zero. A week with a plan from the check-in adds
/// a quiet line counting it, and its if-then from the end of the workday.
/// In the evening, a day one action short of a strong day names that
/// action in one quiet line.
struct TodayWinsCard: View {
    let context: WinsEngine.Context
    let weekPlan: WeeklyIntentionEngine.Progress?
    let showsIfThen: Bool
    /// True from 19:00, when "Close the day" joins the card.
    let offersClose: Bool
    /// "+8 to 70: a protein shake" (see `DayScoreEngine.nudge`).
    var nudge: DayScoreEngine.Nudge?
    let onCloseDay: () -> Void

    @State private var store = WinsJournalStore.shared
    @State private var isAdding = false
    @State private var addLabelHeight: CGFloat = 0
    /// Matches `WinsList`'s icon column.
    @ScaledMetric(relativeTo: .subheadline) private var iconWidth: CGFloat = 22

    private var wins: [WinsEngine.Win] {
        WinsEngine.wins(context, added: store.day(on: Date())?.added ?? [])
    }

    var body: some View {
        let wins = self.wins
        return VStack(spacing: Spacing.sm) {
            HomeSectionHeader(title: "Today's wins", marked: true) {
                if WinsEngine.showsCount(wins) {
                    Text("\(wins.count) wins", comment: "Today's wins header count, shown from 3 wins")
                        .font(AppFont.subheadline)
                        .foregroundStyle(AppColor.textSecondary)
                        .rollingNumber(wins.count)
                }
            }
            VStack(alignment: .leading, spacing: Spacing.md) {
                if wins.isEmpty {
                    Text(WinsEngine.suggestion(context).line)
                        .font(AppFont.subheadline)
                        .foregroundStyle(AppColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("wins-empty")
                } else {
                    WinsList(wins: wins, onRemove: remove)
                }
                if let weekPlan {
                    WeekPlanLine(progress: weekPlan, showsIfThen: showsIfThen)
                }
                if let nudge {
                    DayNudgeLine(nudge: nudge)
                }
                if isAdding {
                    AddWinField { text in add(text) }
                        .transition(.contentAppear)
                } else {
                    addButton
                }
                if offersClose {
                    closeButton
                }
            }
            .padding(Spacing.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassSurface(cornerRadius: Spacing.cardCornerRadius)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("wins-card")
        }
        .appAnimation(AppAnimation.settle, value: isAdding)
        .appAnimation(AppAnimation.springSnappy, value: wins.count)
    }

    private var addButton: some View {
        Button {
            Haptics.impact(.light)
            isAdding = true
        } label: {
            Label {
                Text("Add a win")
            } icon: {
                // Same icon column as the win rows, so every label shares
                // one left edge.
                Image(systemName: "plus")
                    .frame(width: iconWidth)
            }
                .font(AppFont.subheadline.weight(.semibold))
                .foregroundStyle(AppColor.accentPrimary)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { addLabelHeight = $0 }
                .minimumHitArea()
                // The 44pt target overhangs the text instead of adding to
                // the layout, so the list, this link and Close the day sit
                // the card's one gap apart.
                .padding(.vertical, -max(0, Spacing.minimumHitTarget - addLabelHeight) / 2)
        }
        .buttonStyle(.scalePress)
        .accessibilityIdentifier("wins-add")
    }

    private var closeButton: some View {
        Button {
            Haptics.impact(.light)
            onCloseDay()
        } label: {
            Label("Close the day", systemImage: "moon.stars")
                .font(AppFont.subheadline.weight(.semibold))
                .foregroundStyle(AppColor.textPrimary)
                .frame(maxWidth: .infinity, minHeight: Spacing.minimumHitTarget)
                .glassControl(.capsule)
        }
        .buttonStyle(.scalePress)
        .accessibilityIdentifier("wins-close-day")
    }

    private func add(_ text: String) {
        Haptics.success()
        store.addWin(text)
        isAdding = false
    }

    private func remove(_ win: WinsEngine.Win) {
        guard case .added(let id) = win.kind else { return }
        store.removeWin(id: id)
    }
}

/// The week's plan, counted up: "2 of 4 sessions", then the if-then.
private struct WeekPlanLine: View {
    let progress: WeeklyIntentionEngine.Progress
    let showsIfThen: Bool

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(verbatim: progress.text)
                    .font(AppFont.footnote.weight(.semibold))
                    .foregroundStyle(AppColor.textPrimary)
                if showsIfThen {
                    Text(verbatim: progress.ifThen)
                        .font(AppFont.footnote)
                        .foregroundStyle(AppColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } icon: {
            Image(systemName: progress.isMet ? "flag.checkered" : "flag")
                .font(AppFont.footnote)
                .foregroundStyle(progress.isMet ? AppColor.accentPrimary : AppColor.textSecondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("wins-week-plan")
    }
}

/// The one evening action that lifts the day to a strong day.
private struct DayNudgeLine: View {
    let nudge: DayScoreEngine.Nudge

    var body: some View {
        Label {
            Text(verbatim: nudge.line)
                .font(AppFont.footnote)
                .foregroundStyle(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "arrow.up.right")
                .font(AppFont.footnote)
                .foregroundStyle(AppColor.accentPrimary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("wins-day-nudge")
    }
}

/// Up to five wins, then "and N more". With `onRemove`, a win the user
/// added can be removed from its context menu.
struct WinsList: View {
    let wins: [WinsEngine.Win]
    var onRemove: ((WinsEngine.Win) -> Void)?

    /// One icon column, so every title starts at the same x whatever the
    /// symbol's own width.
    @ScaledMetric(relativeTo: .subheadline) private var iconWidth: CGFloat = 22

    var body: some View {
        let hidden = wins.count - WinsEngine.visibleLimit
        VStack(alignment: .leading, spacing: Spacing.sm) {
            ForEach(wins.prefix(WinsEngine.visibleLimit)) { win in
                row(win)
            }
            if hidden > 0 {
                Text("and \(hidden) more", comment: "Today's wins: wins past the first five")
                    .font(AppFont.footnote)
                    .foregroundStyle(AppColor.textSecondary)
            }
        }
    }

    @ViewBuilder
    private func row(_ win: WinsEngine.Win) -> some View {
        let label = Label {
            Text(verbatim: win.title)
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: win.systemImage)
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.accentPrimary)
                .frame(width: iconWidth)
        }
        .accessibilityElement(children: .combine)
        if let remove = removeAction(for: win) {
            label.contextMenu {
                Button("Remove", systemImage: "trash", role: .destructive, action: remove)
            }
        } else {
            label
        }
    }

    /// Only a win the user added can be taken back.
    private func removeAction(for win: WinsEngine.Win) -> (() -> Void)? {
        guard case .added = win.kind, let onRemove else { return nil }
        return { onRemove(win) }
    }
}

/// A short line or a one-tap suggestion; either adds the win.
private struct AddWinField: View {
    let onAdd: (String) -> Void

    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(spacing: Spacing.sm) {
                GlassTextField(
                    placeholder: "Name a win",
                    text: $text,
                    icon: nil,
                    characterLimit: 60,
                    focus: $isFocused,
                    label: "Add a win"
                )
                .font(AppFont.body)
                .submitLabel(.done)
                .onSubmit { submit() }
                .accessibilityIdentifier("wins-add-field")
                Button("Add") { submit() }
                    .font(AppFont.subheadline.weight(.semibold))
                    .foregroundStyle(AppColor.accentPrimary)
                    .frame(minHeight: Spacing.minimumHitTarget)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("wins-add-save")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Spacing.chipSpacing) {
                    ForEach(WinsEngine.addSuggestions, id: \.self) { suggestion in
                        GlassChip(verbatim: suggestion, isSelected: false) { onAdd(suggestion) }
                    }
                }
            }
            .scrollClipDisabled()
        }
        .onAppear { isFocused = true }
    }

    private func submit() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onAdd(trimmed)
    }
}
