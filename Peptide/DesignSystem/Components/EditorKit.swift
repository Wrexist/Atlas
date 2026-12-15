import SwiftUI

// The parts every edit sheet is built from, in place of the stock grouped
// `Form`: a page on the app backdrop whose sections rise in one after
// another, charcoal cards with hairline dividers between rows, labelled
// rows that stack at accessibility sizes, and a minus/plus stepper around
// a number field so a value can be nudged without the keyboard.
//
// The sheet keeps its own state, focus and validation. These views only
// lay it out, so moving a sheet off `Form` changes how it looks and not
// what it saves.

/// The scrolling page an edit sheet sits on. Each top-level child is a
/// section: it gets the page gutter and eases in after the one above it.
struct EditorPage<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                Group(subviews: content) { sections in
                    ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                        section.sectionAppear(index: index)
                    }
                }
            }
            .padding(.horizontal, Spacing.screenPadding)
            .padding(.top, Spacing.md)
            .padding(.bottom, Spacing.xxxxl)
            .readableContentWidth()
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(AppColor.background.ignoresSafeArea())
        .tint(AppColor.accentPrimary)
    }
}

/// A titled card of rows. Each child view is one row; rows are padded to a
/// comfortable height and split by hairlines.
struct EditorSection<Content: View>: View {
    var title: Text?
    var footer: Text?
    @ViewBuilder var content: Content

    init(_ title: LocalizedStringKey? = nil, footer: Text? = nil, @ViewBuilder content: () -> Content) {
        self.title = title.map { Text($0) }
        self.footer = footer
        self.content = content()
    }

    init(verbatimTitle title: Text, footer: Text? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.footer = footer
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            if let title {
                EditorSectionHeader(title: title)
            }
            VStack(alignment: .leading, spacing: 0) {
                Group(subviews: content) { rows in
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        if index > 0 {
                            Divider().overlay(AppColor.glassBorder)
                        }
                        row
                            .padding(.vertical, Spacing.md)
                            .frame(maxWidth: .infinity, minHeight: Spacing.minimumHitTarget, alignment: .leading)
                    }
                }
            }
            .padding(.horizontal, Spacing.cardPadding)
            .glassSurface(cornerRadius: Spacing.cardCornerRadius)
            if let footer {
                EditorFootnote(text: footer)
            }
        }
    }
}

/// The small heading over a section's card.
struct EditorSectionHeader: View {
    let title: Text

    var body: some View {
        title
            .font(AppFont.subheadline.weight(.semibold))
            .foregroundStyle(AppColor.textSecondary)
            .padding(.horizontal, Spacing.xs)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Explanatory copy under a card, or a warning when `tint` says so.
struct EditorFootnote: View {
    let text: Text
    var tint: Color = AppColor.textSecondary

    var body: some View {
        text
            .font(AppFont.caption2)
            .foregroundStyle(tint)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Spacing.xs)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A row with its name on the leading edge and the control on the
/// trailing edge. At accessibility sizes the control drops under the name,
/// so neither gets squeezed.
struct EditorLabeledRow<Control: View>: View {
    let title: Text
    var systemImage: String?
    @ViewBuilder var control: Control

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(_ title: LocalizedStringKey, systemImage: String? = nil, @ViewBuilder control: () -> Control) {
        self.title = Text(title)
        self.systemImage = systemImage
        self.control = control()
    }

    init(verbatimTitle title: Text, systemImage: String? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.systemImage = systemImage
        self.control = control()
    }

    var body: some View {
        let stacks = dynamicTypeSize.isAccessibilitySize
        let layout = stacks
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.sm))
            : AnyLayout(HStackLayout(spacing: Spacing.md))
        layout {
            HStack(spacing: Spacing.sm) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(AppFont.scaled(16, weight: .semibold))
                        .foregroundStyle(AppColor.textSecondary)
                        .frame(minWidth: AppFont.scaledValue(22))
                        .accessibilityHidden(true)
                }
                title
                    .font(AppFont.body)
                    .foregroundStyle(AppColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !stacks { Spacer(minLength: Spacing.sm) }
            control
        }
    }
}

/// A row with a small caption above a full-width control: a name, a note,
/// anything that reads better on its own line.
struct EditorStackedRow<Control: View>: View {
    let title: Text
    @ViewBuilder var control: Control

    init(_ title: LocalizedStringKey, @ViewBuilder control: () -> Control) {
        self.title = Text(title)
        self.control = control()
    }

    init(verbatimTitle title: Text, @ViewBuilder control: () -> Control) {
        self.title = title
        self.control = control()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            title
                .font(AppFont.caption2)
                .foregroundStyle(AppColor.textSecondary)
            control
                .font(AppFont.body)
                .foregroundStyle(AppColor.textPrimary)
        }
    }
}

/// A number field between a minus and a plus. The buttons step the typed
/// value to the next multiple of `step` inside `range` and write it back
/// in the locale's format, so the sheet's own parsing and validation see
/// exactly what they would if the user had typed it. The field itself is
/// the caller's, so its focus and keyboard stay where the sheet set them.
struct EditorStepperField<Field: View>: View {
    @Binding var text: String
    var unit: String?
    var step: Double = 1
    var range: ClosedRange<Double> = 0...100_000
    var fractionDigits: Int = 0
    /// What VoiceOver calls the value, e.g. "Calories".
    let label: Text
    @ViewBuilder var field: Field

    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var controlSize: DynamicTypeSize { min(dynamicTypeSize, .xxxLarge) }

