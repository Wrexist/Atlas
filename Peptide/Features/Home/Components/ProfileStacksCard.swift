import SwiftUI

/// Profile-screen card showing the user's protocol "stacks". Each row
/// is tappable and deep-links into the Protocols list (opened as the
/// Library modal) via `AppState.pendingProtocolDeepLink`. The "Manage
/// Stacks" footer button and the empty-state CTA route there too.
///
/// Split out of `ProfileCustomizationSheet` — the stacks rendering,
/// ordering, accessibility-label assembly, and the progress bar are
/// ~210 lines of cohesive code with no shared state with the parent's
/// avatar / identity / goals / preferences sections. Lives on its own
/// so each card is independently auditable.
struct ProfileStacksCard: View {
    @Environment(DataStore.self) private var dataStore
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let stacks = dataStore.protocols.sorted(by: ordering)
        let activeCount = stacks.filter { $0.status == .active }.count

        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.md) {
                HStack(alignment: .firstTextBaseline) {
                    Label("Your protocols", systemImage: "square.stack.3d.up.fill")
                        .font(AppFont.headline)
                        .foregroundStyle(AppColor.textPrimary)
                    Spacer()
                    if !stacks.isEmpty {
                        Text("\(activeCount) active · \(stacks.count) total")
                            .font(AppFont.caption2)
                            .foregroundStyle(AppColor.textTertiary)
                    }
                }

                if stacks.isEmpty {
                    emptyStacksView
                } else {
                    VStack(spacing: Spacing.xs) {
                        ForEach(stacks) { stack in
                            stackRow(stack)
                            if stack.id != stacks.last?.id {
                                Divider().overlay(AppColor.glassBorder)
                            }
                        }
                    }

                    Button {
                        Haptics.impact(.light)
                        dismiss()
                        openLibraryAfterDismiss()
                    } label: {
                        HStack(spacing: Spacing.xs) {
                            Text("Manage protocols")
                            Image(systemName: "arrow.up.right")
                                .font(AppFont.scaled(11, weight: .semibold))
                        }
                        .font(AppFont.subheadline)
                        .fontWeight(.semibold)
                        .foregroundStyle(AppColor.accentPrimary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, Spacing.xs)
                    }
                    .buttonStyle(ScalePressStyle())
                }
            }
        }
    }

    /// Closes the Profile sheet, then opens the demoted Library modal after
    /// the dismiss animation. Presenting a cover while the sheet is still up
    /// gets silently dropped — this mirrors the app's `sheetDismissDelay`
    /// sheet-handoff convention. `appState` is captured into a local now (a
    /// valid view context) rather than read inside the detached Task.
    private func openLibraryAfterDismiss(deepLink: UUID? = nil) {
        let app = appState
        // The editor is presented from the Profile sheet, so close that
        // too or the Library cover has nothing to present over.
        app.showProfile = false
        Task { @MainActor in
            try? await Task.sleep(for: AppAnimation.sheetDismissDelay)
            if let deepLink { app.pendingProtocolDeepLink = deepLink }
            app.pendingProtocolList = true
            app.showLibrary = true
        }
    }

    private var emptyStacksView: some View {
        VStack(spacing: Spacing.md) {
            Image(systemName: "square.stack.3d.up.slash")
                .font(AppFont.scaled(32, relativeTo: .largeTitle))
                .foregroundStyle(AppColor.textTertiary)

            Text("No protocols yet")
                .font(AppFont.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(AppColor.textSecondary)

            Text("Create your first protocol from your Library to start tracking doses, streaks, and adherence.")
                .font(AppFont.caption2)
                .foregroundStyle(AppColor.textTertiary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                dismiss()
                openLibraryAfterDismiss()
            } label: {
                Label("Create protocol", systemImage: "plus")
                    .font(AppFont.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(AppColor.accentInkOnWash)
                    .padding(.horizontal, Spacing.lg)
                    .padding(.vertical, Spacing.sm)
                    .background {
                        Capsule().fill(AppColor.accentPrimary.opacity(0.25))
                    }
            }
            .buttonStyle(ScalePressStyle())
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Spacing.md)
    }

    private func ordering(_ a: PeptideProtocol, _ b: PeptideProtocol) -> Bool {
        if a.status != b.status {
            return statusRank(a.status) < statusRank(b.status)
        }
        return a.startDate > b.startDate
    }

    private func statusRank(_ status: ProtocolStatus) -> Int {
        switch status {
        case .active: 0
        case .paused: 1
        case .completed: 2
        }
    }

    private func stackRow(_ stack: PeptideProtocol) -> some View {
        Button {
            Haptics.impact(.light)
            dismiss()
            openLibraryAfterDismiss(deepLink: stack.id)
        } label: {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                HStack(spacing: Spacing.md) {
                    Image(systemName: stack.status.iconName)
                        .font(AppFont.scaled(13))
                        .foregroundStyle(color(for: stack.status))
                        .frame(width: 22)

                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(stack.name)
                            .font(AppFont.subheadline)
                            .fontWeight(.semibold)
                            .foregroundStyle(AppColor.textPrimary)
                            .lineLimit(2)

                        Text(subtitle(for: stack))
                            .font(AppFont.caption2)
                            .foregroundStyle(AppColor.textTertiary)
                            .lineLimit(2)
                    }

                    Spacer(minLength: Spacing.sm)

                    Text(stack.status.displayName)
                        .font(AppFont.caption2)
                        .fontWeight(.semibold)
                        .foregroundStyle(color(for: stack.status))
                        .fixedSize()
                        .padding(.horizontal, Spacing.sm)
                        .padding(.vertical, Spacing.xs)
                        .background {
                            Capsule().fill(color(for: stack.status).opacity(0.15))
                        }

                    Image(systemName: "chevron.right")
                        .font(AppFont.scaled(11, weight: .semibold))
                        .foregroundStyle(AppColor.textTertiary)
                }

                if stack.status == .active {
                    cycleProgressBar(for: stack)
                        .padding(.leading, Spacing.xxl + Spacing.sm)
                }
            }
            .padding(.vertical, Spacing.xxs)
            .contentShape(Rectangle())
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.98))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel(for: stack))
        .accessibilityHint("Opens this protocol's detail view.")
    }

    private func accessibilityLabel(for stack: PeptideProtocol) -> String {
        var parts: [String] = ["\(stack.name), \(stack.status.displayName)"]
        let abbreviations = stack.peptides.map(\.abbreviation).joined(separator: ", ")
        if !abbreviations.isEmpty {
            parts.append(abbreviations)
        }
        if stack.status == .active {
            if let phase = offCyclePhase(for: stack) {
                parts.append(CyclePhaseEngine.labels(for: phase).title)
                if let detail = offCycleDetail(phase) { parts.append(detail) }
            } else {
                parts.append(String(localized: "Week \(stack.weekNumber) of \(stack.cycleLengthWeeks)"))
                parts.append(String(localized: "\(stack.daysRemaining) days remaining"))
            }
        }
        return parts.joined(separator: ". ")
    }

    /// The phase of an active protocol that is waiting for its start, in
    /// its wash-out, or past its single cycle, where the week and
    /// days-left counters would count the wait or the break as cycle
    /// time. Nil while it's on cycle.
    private func offCyclePhase(for stack: PeptideProtocol) -> CyclePhaseEngine.Status? {
        let status = CyclePhaseEngine.status(for: stack)
        if case .onCycle = status.phase { return nil }
        return status
    }

    /// "Starts in 10 days" or "Day 3 of 28"; a finished cycle has only
    /// its title.
    private func offCycleDetail(_ phase: CyclePhaseEngine.Status) -> String? {
        if case .completed = phase.phase { return nil }
        return CyclePhaseEngine.labels(for: phase).subtitle
    }

    private func cycleProgressBar(for stack: PeptideProtocol) -> some View {
        let offCycle = offCyclePhase(for: stack)
        let progress = offCycle?.phaseProgress ?? stack.cycleProgress
        let tint = offCycle.map { CyclePhaseEngine.tint(for: $0.phase) } ?? color(for: stack.status)
        return VStack(alignment: .leading, spacing: Spacing.xs) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(AppColor.surfaceElevated)
                    Capsule()
                        .fill(tint)
                        .frame(width: max(4, geo.size.width * progress))
                }
            }
            .frame(height: 4)

            HStack {
                if let offCycle {
                    Text(CyclePhaseEngine.labels(for: offCycle).title)
                    Spacer()
                    if let detail = offCycleDetail(offCycle) {
                        Text(detail)
                    }
                } else {
                    Text("Week \(stack.weekNumber) of \(stack.cycleLengthWeeks)")
                    Spacer()
                    Text("^[\(stack.daysRemaining) day](inflect: true) left")
                }
            }
            .font(AppFont.caption2)
            .foregroundStyle(AppColor.textTertiary)
            .monospacedDigit()
        }
    }

    private func subtitle(for stack: PeptideProtocol) -> String {
        let abbreviations = stack.peptides.prefix(3).map(\.abbreviation).joined(separator: " · ")
        let extras = stack.peptides.count > 3 ? " +\(stack.peptides.count - 3)" : ""
        let body = abbreviations.isEmpty ? String(localized: "Empty protocol") : abbreviations + extras
        return "\(body) — \(stack.schedule.summary)"
    }

    private func color(for status: ProtocolStatus) -> Color {
        switch status {
        case .active: AppColor.accentPrimary
        case .paused: AppColor.warning
        case .completed: AppColor.textSecondary
        }
    }
}
