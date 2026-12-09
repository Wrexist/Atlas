import SwiftUI

/// Shared empty-state surface used by the primary lists (Protocols,
/// Peptides, Insights, per-protocol dose log) so every "nothing to
/// show yet" reads with one premium visual rhythm instead of
/// scattered inline VStacks. Two styles:
///
///   • `.fullScreen` — hero treatment with a filled icon medallion,
///     bright title in the primary text colour, optional primary
///     CTA + optional secondary hint. Used at the centre of an
///     otherwise blank scroll.
///   • `.compact` — small inline empty state for in-card surfaces
///     (Daily Plan, Health Correlation, detail panels). Reads as
///     muted helper text, not a hero.
///
/// Phase 35c rewrote the hero treatment — icon medallion, glass
/// card backdrop, secondary action — so the half-dozen inline
/// `GlassCard { VStack { Image ... } }` empty states across the app
/// can collapse to one type without losing their warmth.
struct EmptyStateView: View {
    let icon: String
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    var action: Action? = nil
    /// Secondary hint or affordance below the primary CTA. Renders
    /// as a ghost text button without a background, so it reads as
    /// a "you can also…" rather than a competing CTA.
    var secondary: Action? = nil
    var style: Style = .fullScreen
    /// The hero caps its headline and message at AX1 and its CTA at
    /// xxxLarge, which keeps a long title out of a column of single words.
    /// A caller whose copy is short enough to wrap cleanly at every size
    /// passes `false` so the text keeps growing to AX5.
    var capsTextSize: Bool = true

    enum Style {
        case fullScreen
        case compact
    }

    struct Action {
        let title: LocalizedStringKey
        let icon: String?
        let perform: () -> Void

        init(title: LocalizedStringKey, icon: String? = nil, perform: @escaping () -> Void) {
            self.title = title
            self.icon = icon
            self.perform = perform
        }
    }

    var body: some View {
        switch style {
        case .fullScreen: heroContent
        case .compact:    compactContent
        }
    }

    // MARK: - Hero treatment

    private var textLimit: PartialRangeThrough<DynamicTypeSize> {
        capsTextSize ? ...DynamicTypeSize.accessibility1 : ...DynamicTypeSize.accessibility5
    }

    private var buttonLimit: PartialRangeThrough<DynamicTypeSize> {
        capsTextSize ? ...DynamicTypeSize.xxxLarge : ...DynamicTypeSize.accessibility5
    }

    private var heroContent: some View {
        GlassCard {
            VStack(spacing: Spacing.lg) {
                heroMedallion

                VStack(spacing: Spacing.sm) {
                    // A two-word headline stops at AX1 so it doesn't
                    // break into a column of single words.
                    Text(title)
                        .font(AppFont.title2)
                        .fontWeight(.semibold)
                        .foregroundStyle(AppColor.textPrimary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .dynamicTypeSize(textLimit)

                    // Capped with the title so the body never outgrows
                    // the headline above it.
                    Text(message)
                        .font(AppFont.subheadline)
                        .foregroundStyle(AppColor.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .dynamicTypeSize(textLimit)
                }
                .padding(.horizontal, Spacing.sm)
                .accessibilityElement(children: .combine)

                if let action {
                    GlassButton(
                        title: action.title,
                        icon: action.icon,
                        style: .primary,
                        isFullWidth: true
                    ) {
                        action.perform()
                    }
                    // Stops below the accessibility sizes so the CTA keeps
                    // its icon and one or two lines instead of a wall of
                    // text; the message above still scales all the way.
                    .dynamicTypeSize(buttonLimit)
                    .padding(.top, Spacing.xs)
                }

                if let secondary {
                    secondaryButton(secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.md)
        }
    }

    /// A large raised key hosting the SF Symbol, so the hero card has a
    /// focal point without a custom illustration per empty-state surface.
    /// Decorative: the title below says what's empty.
    private var heroMedallion: some View {
        IconTile(icon, size: 72)
            .padding(.top, Spacing.sm)
    }

    // MARK: - Compact treatment (in-card)

    private var compactContent: some View {
        VStack(spacing: Spacing.sm) {
            Image(systemName: icon)
                .font(AppFont.scaled(26, relativeTo: .largeTitle))
                .foregroundStyle(AppColor.textTertiary)
                .symbolRenderingMode(.hierarchical)
                .accessibilityHidden(true)

            VStack(spacing: Spacing.xs) {
                Text(title)
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textSecondary)
                    .multilineTextAlignment(.center)

                Text(message)
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textTertiary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, Spacing.lg)
            .accessibilityElement(children: .combine)

            if let action {
                GlassButton(
                    title: action.title,
                    icon: action.icon,
                    style: .primary
                ) {
                    action.perform()
                }
                .padding(.top, Spacing.xs)
            }

            if let secondary {
                secondaryButton(secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Spacing.md)
    }

    /// The "you can also…" action, drawn as the app's text button: accent
    /// ink reads as tappable, where the old uppercase tertiary caption
    /// read as a section label, and no surface keeps it below the CTA.
    private func secondaryButton(_ secondary: Action) -> some View {
        GlassButton(title: secondary.title, icon: secondary.icon, style: .ghost) {
            secondary.perform()
        }
    }
}

#Preview("With primary + secondary") {
    ZStack {
        AppColor.background.ignoresSafeArea()
        EmptyStateView(
            icon: "list.clipboard.fill",
            title: "No protocols yet",
            message: "Create your first peptide protocol to start tracking doses, streaks, and adherence.",
            action: .init(title: "Create Protocol", icon: "plus", perform: {}),
            secondary: .init(title: "Browse the library", icon: "magnifyingglass", perform: {})
        )
        .padding(Spacing.screenPadding)
    }
    .preferredColorScheme(.dark)
}

#Preview("Compact (in-card)") {
    ZStack {
        AppColor.background.ignoresSafeArea()
        GlassCard {
            EmptyStateView(
                icon: "magnifyingglass",
                title: "No matches",
                message: "Try a different search term.",
                style: .compact
            )
        }
        .padding(Spacing.screenPadding)
    }
    .preferredColorScheme(.dark)
}
