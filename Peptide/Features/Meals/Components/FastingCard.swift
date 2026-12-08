import SwiftUI

/// Quiet one-row fasting tracker on the Meals tab: a small progress
/// ring, the current stage or "Intermittent fasting", its status, and a
/// one-tap Start / End. It sits under Log food without competing with
/// it. Tapping the row opens `FastingSheet` for presets, history and the
/// stage guide.
struct FastingCard: View {
    @State private var store = FastingStore.shared
    @State private var showSheet = false
    @State private var confirmsEarlyEnd = false
    /// The last one-tap Start or End, so a mistaken tap can be taken back.
    @State private var lastAction: QuickAction?
    @State private var showUndo = false
    @State private var undoID = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(DataStore.self) private var dataStore

    private enum QuickAction {
        /// The fast as Start opened it, so an edit in the sheet since
        /// keeps it out of Undo's reach.
        case started(FastSession)
        case ended(UUID)
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            content(now: context.date)
        }
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, Spacing.sm)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        .task { store.load() }
        .sheet(isPresented: $showSheet) {
            FastingSheet()
                .liquidGlassPresentation()
        }
        .closesSheetForRouting($showSheet)
        .endFastEarlyConfirmation(isPresented: $confirmsEarlyEnd) { endFast() }
        // Over the row itself: the card is one line tall, so a toast at its
        // top edge would cover whatever sits above it.
        .overlay {
            SyncToast(
                isShowing: $showUndo,
                message: undoMessage,
                autoDismissAfter: AppAnimation.logSuccessAutoCloseDelay,
                action: .init(label: "Undo", perform: undo),
                presentationID: undoID
            )
        }
    }

    private var undoMessage: LocalizedStringResource {
        switch lastAction {
        case .started: "Fast started"
        case .ended: "Fast ended"
        case nil: ""
        }
    }

    private func offerUndo(_ action: QuickAction) {
        lastAction = action
        undoID += 1
        showUndo = true
    }

    private func undo() {
        let undone: Bool
        switch lastAction {
        case .started(let started):
            // Only the fast Start opened, still running and untouched: one
            // ended or edited in the sheet since is the user's, not a stray tap.
            undone = store.active == started
            if undone { store.delete(id: started.id) }
        case .ended(let id):
            undone = store.resume(id: id)
        case nil:
            undone = false
        }
        if undone { Haptics.impact(.light) }
    }

    /// At accessibility sizes Start / End moves under the summary, so the
    /// stage name keeps the row's width instead of breaking mid-word.
    private func content(now: Date) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.sm))
            : AnyLayout(HStackLayout(spacing: Spacing.md))
        return layout {
            Button {
                showSheet = true
            } label: {
                HStack(spacing: Spacing.md) {
                    ring(now: now)
                    summary(now: now)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(ScalePressStyle(pressedScale: 0.98))
            .accessibilityElement(children: .combine)
            .accessibilityHint("Opens fasting presets, stages and history.")

            quickAction
        }
    }

    /// Progress alone: the time left reads in the status line, so the
    /// ring stays a glyph-sized mark instead of a second clock.
    private func ring(now: Date) -> some View {
        let progress = store.active.map { FastingEngine.progress($0, at: now) } ?? 0
        return MetricRing(
            progress: progress,
            diameter: 36,
            strokeWidth: 4,
            gradient: [AppColor.accentDark, AppColor.accentPrimary, AppColor.accentLight],
            celebrateAtCompletion: true
        ) {
            Image(systemName: "moon.zzz.fill")
                .font(AppFont.scaled(13, weight: .semibold))
                .foregroundStyle(AppColor.accentPrimary)
                .accessibilityHidden(true)
        }
    }

    private func summary(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let active = store.active {
                Text(FastingEngine.stage(of: active, at: now).title)
                    .font(AppFont.subheadline.weight(.semibold))
                    .foregroundStyle(AppColor.textPrimary)
                Text(activeSubtitle(active, now: now))
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textSecondary)
                    .accessibilityLabel(activeSubtitle(active, now: now, duration: FastingIntentEngine.spokenDuration))
            } else {
                Text("Intermittent fasting")
                    .font(AppFont.subheadline.weight(.semibold))
                    .foregroundStyle(AppColor.textPrimary)
                Text(idleSubtitle(now: now))
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textSecondary)
                    .accessibilityLabel(idleSubtitle(now: now, duration: FastingIntentEngine.spokenDuration))
            }
        }
        .multilineTextAlignment(.leading)
    }

    /// A small accent pill rather than a full button: Log food stays the
    /// one primary action on the tab.
    private var quickAction: some View {
        Button {
            if store.active == nil {
                let last = store.lastPlan
                let started = store.start(
                    plan: last.plan,
                    targetHours: last.hours,
                    remindsAtEnd: store.sessions.first?.remindsAtEnd ?? false
                )
                Haptics.impact(.medium)
                // As the store reads it back, so Undo's equality check
                // compares like with like.
                offerUndo(.started(store.active ?? started))
            } else if let active = store.active, FastingEngine.remaining(active, at: Date()) > 0 {
                confirmsEarlyEnd = true
            } else {
                endFast()
            }
        } label: {
            quickActionLabel
                .font(AppFont.footnote.weight(.semibold))
                .foregroundStyle(AppColor.accentInkOnWash)
                .padding(.horizontal, Spacing.md)
                .padding(.vertical, Spacing.xs)
                .glassControl(
                    .capsule,
                    tint: AppColor.accentPrimary.opacity(0.15),
                    border: AppColor.accentPrimary.opacity(0.30),
                    interactive: false
                )
                .minimumHitArea()
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.94))
        .accessibilityLabel(store.active == nil ? "Start fast" : "End fast")
    }

    @ViewBuilder
    private var quickActionLabel: some View {
        if store.active == nil {
            Label("Start", systemImage: "play.fill")
        } else {
            Label("End", systemImage: "stop.fill")
        }
    }

    private func endFast() {
        guard let id = store.active?.id else { return }
        store.end()
        Haptics.success()
        offerUndo(.ended(id))
    }

    /// `duration` is the clock on screen and the spoken form for VoiceOver.
    private func activeSubtitle(
        _ fast: FastSession,
        now: Date,
        duration: (TimeInterval) -> String = FastingEngine.clock
    ) -> String {
        let remaining = FastingEngine.remaining(fast, at: now)
        guard remaining > 0 else {
            return String(localized: "Goal reached · \(FastingLiveActivityService.protocolName(for: fast))")
        }
        return String(localized: "\(duration(remaining)) left · \(FastingLiveActivityService.protocolName(for: fast))")
    }

    private func idleSubtitle(now: Date, duration: (TimeInterval) -> String = FastingEngine.clock) -> String {
        // A fast finished today stays acknowledged for the rest of the
        // day instead of the card snapping straight back to "Start".
        if let last = store.ended.first, let endedAt = last.endedAt,
           Calendar.current.isDate(endedAt, inSameDayAs: now) {
            let fasted = duration(FastingEngine.elapsed(last, at: endedAt))
            return FastingEngine.metGoal(last)
                ? String(localized: "Fasted \(fasted) today · goal reached")
                : String(localized: "Fasted \(fasted) today")
        }
        let streak = FastingEngine.currentStreak(
            store.sessions, asOf: now, frozenDayKeys: dataStore.profile.streakFreezeDays,
            pausedDayKeys: dataStore.pausedDayKeys, calendar: .current
        )
        if streak > 0 {
            return String(localized: "\(streak)-day streak · next: \(lastPlanName)")
        }
        return String(localized: "Start a \(lastPlanName) fast")
    }

    /// Named the way the Lock Screen and widget name it.
    private var lastPlanName: String {
        let last = store.lastPlan
        return FastingLiveActivityService.protocolName(plan: last.plan, hours: last.hours)
    }
}

extension View {
    /// Asks before ending a fast that hasn't reached its goal: one stray
    /// tap on End would otherwise throw away hours and the streak day.
    func endFastEarlyConfirmation(isPresented: Binding<Bool>, onEnd: @escaping () -> Void) -> some View {
        confirmationDialog("End fast early?", isPresented: isPresented, titleVisibility: .visible) {
            Button("End fast", role: .destructive, action: onEnd)
            Button("Keep fasting", role: .cancel) {}
        } message: {
            Text("It hasn't reached its goal yet, so it won't count toward your streak.")
        }
    }
}
