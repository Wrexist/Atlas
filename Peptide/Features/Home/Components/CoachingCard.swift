import SwiftUI

/// Bevel-style single-line coaching message under the hero metric
/// trio. Turns the trio's three numbers into a recommendation —
/// "Excellent recovery — push today", "Short sleep, cap intensity",
/// "Catch up on \(N) doses" — so the user gets an action, not just
/// a dashboard read.
struct CoachingCard: View {
    let message: CoachingMessageEngine.CoachingMessage
    /// The on-device model's rephrasing of `message.body`, when one landed.
    var rephrasedBody: String?
    /// Runs `message.action`; the card is only a button when it has one.
    var onAction: ((CoachingMessageEngine.CoachingMessage.Action) -> Void)?

    var body: some View {
        if message.action == .dismissForToday, let onAction {
            // The line itself stays still; only the close glyph acts.
            card(showsChevron: false, reservesCloseButton: true)
                .overlay(alignment: .topTrailing) { closeButton { onAction(.dismissForToday) } }
        } else if let action = message.action, let onAction {
            Button {
                onAction(action)
            } label: {
                card(showsChevron: true)
            }
            .buttonStyle(ScalePressStyle(pressedScale: 0.98))
            .accessibilityHint(hint(for: action))
        } else {
            card(showsChevron: false)
        }
    }

    private func hint(for action: CoachingMessageEngine.CoachingMessage.Action) -> Text {
        switch action {
        case .connectHealth: Text("Asks to connect Apple Health")
        case .scrollToHabits: Text("Shows today's habits")
        case .scrollToDoses: Text("Shows today's doses")
        case .dismissForToday: Text("Hides this until tomorrow")
        }
    }

    private func closeButton(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(AppFont.scaled(13, weight: .semibold))
                .foregroundStyle(AppColor.textTertiary)
                .minimumHitArea()
        }
        .buttonStyle(.plain)
        .padding(Spacing.xs)
        .accessibilityLabel(Text("Dismiss"))
        .accessibilityHint(hint(for: .dismissForToday))
        .accessibilityIdentifier("coaching-dismiss")
    }

    private func card(showsChevron: Bool, reservesCloseButton: Bool = false) -> some View {
        HStack(alignment: .top, spacing: Spacing.md) {
            iconBadge

            VStack(alignment: .leading, spacing: Spacing.xs) {
                if showsEyebrow {
                    Text(message.eyebrow)
                        .font(AppFont.scaled(11, weight: .semibold))
                        .tracking(1.0)
                        .foregroundStyle(AppColor.textSecondary)
                }

                Text(message.title)
                    .font(AppFont.scaled(16, weight: .semibold))
                    .foregroundStyle(AppColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                if let body = rephrasedBody ?? message.body {
                    Text(body)
                        .font(AppFont.subheadline)
                        .foregroundStyle(AppColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .contentTransition(.opacity)
                        .appAnimation(AppAnimation.fadeIn, value: body)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, reservesCloseButton ? Spacing.lg : 0)

            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(AppFont.scaled(13, weight: .semibold))
                    .foregroundStyle(AppColor.textTertiary)
                    .frame(maxHeight: .infinity)
                    .accessibilityHidden(true)
            }
        }
        .padding(Spacing.lg)
        // The same raised surface as every other Today card, and no tone
        // colour: the screen keeps one accent, and the title already
        // carries whether the news is good or cautionary.
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        .contentShape(RoundedRectangle(cornerRadius: Spacing.cardCornerRadius, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("coaching-card")
    }

    /// "ON TRACK" over "You're on track" says it twice; the title wins.
    /// Checked by kind as well as text: in Swedish the two lines share
    /// no words ("ENLIGT PLAN" / "Du ligger rätt") yet still repeat.
    private var showsEyebrow: Bool {
        message.kind != .onTrack && !message.title.localizedCaseInsensitiveContains(message.eyebrow)
    }

    private var iconBadge: some View {
        IconTile(message.icon, size: 38, silhouette: .circle)
    }
}

#Preview {
    ZStack {
        AppColor.background.ignoresSafeArea()
        VStack(spacing: Spacing.md) {
            CoachingCard(message: .init(
                icon: "bolt.heart.fill",
                eyebrow: "COACHING",
                title: "Recovery is high",
                body: "Good day to push and stay consistent.",
                tone: .positive,
                kind: .strongRecovery
            ))
            CoachingCard(message: .init(
                icon: "moon.zzz.fill",
                eyebrow: "COACHING",
                title: "Lower recovery — 32%",
                body: "Consider an easier day. Hydrate and prioritize sleep.",
                tone: .cautionary,
                kind: .weakRecovery
            ))
            CoachingCard(message: .init(
                icon: "heart.text.square.fill",
                eyebrow: "GET STARTED",
                title: "Connect Apple Health",
                body: "Unlock Recovery and Sleep scores and your Biological Age.",
                tone: .neutral,
                kind: .connectHealth
            ), onAction: { _ in })
        }
        .padding(Spacing.lg)
    }
    .preferredColorScheme(.dark)
}
