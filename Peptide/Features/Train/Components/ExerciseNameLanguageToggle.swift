import SwiftUI

/// "SV | EN" switch for exercise names. One tap flips every bundled name
/// in the app; search keeps matching both languages either way.
struct ExerciseNameLanguageToggle: View {
    @Binding var stored: String?

    private var language: ExerciseNameLanguage { ExerciseNames.language(stored: stored) }

    var body: some View {
        Button {
            Haptics.selection()
            stored = (language == .swedish ? ExerciseNameLanguage.english : .swedish).rawValue
        } label: {
            HStack(spacing: 0) {
                segment("SV", isOn: language == .swedish)
                segment("EN", isOn: language == .english)
            }
            .padding(Spacing.xxs)
            .background(Capsule(style: .continuous).fill(AppColor.surfaceSecondary))
            .overlay(Capsule(style: .continuous).strokeBorder(AppColor.glassBorder, lineWidth: 0.5))
            .appAnimation(AppAnimation.quick, value: language)
            .minimumHitArea()
        }
        .buttonStyle(.scalePress)
        .accessibilityLabel("Exercise names")
        .accessibilityValue(language == .swedish ? String(localized: "Swedish") : String(localized: "English"))
        .accessibilityHint("Switches exercise names between Swedish and English")
        .accessibilityIdentifier("exercise-name-language")
    }

    private func segment(_ code: String, isOn: Bool) -> some View {
        Text(verbatim: code)
            .font(AppFont.caption2.weight(.semibold))
            .foregroundStyle(isOn ? AppColor.accentInkOnWash : AppColor.textSecondary)
            .padding(.horizontal, Spacing.sm)
            .padding(.vertical, Spacing.xs)
            .background {
                if isOn { Capsule(style: .continuous).fill(AppColor.accentPrimary.opacity(0.18)) }
            }
    }
}
