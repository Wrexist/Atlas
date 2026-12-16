import SwiftUI

/// Log a meal in words instead of a photo: "two eggs, a cheese sandwich
/// and a glass of milk". Typed, or spoken with the microphone row, which
/// writes into the same field. Lands on the same review as a photo.
struct MealDescriptionSheet: View {
    @Binding var text: String
    var title: LocalizedStringKey = "Type or dictate"
    var placeholder: LocalizedStringKey = "2 eggs and a coffee"
    let onAnalyse: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @FocusState private var focused: Bool
    @State private var dictation = SpeechDictation()

    /// The most the scanner reads, here and on the server.
    private static let maxLength = 500
    /// Where the count shows, before dictation runs past the limit.
    private static let countFrom = 400

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isTooLong: Bool { trimmed.count > Self.maxLength }
    private var isListening: Bool { dictation.state == .listening || dictation.state == .starting }

    var body: some View {
        NavigationStack {
            // Dictate first: the field opens with the keyboard up, which
            // would cover a row below it at large text sizes.
            EditorPage {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    EditorSection {
                        dictateRow
                    }
                    dictationFooter
                }
                .appAnimation(AppAnimation.quick, value: dictation.state)

                // The hint sits above the field so the keyboard never hides it.
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    Text("Add amounts if you can, like “a big bowl” or “200 g”.")
                        .font(AppFont.footnote)
                        .foregroundStyle(AppColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, Spacing.xs)
                    EditorSection {
                        TextField(placeholder, text: $text, axis: .vertical)
                            .lineLimit(3...8)
                            .font(AppFont.body)
                            .foregroundStyle(AppColor.textPrimary)
                            .focused($focused)
                            .submitLabel(.done)
                            .accessibilityIdentifier("meal-description-field")
                    }
                    lengthFooter
                }
                .appAnimation(AppAnimation.quick, value: isTooLong)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Analyze") {
                        dictation.stop()
                        onAnalyse(String(trimmed.prefix(Self.maxLength)))
                    }
                    .fontWeight(.semibold)
                    .disabled(trimmed.count < 2 || isTooLong)
                    .accessibilityIdentifier("meal-description-analyze")
                }
            }
            .task {
                // A focus set on appear is dropped while the sheet still animates in.
                try? await Task.sleep(for: AppAnimation.sheetDismissDelay)
                focused = true
            }
            .onDisappear { dictation.stop() }
            // Each spoken phrase rewrites the field from what was there when
            // dictation began, so typing into it would be overwritten.
            .onChange(of: focused) { _, isFocused in
                if isFocused, isListening { dictation.stop() }
            }
        }
    }

    private var dictateRow: some View {
        Button {
            toggleDictation()
        } label: {
            HStack(spacing: Spacing.md) {
                Image(systemName: isListening ? "stop.fill" : "mic.fill")
                    .font(AppFont.scaled(16, weight: .semibold))
                    .foregroundStyle(AppColor.onAccent)
                    .frame(width: Spacing.minimumHitTarget, height: Spacing.minimumHitTarget)
                    .background(Circle().fill(AppColor.accentFill))
                    .contentTransition(.symbolEffect(.replace))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(isListening ? "Listening…" : "Dictate")
                        .font(AppFont.headline)
                        .foregroundStyle(AppColor.textPrimary)
                    Text(isListening ? "Tap to stop" : "Say what you ate, as you’d tell a friend")
                        .font(AppFont.footnote)
                        .foregroundStyle(AppColor.textSecondary)
                }
                Spacer(minLength: 0)
                if isListening {
                    Image(systemName: "waveform")
                        .font(AppFont.scaled(20, weight: .medium))
                        .foregroundStyle(AppColor.accentPrimary)
                        .symbolEffect(.variableColor.iterative, isActive: isListening)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("meal-description-dictate")
        .accessibilityLabel(isListening ? Text("Stop dictating") : Text("Dictate"))
        .appAnimation(AppAnimation.springSnappy, value: isListening)
    }

    /// A count near the limit, and past it what to do instead of losing
    /// the last foods silently.
    @ViewBuilder
    private var lengthFooter: some View {
        if isTooLong {
            EditorFootnote(text: Text("Too long to read in one go. Analyze part of it, then add the rest with Add more food."),
                           tint: AppColor.warning)
        } else if trimmed.count > Self.countFrom {
            EditorFootnote(text: Text("\(trimmed.count) of \(Self.maxLength) characters").monospacedDigit())
        }
    }

    @ViewBuilder
    private var dictationFooter: some View {
        switch dictation.state {
        case .denied:
            VStack(alignment: .leading, spacing: Spacing.xs) {
                EditorFootnote(text: Text("Microphone or speech recognition is off for Winday."))
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .font(AppFont.footnote.weight(.semibold))
                .padding(.horizontal, Spacing.xs)
                .minimumHitArea()
            }
        case .unavailable:
            EditorFootnote(text: Text("Dictation isn't available right now. The microphone on the keyboard works too."))
        case .idle, .starting, .listening:
            EmptyView()
        }
    }

    private func toggleDictation() {
        Haptics.impact(.soft)
        if isListening {
            dictation.stop()
            return
        }
        focused = false
        let typed = text
        Task {
            await dictation.start(locale: locale, prefix: typed) { heard in
                text = heard
            }
        }
    }
}
