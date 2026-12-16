import SwiftUI

/// Pause for sickness, an injury, travel or time off, turned on by the user, never
/// guessed. Meal, weigh-in, workout, habit, supplement, fridge, prep box
/// and Sunday reminders hold until the day picked; dose reminders keep
/// ringing. Opened from Settings → Reminders and the evening close.
struct RoutinePauseSheet: View {
    /// Set from the evening close, where the pause is for a day ahead:
    /// today is left out of it.
    var startsTomorrow = false
    @Environment(DataStore.self) private var dataStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var reason: RoutinePause.Reason = .sick
    /// Where it hurts, for an injury; nil pauses training like sickness.
    @State private var area: RoutinePause.InjuryArea?
    @State private var days = PauseEngine.defaultDays
    @State private var untilTurnedOn = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                header
                if let pause = dataStore.activePause {
                    runningCard(pause)
                } else {
                    reasonSection
                    if reason == .injured { areaSection }
                    lengthSection
                }
            }
            .padding(.horizontal, Spacing.screenPadding)
            .padding(.top, Spacing.xxl)
            .padding(.bottom, Spacing.lg)
        }
        .pinnedFooter(fadeHeight: Spacing.md) {
            footerButton
                .padding(.horizontal, Spacing.screenPadding)
                .padding(.top, Spacing.lg)
                .padding(.bottom, Spacing.md)
        }
        .liquidGlassPresentation(detents: [.medium, .large])
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("Pause")
                .font(AppFont.title3)
                .foregroundStyle(AppColor.textPrimary)
            Text("Sick, injured, away or off? Reminders rest, and paused days count neither for nor against your minimum day or streaks. Dose reminders keep ringing.")
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var reasonSection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Why")
                .font(AppFont.headline)
                .foregroundStyle(AppColor.textPrimary)
                .accessibilityAddTraits(.isHeader)
            // Stacked at accessibility sizes, so the chips don't run off
            // the sheet's edge.
            let chips = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.chipSpacing))
                : AnyLayout(HStackLayout(spacing: Spacing.chipSpacing))
            chips {
                ForEach(RoutinePause.Reason.allCases, id: \.self) { option in
                    GlassChip(option.title, icon: option.systemImage, isSelected: reason == option) {
                        AppAnimation.with(AppAnimation.springSmooth) { reason = option }
                    }
                }
            }
        }
    }

    /// An injury placed on one area keeps the rest of training going: the
    /// plan and the session builder leave that area out until a week after.
    private var areaSection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Where")
                .font(AppFont.headline)
                .foregroundStyle(AppColor.textPrimary)
                .accessibilityAddTraits(.isHeader)
            FlowLayout(spacing: Spacing.chipSpacing) {
                ForEach(RoutinePause.InjuryArea.allCases, id: \.self) { option in
                    GlassChip(option.title, isSelected: area == option) {
                        area = area == option ? nil : option
                    }
                    .accessibilityIdentifier("pause-area-\(option.rawValue)")
                }
            }
            (area == nil
                ? Text("Pick an area to keep training the rest of your body. Without one, training rests too.")
                : Text("Training goes on around it. The plan and the session builder leave it out until a week after you're back."))
                .font(AppFont.footnote)
                .foregroundStyle(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .transition(.opacity)
    }

    private var lengthSection: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            StepperRow(
                stepper: LiquidGlassStepper(
                    label: "Pause length",
                    value: $days,
                    range: 1...PauseEngine.maxDays,
                    formatter: { $0 == 1 ? String(localized: "1 day") : String(localized: "\($0) days") },
                    width: 88
                )
            ) {
                Text("For")
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textSecondary)
            }
            .disabled(untilTurnedOn)
            .opacity(untilTurnedOn ? 0.4 : 1)
            GlassChip("Until I turn it back on", isSelected: untilTurnedOn) {
                untilTurnedOn.toggle()
            }
            returnLine
                .font(AppFont.footnote)
                .foregroundStyle(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var returnLine: Text {
        startsTomorrow
            ? Text("Starts tomorrow. Reminders come back on \(Self.dayLabel(returnDay)).")
            : Text("Reminders come back on \(Self.dayLabel(returnDay)).")
    }

    private func runningCard(_ pause: RoutinePause) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Label {
                Text("Paused, back on \(Self.dayLabel(PauseEngine.returnDay(of: pause, calendar: .current)))")
            } icon: {
                Image(systemName: pause.reason.systemImage)
                    .foregroundStyle(AppColor.textSecondary)
            }
            .font(AppFont.headline)
            .foregroundStyle(AppColor.textPrimary)
            Text("Reminders come back by themselves that morning. Dose reminders keep ringing.")
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var footerButton: some View {
        if dataStore.activePause != nil {
            PrimaryCTAButton(title: "End pause", icon: "play.fill") {
                Haptics.success()
                dataStore.endPause()
                dismiss()
            }
            .accessibilityIdentifier("pause-end")
        } else {
            PrimaryCTAButton(title: "Pause reminders", icon: "pause.fill") {
                Haptics.success()
                dataStore.startPause(reason, area: reason == .injured ? area : nil, days: chosenDays, startsTomorrow: startsTomorrow)
                dismiss()
            }
            .accessibilityIdentifier("pause-start")
        }
    }

    /// "Until I turn it back on" still ends by itself after the longest
    /// pause, so a forgotten pause can't mute reminders for good.
    private var chosenDays: Int { untilTurnedOn ? PauseEngine.maxDays : days }

    private var returnDay: Date {
        PauseEngine.resumeDay(startsTomorrow: startsTomorrow, days: chosenDays, now: Date(), calendar: .current)
    }

    /// "Thu 10 Dec".
    static func dayLabel(_ day: Date) -> String {
        day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }
}

