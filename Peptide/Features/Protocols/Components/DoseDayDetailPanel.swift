import SwiftUI

/// Per-day dose detail panel surfaced under the calendar grid. Shows
/// every logged or scheduled mark for the currently-selected day.
///
/// Logged marks are interactive: a tap opens the dose-edit sheet for
/// that entry and a long-press surfaces an Edit / Delete context menu.
/// A pending dose on today or an earlier day opens the same sheet to
/// log it, including one on a day the app wasn't opened, which has no
/// entry yet. Future marks are static.
///
/// The panel itself is purely a view; the caller (`TrackCalendarSection`)
/// owns the `editingEntry` state and the DataStore handles persistence,
/// keeping this file dependency-free.
struct DoseDayDetailPanel: View {
    let day: Date
    let marks: [CalendarDoseMark]
    /// Fires when the user taps a mark to log or edit it (or picks it
    /// from the context menu). The caller resolves the mark to its entry,
    /// creating one for a synthetic mark. `nil` renders every card
    /// non-interactively.
    var onOpenMark: ((CalendarDoseMark) -> Void)? = nil
    /// Fires when the user picks "Delete" from a logged mark's context
    /// menu. Caller is expected to call `DataStore.unlogDose(entryId:)`
    /// so the actual* capture fields are cleared rather than just
    /// flipping `completed`.
    var onDeleteEntry: ((UUID) -> Void)? = nil

    @State private var pendingDeletion: PendingDeletion?

    private struct PendingDeletion: Identifiable {
        let entryID: UUID
        let peptideName: String
        var id: UUID { entryID }
    }

    private var sortedMarks: [CalendarDoseMark] {
        // Logged first, then not logged, then scheduled — within each
        // group, alphabetical by peptide so the order is stable across
        // re-renders.
        marks.sorted { lhs, rhs in
            if lhs.kind != rhs.kind {
                return Self.sortRank(lhs.kind) < Self.sortRank(rhs.kind)
            }
            return lhs.peptideName < rhs.peptideName
        }
    }

    private static func sortRank(_ kind: CalendarDoseMark.Kind) -> Int {
        switch kind {
        case .logged: 0
        case .missed: 1
        case .scheduled: 2
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            header

            // Keyed on the day so a new selection cross-fades in rather
            // than swapping rows in place; the caller animates the change.
            Group {
                if marks.isEmpty {
                    emptyState
                } else {
                    VStack(spacing: Spacing.sm) {
                        ForEach(sortedMarks) { mark in
                            doseCard(for: mark)
                        }
                    }
                }
            }
            .id(day)
            .transition(.opacity.combined(with: .offset(y: 6)))
        }
        .confirmationDialog(
            confirmationTitle,
            isPresented: confirmationBinding,
            presenting: pendingDeletion
        ) { item in
            Button("Remove log", role: .destructive) {
                onDeleteEntry?(item.entryID)
                pendingDeletion = nil
            }
            Button("Cancel", role: .cancel) {
                pendingDeletion = nil
            }
        } message: { _ in
            Text("The dose returns to its scheduled state. You can re-log it later.")
        }
    }

    private var confirmationTitle: String {
        guard let pending = pendingDeletion else { return String(localized: "Remove this log?") }
        return String(localized: "Remove the \(pending.peptideName) log?")
    }