    var body: some View {
        HStack(spacing: 0) {
            nudgeButton(up: false)
            HStack(spacing: Spacing.xxs) {
                field
                    .multilineTextAlignment(.center)
                    .font(AppFont.scaled(16, weight: .semibold, in: controlSize))
                    .monospacedDigit()
                    .foregroundStyle(AppColor.textPrimary)
                    .fixedSize()
                if let unit {
                    Text(verbatim: unit)
                        .font(AppFont.scaled(13, weight: .medium, in: controlSize))
                        .foregroundStyle(AppColor.textSecondary)
                        .lineLimit(1)
                        .fixedSize()
                        .accessibilityHidden(true)
                }
            }
            .frame(minWidth: AppFont.scaledValue(64, in: controlSize), minHeight: Spacing.minimumHitTarget)
            nudgeButton(up: true)
        }
        .background(Capsule().fill(AppColor.textPrimary.opacity(0.06)))
        .accessibilityElement(children: .contain)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: nudge(up: true)
            case .decrement: nudge(up: false)
            @unknown default: break
            }
        }
    }

    private var value: Double? { EditorNumber.parse(text, locale: locale) }

    private func nudgeButton(up: Bool) -> some View {
        let side = AppFont.scaledValue(32, in: controlSize)
        let current = value ?? range.lowerBound
        let atLimit = up ? current >= range.upperBound : (value == nil || current <= range.lowerBound)
        return Button { nudge(up: up) } label: {
            Image(systemName: up ? "plus" : "minus")
                .font(AppFont.scaled(13, weight: .bold, in: controlSize))
                .foregroundStyle(atLimit ? AppColor.textTertiary : AppColor.textPrimary)
                .frame(width: side, height: side)
                .contentShape(Circle())
        }
        .buttonStyle(ScalePressStyle())
        .minimumHitArea()
        .disabled(atLimit)
        .accessibilityLabel(up ? Text("More \(label)") : Text("Less \(label)"))
    }

    private func nudge(up: Bool) {
        let next = EditorNumber.stepped(value, up: up, step: step, in: range)
        guard next != value else { return }
        Haptics.selection()
        AppAnimation.with(AppAnimation.quick) {
            text = EditorNumber.format(next, fractionDigits: fractionDigits, locale: locale)
        }
    }
}

/// Number parsing and stepping for `EditorStepperField`. Pure, so the
/// stepping rules are tested without a view.
enum EditorNumber {
    /// The typed value in the locale's format, or in plain "1.5" form, or
    /// nil when the field is blank or not a number.
    static func parse(_ text: String, locale: Locale) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        if let number = formatter.number(from: trimmed) { return number.doubleValue }
        return Double(trimmed.replacingOccurrences(of: ",", with: "."))
    }

    /// The next multiple of `step` above or below `value`, kept in
    /// `range`. A value between steps lands on the nearer step in the
    /// direction pressed, so 47 steps to 50 or 45 rather than 52 or 42. A
    /// blank field starts from the bottom of the range.
    static func stepped(_ value: Double?, up: Bool, step: Double, in range: ClosedRange<Double>) -> Double {
        guard let value, step > 0 else { return up ? min(range.lowerBound + max(step, 0), range.upperBound) : range.lowerBound }
        let ratio = value / step
        let tolerance = 1e-9
        let next: Double
        if up {
            next = (ratio + tolerance).rounded(.down) * step + step
        } else {
            next = (ratio - tolerance).rounded(.up) * step - step
        }
        return min(max(next, range.lowerBound), range.upperBound)
    }

    /// `value` with up to `fractionDigits` decimals, no grouping, in the
    /// locale's decimal separator.
    static func format(_ value: Double, fractionDigits: Int, locale: Locale) -> String {
        value.formatted(
            .number
                .precision(.fractionLength(0...max(fractionDigits, 0)))
                .grouping(.never)
                .locale(locale)
        )
    }
}

/// The one destructive action at the foot of an edit sheet, on its own
/// card so it can't be mistaken for a row.
struct EditorDeleteButton: View {
    let title: LocalizedStringKey
    let action: () -> Void

    init(_ title: LocalizedStringKey, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(role: .destructive, action: action) {
            Label(title, systemImage: "trash")
                .font(AppFont.body.weight(.semibold))
                .foregroundStyle(AppColor.destructive)
                .frame(maxWidth: .infinity, minHeight: Spacing.minimumHitTarget)
                .padding(.vertical, Spacing.xs)
                .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        }
        .buttonStyle(ScalePressStyle())
    }
}

/// Keeps a trailing menu picker's selection on one line. An `HStack`
/// splits its width between the title and the picker, so a two-word
/// selection wraps even with room to spare; at accessibility sizes the
/// row stacks and the picker gets the full width instead.
private struct EditorMenuPicker: ViewModifier {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
        content
            .lineLimit(1)
            .fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: false)
    }
}

extension View {
    /// One-line trailing menu picker inside an `EditorLabeledRow`.
    func editorMenuPicker() -> some View {
        modifier(EditorMenuPicker())
    }

    /// The app's look for a `List` editor that needs swipe actions or
    /// drag-to-reorder, which a scroll view can't give: the page backdrop,
    /// section spacing that matches `EditorPage`, and the accent on every
    /// control. Pair each section's rows with `editorListRow()`.
    func editorListStyle() -> some View {
        self
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(AppColor.background.ignoresSafeArea())
            .listSectionSpacing(Spacing.xl)
            .environment(\.defaultMinListRowHeight, 52)
            .tint(AppColor.accentPrimary)
    }

    /// A list row on the card surface with a hairline divider, so a list
    /// editor reads as the same charcoal cards as `EditorSection`.
    func editorListRow() -> some View {
        self
            .listRowBackground(AppColor.surfaceElevated)
            .listRowSeparatorTint(AppColor.glassBorder)
    }
}