extension RoutinePause.Reason {
    var title: LocalizedStringKey {
        switch self {
        case .sick: "Sick"
        case .travel: "Travel"
        case .timeOff: "Time off"
        case .injured: "Injured"
        }
    }

    var systemImage: String {
        switch self {
        case .sick: "bed.double.fill"
        case .travel: "airplane"
        case .timeOff: "sun.max.fill"
        case .injured: "bandage.fill"
        }
    }
}

extension RoutinePause.InjuryArea {
    var title: LocalizedStringKey {
        switch self {
        case .shoulder: "Shoulder"
        case .armWrist: "Arm or wrist"
        case .back: "Back or neck"
        case .hipKnee: "Hip or knee"
        case .ankle: "Ankle or foot"
        }
    }
}

/// "Paused, back on Thu 10 Dec · End": one calm line while a pause runs, on
/// Today's Now card and in Settings. Only "End" ends the pause, so a tap
/// that starts a scroll across the line doesn't.
struct PauseStatusLine: View {
    let pause: RoutinePause
    let onEnd: () -> Void

    var body: some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: "pause.circle")
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textSecondary)
                .accessibilityHidden(true)
            Text("Paused, back on \(RoutinePauseSheet.dayLabel(PauseEngine.returnDay(of: pause, calendar: .current)))")
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textSecondary)
            Text(verbatim: "·")
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textTertiary)
                .accessibilityHidden(true)
            Button(action: onEnd) {
                Text("End")
                    .font(AppFont.subheadline.weight(.semibold))
                    .foregroundStyle(AppColor.accentPrimary)
                    .minimumHitArea()
            }
            .buttonStyle(ScalePressStyle())
            .accessibilityHint(Text("Turns your reminders back on now"))
            .accessibilityIdentifier("pause-status-end")
            Spacer(minLength: 0)
        }
        .frame(minHeight: Spacing.minimumHitTarget)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pause-status-line")
    }
}

/// "Welcome back" on top of the Now card after two or more days with
/// nothing logged: one tap counts them as paused, for the reason picked,
/// so a streak or the minimum day doesn't open on a loss. "Not now" hides
/// it for a day. Switched off in Settings → Reminders.
struct WelcomeBackLine: View {
    let days: Int
    let onPause: (RoutinePause.Reason) -> Void
    let onDismiss: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text("Welcome back")
                .font(AppFont.subheadline.weight(.semibold))
                .foregroundStyle(AppColor.textPrimary)
            Text("Count the last \(days) days as paused? Your streaks stay safe.")
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            // Stacked at accessibility sizes, so neither answer wraps
            // inside half the row.
            let answers = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                : AnyLayout(HStackLayout(spacing: Spacing.lg))
            answers {
                Menu {
                    ForEach(RoutinePause.Reason.allCases, id: \.self) { reason in
                        Button {
                            Haptics.success()
                            onPause(reason)
                        } label: {
                            Label(reason.title, systemImage: reason.systemImage)
                        }
                    }
                } label: {
                    Text("Count as paused")
                        .font(AppFont.subheadline.weight(.semibold))
                        .foregroundStyle(AppColor.accentPrimary)
                        .frame(minWidth: Spacing.minimumHitTarget, minHeight: Spacing.minimumHitTarget)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("welcome-back-pause")
                Button(action: onDismiss) {
                    Text("Not now")
                        .font(AppFont.subheadline)
                        .foregroundStyle(AppColor.textSecondary)
                        .frame(minWidth: Spacing.minimumHitTarget, minHeight: Spacing.minimumHitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(ScalePressStyle(pressedScale: 0.98))
                .accessibilityIdentifier("welcome-back-dismiss")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.top, Spacing.xs)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("welcome-back-line")
    }
}