    private var confirmationBinding: Binding<Bool> {
        Binding(
            get: { pendingDeletion != nil },
            set: { newValue in
                if !newValue { pendingDeletion = nil }
            }
        )
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: Spacing.xs) {
            Text(day.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                .font(AppFont.headline)
                .foregroundStyle(AppColor.textPrimary)
            Spacer(minLength: 0)
            if !marks.isEmpty {
                Text(summaryCounts)
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textSecondary)
            }
        }
    }

    private var summaryCounts: String {
        let logged = marks.filter { $0.kind == .logged }.count
        let missed = marks.filter { $0.kind == .missed }.count
        let scheduled = marks.filter { $0.kind == .scheduled }.count
        var parts: [String] = []
        if logged > 0 { parts.append(String(localized: "\(logged) logged")) }
        if missed > 0 { parts.append(String(localized: "\(missed) not logged")) }
        if scheduled > 0 { parts.append(String(localized: "\(scheduled) scheduled")) }
        return parts.joined(separator: " · ")
    }

    // MARK: - Empty state

    private var emptyState: some View {
        EmptyStateView(
            icon: "calendar",
            title: "Nothing on this day",
            message: "Doses you log or schedule show up here. Pick another day to see its doses.",
            style: .compact
        )
        .frame(maxWidth: .infinity)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
    }

    // MARK: - Dose card

    @ViewBuilder
    private func doseCard(for mark: CalendarDoseMark) -> some View {
        // Future marks render as a static row. Anything due or logged wraps
        // in a Button that opens the dose sheet; only a logged one offers
        // Remove in its context menu.
        if isActionable(mark) {
            Button {
                onOpenMark?(mark)
            } label: {
                cardContent(for: mark)
            }
            .buttonStyle(ScalePressStyle(pressedScale: 0.98))
            .contextMenu {
                Button {
                    onOpenMark?(mark)
                } label: {
                    if mark.kind == .logged {
                        Label("Edit dose", systemImage: "pencil")
                    } else {
                        Label("Log dose", systemImage: "checkmark.circle")
                    }
                }
                if mark.kind == .logged, let entryID = mark.entryID, onDeleteEntry != nil {
                    Button(role: .destructive) {
                        pendingDeletion = PendingDeletion(
                            entryID: entryID,
                            peptideName: mark.peptideName
                        )
                    } label: {
                        Label("Remove log", systemImage: "trash")
                    }
                }
            }
            .accessibilityHint(mark.kind == .logged ? Text("Edits this dose") : Text("Logs this dose as taken."))
        } else {
            cardContent(for: mark)
                .accessibilityElement(children: .combine)
        }
    }

    /// A logged dose can always be edited. A pending one can be logged
    /// from here once its day has arrived, so a missed or due dose doesn't
    /// need a trip back to Today.
    private func isActionable(_ mark: CalendarDoseMark) -> Bool {
        guard onOpenMark != nil, mark.canOpen else { return false }
        return mark.kind == .logged || mark.day <= Calendar.current.startOfDay(for: Date())
    }

    private func cardContent(for mark: CalendarDoseMark) -> some View {
        HStack(alignment: .top, spacing: Spacing.md) {
            // Logged marks render the vial at the level it sat at when the
            // dose was pulled (.kind == .logged drops slightly below full
            // so the meniscus is visible); scheduled marks render full so
            // the user reads "this is what's queued, not what was taken".
            CompoundVial(
                compoundName: mark.peptideName,
                category: mark.peptideCategory,
                liquidLevel: mark.kind == .logged ? 0.65 : 1.0,
                labelText: nil,
                size: .sm
            )

            VStack(alignment: .leading, spacing: Spacing.xxs) {
                HStack(spacing: Spacing.xs) {
                    Text(mark.peptideName)
                        .font(AppFont.headline)
                        .foregroundStyle(AppColor.textPrimary)
                    if mark.kind == .scheduled {
                        scheduledBadge
                    } else if mark.kind == .missed {
                        Badge("Not logged", tint: AppColor.textSecondary)
                    } else if mark.protocolStatus != .active {
                        // Historical dose from a paused / completed
                        // protocol — surface the status so the user
                        // can distinguish at-a-glance from active log.
                        statusBadge(for: mark.protocolStatus)
                    }
                }

                Text(mark.dose)
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textSecondary)

                HStack(spacing: Spacing.sm) {
                    if let time = mark.time {
                        // Scheduled marks carry the raw "h:mm a" storage
                        // key; render it in the user's clock format.
                        Label(ProtocolSchedule.displayTime(time), systemImage: "clock")
                            .labelStyle(.titleAndIcon)
                            .font(AppFont.caption2)
                            .foregroundStyle(AppColor.textTertiary)
                    }
                    if let site = mark.injectionSite {
                        // Stored as the site's raw value; show its name.
                        Label(
                            InjectionSite(rawValue: site).map { String(localized: $0.displayName) } ?? site,
                            systemImage: "mappin"
                        )
                            .labelStyle(.titleAndIcon)
                            .font(AppFont.caption2)
                            .foregroundStyle(AppColor.textTertiary)
                    }
                }
            }

            Spacer(minLength: 0)

            if isActionable(mark) {
                Image(systemName: "chevron.right")
                    .font(AppFont.scaled(11, weight: .bold))
                    .foregroundStyle(AppColor.textTertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(Spacing.md)
        .contentShape(Rectangle())
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
    }

    private var scheduledBadge: some View {
        Badge("Scheduled")
    }

    /// Badge for logged marks whose owning protocol is no longer
    /// active. Neutral tint, distinct from the accent "Scheduled" badge,
    /// so the user reads "this dose was real, but the protocol it
    /// belongs to is paused / done."
    @ViewBuilder
    private func statusBadge(for status: ProtocolStatus) -> some View {
        switch status {
        case .paused:    Badge("Paused", tint: AppColor.textSecondary)
        case .completed: Badge("Completed", tint: AppColor.textSecondary)
        case .active:    EmptyView()
        }
    }
}
