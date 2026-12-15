import SwiftUI

/// A short slow-breathing session: four seconds in, six out, six breaths
/// a minute, which is in the range that raises HRV within minutes
/// (Laborde et al. 2022, meta-analysis). A circle grows and shrinks with
/// the breath and a soft tap marks each turn, so it works eyes closed.
/// Offered where stress shows: the Stress section and Today's Now card.
struct BreathingSessionView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var stage: Stage = .choosing
    @State private var phase: Phase = .inhale
    @State private var expanded = false

    enum Stage: Equatable {
        case choosing
        case breathing(minutes: Int, startedAt: Date)
        case done(minutes: Int)
    }

    enum Phase: Equatable { case inhale, exhale }

    static let inhaleSeconds = 4
    static let exhaleSeconds = 6
    static let choices = [1, 3]

    var body: some View {
        VStack(spacing: Spacing.xl) {
            switch stage {
            case .choosing: choosing
            case .breathing(let minutes, let startedAt): breathing(minutes: minutes, startedAt: startedAt)
            case .done(let minutes): done(minutes: minutes)
            }
        }
        .padding(Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .appSensoryFeedback(.impact(weight: .light), trigger: phase) { _, _ in isBreathing }
        .appSensoryFeedback(.success, trigger: stage) { _, new in
            if case .done = new { return true }
            return false
        }
        .keepsScreenAwake(activity: stage, quietLimit: .seconds(4 * 60))
        .presentationDetents([.large])
        .accessibilityIdentifier("breathing-session")
    }

    private var isBreathing: Bool {
        if case .breathing = stage { return true }
        return false
    }

    // MARK: - Choosing

    private var choosing: some View {
        VStack(spacing: Spacing.xl) {
            Spacer(minLength: 0)
            circle(scale: 0.75)
            VStack(spacing: Spacing.sm) {
                Text("Slow breathing")
                    .font(AppFont.scaled(28, weight: .bold, relativeTo: .largeTitle))
                    .foregroundStyle(AppColor.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text("In for four seconds, out for six. Slow breathing like this calms the body and lifts HRV within a few minutes.")
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            HStack(spacing: Spacing.md) {
                ForEach(Self.choices, id: \.self) { minutes in
                    Button {
                        start(minutes: minutes)
                    } label: {
                        Text("\(minutes) min")
                            .font(AppFont.scaled(16, weight: .semibold))
                            .foregroundStyle(AppColor.textPrimary)
                            .frame(maxWidth: .infinity, minHeight: Spacing.minimumHitTarget + Spacing.md)
                            .glassControl(.rect(cornerRadius: Spacing.controlCornerRadius))
                    }
                    .buttonStyle(ScalePressStyle(pressedScale: 0.96))
                    .accessibilityLabel(Text("Breathe for \(minutes) minutes"))
                    .accessibilityIdentifier("breathing-\(minutes)")
                }
            }
            closeButton("Not now")
        }
    }

    // MARK: - Breathing

    private func breathing(minutes: Int, startedAt: Date) -> some View {
        VStack(spacing: Spacing.xl) {
            Spacer(minLength: 0)
            circle(scale: expanded ? 1 : 0.55)
                .overlay {
                    Text(phase == .inhale ? "Breathe in" : "Breathe out")
                        .font(AppFont.scaled(24, weight: .semibold))
                        .foregroundStyle(AppColor.textPrimary)
                        .contentTransition(.opacity)
                        .accessibilityAddTraits(.updatesFrequently)
                }
            TimelineView(.periodic(from: startedAt, by: 1)) { context in
                let left = max(0, minutes * 60 - Int(context.date.timeIntervalSince(startedAt)))
                Text(Duration.seconds(left).formatted(.time(pattern: .minuteSecond)))
                    .font(AppFont.scaled(16, weight: .medium))
                    .foregroundStyle(AppColor.textSecondary)
                    .monospacedDigit()
            }
            Spacer(minLength: 0)
            closeButton("Stop")
        }
        .task(id: startedAt) { await run(minutes: minutes, startedAt: startedAt) }
    }

    private func run(minutes: Int, startedAt: Date) async {
        let breaths = minutes * 60 / (Self.inhaleSeconds + Self.exhaleSeconds)
        for _ in 0..<breaths {
            phase = .inhale
            AppAnimation.with(AppAnimation.breatheIn) { expanded = true }
            guard (try? await Task.sleep(for: .seconds(Self.inhaleSeconds))) != nil else { return }
            phase = .exhale
            AppAnimation.with(AppAnimation.breatheOut) { expanded = false }
            guard (try? await Task.sleep(for: .seconds(Self.exhaleSeconds))) != nil else { return }
        }
        BreathingLog.record(DateInterval(start: startedAt, end: .now))
        AppAnimation.with(AppAnimation.springSmooth) { stage = .done(minutes: minutes) }
    }

    // MARK: - Done

    private func done(minutes: Int) -> some View {
        VStack(spacing: Spacing.xl) {
            Spacer(minLength: 0)
            Image(systemName: "checkmark")
                .font(AppFont.scaled(40, weight: .semibold, relativeTo: .largeTitle))
                .foregroundStyle(AppColor.accentPrimary)
                .frame(width: 96, height: 96)
                .glassControl(.circle, interactive: false)
                .accessibilityHidden(true)
            VStack(spacing: Spacing.sm) {
                Text("\(minutes) min of slow breathing")
                    .font(AppFont.scaled(24, weight: .bold))
                    .foregroundStyle(AppColor.textPrimary)
                    .multilineTextAlignment(.center)
                Text("Your heart rate before and after shows under Stress once your watch has read it.")
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            PrimaryCTAButton(title: "Done") { dismiss() }
        }
    }

    // MARK: - Parts

    /// The breath: a soft accent disc. With Reduce Motion it stays still
    /// and the words carry the rhythm.
    private func circle(scale: CGFloat) -> some View {
        Circle()
            .fill(
                RadialGradient(
                    colors: [AppColor.accentPrimary.opacity(0.35), AppColor.accentPrimary.opacity(0.08)],
                    center: .center,
                    startRadius: 0,
                    endRadius: 130
                )
            )
            .overlay { Circle().strokeBorder(AppColor.accentPrimary.opacity(0.4), lineWidth: 1.5) }
            .frame(width: 240, height: 240)
            .scaleEffect(reduceMotion ? 0.8 : scale)
            .accessibilityHidden(true)
    }

    private func closeButton(_ title: LocalizedStringKey) -> some View {
        Button { dismiss() } label: {
            Text(title)
                .font(AppFont.subheadline.weight(.semibold))
                .foregroundStyle(AppColor.textSecondary)
                .frame(minHeight: Spacing.minimumHitTarget)
        }
        .buttonStyle(.plain)
    }

    private func start(minutes: Int) {
        phase = .inhale
        expanded = false
        stage = .breathing(minutes: minutes, startedAt: .now)
    }
}
