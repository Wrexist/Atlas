import SwiftUI

/// Per-meal log shown under the macro rings on the Lifestyle tab.
/// Renders the day's `MealEntry` rows grouped under Breakfast, Lunch,
/// Dinner and Snack, each with its calorie subtotal, in the order eaten.
/// Tap a row to edit it; long-press for Edit, Log again and Delete.
/// An empty meal slot offers the meal usually logged there with one tap,
/// else the previous day's; each meal's menu (and the header's, for the
/// whole day) can copy from any other day.
///
/// Fills the visibility gap the auto-close success screens leave —
/// once those dismiss, users had no way to see (or fix) what got
/// logged. This card is the canonical "what did I eat today" surface.
struct TodaysMealsCard: View {
    let entries: [MealEntry]
    /// Name of the day being shown when it isn't today ("Yesterday",
    /// "Mon, Sep 21"); nil for today. VoiceOver reads it with the heading.
    var dayTitle: String? = nil
    let onEdit: (MealEntry) -> Void
    let onLogAgain: (MealEntry) -> Void
    let onDelete: (UUID) -> Void
    /// Meals logged on the day before the viewed one. Each of them that
    /// this day lacks offers a one-tap copy.
    var previousDayCategories: Set<MealCategory> = []
    /// Mid-sentence name of that previous day: "yesterday", "Mon, Sep 21".
    var previousDayName: String = ""
    /// Copies one meal (or the whole day when nil) from the previous day.
    var onCopyFromPreviousDay: (MealCategory?) -> Void = { _ in }
    /// Opens the day picker to copy one meal (or the whole day when nil).
    var onCopyFromAnotherDay: (MealCategory?) -> Void = { _ in }
    /// The meal usually logged in each slot this day lacks. It replaces
    /// the previous day's copy offer in that slot.
    var usual: [MealCategory: Usual] = [:]
    var onLogUsual: (MealCategory) -> Void = { _ in }
    /// Last night's meals while a night shift still counts them toward
    /// today's rings, shown above today's under their own heading. The
    /// same rows; the slot offers stay with today's.
    var carriedOver: [MealEntry] = []

    /// A slot's usual meal, as the offer names it.
    struct Usual: Equatable {
        let names: String
        let calories: Int
    }

    var body: some View {
        // The default card inset, like every other card on the tab.
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.md) {
                header
                if !carriedOver.isEmpty {
                    carriedOverRows
                    dayHeading("Today")
                }
                if entries.isEmpty {
                    emptyState
                        .transition(.opacity)
                }
                if !entries.isEmpty || !previousDayCategories.isEmpty || !usual.isEmpty {
                    rows
                }
            }
            // The first log replaces the empty note with a fade instead
            // of a cut; the rows animate their own inserts.
            .appAnimation(AppAnimation.springSnappy, value: entries.isEmpty)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("meals-diary")
    }

    /// The day switcher above already names the day and the page is
    /// titled Meals, so the card names what it is: the day's diary.
    private var header: some View {
        HomeSectionHeader(
            title: "Diary",
            marked: true,
            headingValue: Text(verbatim: accessibilityValue)
        ) {
            copyMenu(for: nil)
        }
    }

    /// "Yesterday, 3 entries": the day lives in the switcher above, so
    /// VoiceOver hears it with the heading.
    private var accessibilityValue: String {
        let count = AttributedString(localized: "^[\(entries.count) entry](inflect: true)")
        return "\(dayTitle ?? String(localized: "Today")), \(String(count.characters))"
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(spacing: Spacing.sm) {
                Image(systemName: "fork.knife.circle")
                    .font(AppFont.scaled(24, weight: .light))
                    .foregroundStyle(AppColor.textSecondary)
                Text("Log a meal to see it here. Tap any entry afterwards to edit or remove it.")
                    .font(AppFont.footnote)
                    .foregroundStyle(AppColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            if !previousDayCategories.isEmpty {
                Button {
                    onCopyFromPreviousDay(nil)
                } label: {
                    Label(String(localized: "Copy all meals from \(previousDayName)"), systemImage: "doc.on.doc")
                        .font(AppFont.scaled(13, weight: .semibold))
                        .foregroundStyle(AppColor.accentPrimary)
                        .minimumHitArea()
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// Logged meals in breakfast-to-snack order, with the usual meal
    /// offered in each empty slot that has one, else a copy offer in the
    /// slot of each meal the previous day had and this day lacks.
    private var rows: some View {
        let sections = MealDiarySection.sections(of: entries)
        return VStack(alignment: .leading, spacing: Spacing.md) {
            ForEach(MealCategory.allCases, id: \.self) { category in
                if let section = sections.first(where: { $0.category == category }) {
                    loggedSection(section)
                } else if let meal = usual[category] {
                    usualSuggestion(category, meal: meal)
                        .transition(.opacity)
                } else if previousDayCategories.contains(category) {
                    copySuggestion(category)
                        .transition(.opacity)
                }
            }
        }
        .appAnimation(AppAnimation.springSnappy, value: entries.map(\.id))
    }

    private var carriedOverRows: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            dayHeading("Yesterday")
            ForEach(MealDiarySection.sections(of: carriedOver)) { section in
                loggedSection(section)
            }
        }
    }

    private func dayHeading(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(AppFont.scaled(11, weight: .semibold))
            .foregroundStyle(AppColor.textSecondary)
            .accessibilityAddTraits(.isHeader)
            .padding(.horizontal, Spacing.sm)
    }

    private func loggedSection(_ section: MealDiarySection) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            sectionHeader(section)
            ForEach(section.entries) { entry in
                MealEntryRow(entry: entry) {
                    onEdit(entry)
                } onLogAgain: {
                    onLogAgain(entry)
                } onDelete: {
                    onDelete(entry.id)
                }
                .transition(.asymmetric(
                    insertion: .move(edge: .top).combined(with: .opacity),
                    removal: .opacity.combined(with: .scale(scale: 0.95))
                ))
            }
        }
        .transition(.opacity)
    }

    /// Names the meal and, when it has more than one entry, what it
    /// added up to — a one-item meal's row already shows that number.
    /// The total shares the rows' trailing edge; the meal's copy options
    /// sit in a long-press menu, beside the card header's menu for the
    /// whole day, rather than as one more ellipsis per meal.
    private func sectionHeader(_ section: MealDiarySection) -> some View {
        HStack(spacing: Spacing.xs) {
            categoryLabel(section.category)
            Spacer(minLength: 0)
            if section.entries.count > 1 {
                Text("\(section.calories) kcal")
                    .font(AppFont.scaled(11, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(AppColor.textSecondary)
                    .fixedSize()
                    .contentTransition(.numericText())
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        // In line with the row content below, which sits `Spacing.sm`
        // inside each row's wash.
        .padding(.horizontal, Spacing.sm)
        .contentShape(Rectangle())
        .contextMenu { copyMenuItems(for: section.category) }
    }

    /// An empty meal slot the previous day filled: one tap copies it.
    private func copySuggestion(_ category: MealCategory) -> some View {
        HStack(spacing: Spacing.xs) {
            // The meal name keeps its width; the longer copy action wraps
            // between words instead of breaking "Mellanmål" mid-word.
            categoryLabel(category)
                .accessibilityElement(children: .combine)
                .layoutPriority(1)
            Spacer(minLength: 0)
            Button {
                onCopyFromPreviousDay(category)
            } label: {
                Label(String(localized: "Copy from \(previousDayName)"), systemImage: "doc.on.doc")
                    .font(AppFont.scaled(11, weight: .semibold))
                    .foregroundStyle(AppColor.accentPrimary)
                    .multilineTextAlignment(.trailing)
                    .minimumHitArea()
            }
            .buttonStyle(.plain)
            copyMenu(for: category)
        }
        .padding(.horizontal, Spacing.sm)
    }

    /// An empty meal slot with a usual meal: one tap logs it.
    private func usualSuggestion(_ category: MealCategory, meal: Usual) -> some View {
        HStack(spacing: Spacing.xs) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                categoryLabel(category)
                Text("\(meal.names) · \(meal.calories) kcal")
                    .font(AppFont.footnote)
                    .foregroundStyle(AppColor.textSecondary)
                    .lineLimit(2)
            }
            .accessibilityElement(children: .combine)
            .layoutPriority(1)
            Spacer(minLength: 0)
            Button {
                onLogUsual(category)
            } label: {
                Label(String(localized: "Log usual", comment: "Diary button: logs the meal the user usually has in this slot"), systemImage: "arrow.uturn.backward")
                    .font(AppFont.scaled(11, weight: .semibold))
                    .foregroundStyle(AppColor.accentPrimary)
                    .multilineTextAlignment(.trailing)
                    .minimumHitArea()
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Log your usual \(category.displayName.localizedLowercase)", comment: "VoiceOver label for the diary's Log usual button. The value is the meal slot, e.g. lunch."))
            copyMenu(for: category)
        }
        .padding(.horizontal, Spacing.sm)
    }

    private func categoryLabel(_ category: MealCategory) -> some View {
        HStack(spacing: Spacing.xs) {
            // Quiet ink, not four meal hues: the name already says which
            // meal it is, and the diary keeps to one accent.
            Image(systemName: category.icon)
                .font(AppFont.scaled(11, weight: .semibold))
                .foregroundStyle(AppColor.textSecondary)
                .accessibilityHidden(true)
            Text(category.displayName)
                .font(AppFont.scaled(13, weight: .semibold))
                .foregroundStyle(AppColor.textPrimary)
        }
    }

    /// Copy options for one meal, or for the whole day when `category`
    /// is nil.
    private func copyMenu(for category: MealCategory?) -> some View {
        Menu {
            copyMenuItems(for: category)
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(AppFont.scaled(13, weight: .semibold))
                .foregroundStyle(AppColor.textSecondary)
                .minimumHitArea()
        }
        .accessibilityLabel(category.map { String(localized: "Copy options for \($0.displayName)") } ?? String(localized: "Copy meals"))
    }

    /// A whole-day copy onto a day with meals fills only the missing ones,
    /// and says so.
    private func copyFromPreviousDayTitle(for category: MealCategory?) -> String {
        if category != nil { return String(localized: "Copy from \(previousDayName)") }
        if entries.isEmpty { return String(localized: "Copy all meals from \(previousDayName)") }
        return String(localized: "Copy missing meals from \(previousDayName)")
    }

    @ViewBuilder
    private func copyMenuItems(for category: MealCategory?) -> some View {
        let missing = previousDayCategories.subtracting(entries.map(\.category))
        if category.map({ previousDayCategories.contains($0) }) ?? !missing.isEmpty {
            Button {
                onCopyFromPreviousDay(category)
            } label: {
                Label(copyFromPreviousDayTitle(for: category), systemImage: "doc.on.doc")
            }
        }
        Button {
            onCopyFromAnotherDay(category)
        } label: {
            Label("Copy from another day…", systemImage: "calendar")
        }
    }
}

/// One meal of the day in the diary: its category and the entries
/// logged under it.
struct MealDiarySection: Identifiable {
    let category: MealCategory
    let entries: [MealEntry]

    var id: MealCategory { category }
    var calories: Int { entries.reduce(0) { $0 + $1.calories } }

    /// Breakfast through snack, each meal's entries oldest first, with
    /// meals that have nothing logged left out.
    static func sections(of entries: [MealEntry]) -> [MealDiarySection] {
        MealCategory.allCases.compactMap { category in
            let logged = entries
                .filter { $0.category == category }
                .sorted { $0.date < $1.date }
            return logged.isEmpty ? nil : MealDiarySection(category: category, entries: logged)
        }
    }
}

/// Single-row read-out for a `MealEntry`. Compact enough for the
/// stack on the Lifestyle tab without becoming a separate detail
/// screen. Long-press surfaces Edit, Log again and Delete.
struct MealEntryRow: View {
    let entry: MealEntry
    let onTap: () -> Void
    let onLogAgain: () -> Void
    let onDelete: () -> Void

    @Environment(DataStore.self) private var dataStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var tileSize: CGFloat = 44

    /// At accessibility sizes the picture, the name and the calories each
    /// get the full width instead of squeezing the name to one letter.
    private var isStacked: Bool { dynamicTypeSize.isAccessibilitySize }

    var body: some View {
        Button(action: onTap) {
            AnyLayout(isStacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.sm))
                                : AnyLayout(HStackLayout(spacing: Spacing.md))) {
                FoodThumbnail(
                    name: entry.name,
                    imageURL: entry.pictureURL(in: dataStore.profile.customFoods),
                    barcode: entry.productBarcode,
                    entryID: entry.id,
                    size: tileSize
                )
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    titleRow
                    metaLine
                    // At large Dynamic Type sizes three read-outs overflow
                    // one line; stack them rather than truncating the grams.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: Spacing.md) { macroChips }
                        VStack(alignment: .leading, spacing: Spacing.xs) { macroChips }
                    }
                }
            }
            .padding(.vertical, Spacing.sm)
            .padding(.horizontal, Spacing.sm)
            .background {
                RoundedRectangle(cornerRadius: Spacing.smallCornerRadius, style: .continuous)
                    .fill(AppColor.surfaceSecondary.opacity(0.35))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.98))
        .contextMenu {
            // `.swipeActions` is list-only; a context menu works in
            // any container and matches the long-press pattern users
            // already know from elsewhere in the app (My Foods rows
            // in the food library use the same affordance).
            Button {
                onTap()
            } label: {
                Label("Edit", systemImage: "pencil")
            }
            Button(action: onLogAgain) {
                Label("Log again", systemImage: "arrow.clockwise")
            }
            Button(role: .destructive, action: onDelete) {
                Label("Delete", systemImage: "trash")
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.accessibilityLabel(for: entry))
        .accessibilityHint("Opens the entry to edit or delete it.")
        .accessibilityAction(named: Text("Log again"), onLogAgain)
        .accessibilityAction(named: Text("Delete"), onDelete)
    }

    /// The name and the calories. Plain stacks rather than an `AnyLayout`
    /// with a Spacer: that measured a two-line name as one line, so the
    /// row came out short and its macros spilled over the next row.
    @ViewBuilder
    private var titleRow: some View {
        if isStacked {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                nameText
                caloriesText
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                nameText
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                caloriesText
            }
        }
    }

    private var nameText: some View {
        Text(entry.name)
            .font(AppFont.scaled(13, weight: .semibold))
            .foregroundStyle(AppColor.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var caloriesText: some View {
        Text("\(entry.calories) kcal")
            .font(AppFont.scaled(13, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(AppColor.textPrimary)
            .fixedSize()
    }

    /// How much and when, after how it was logged: "3 pcs · 180 g · 12:19".
    /// The section header names the meal.
    private var metaLine: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Spacing.xs) { metaItems(inline: true) }
            VStack(alignment: .leading, spacing: Spacing.xxs) { metaItems(inline: false) }
        }
    }

    /// The source glyph, the amount and the time; the dot between the
    /// amount and the time only when they share a line.
    @ViewBuilder
    private func metaItems(inline: Bool) -> some View {
        Image(systemName: entry.source.icon)
            .font(AppFont.caption2)
            .foregroundStyle(AppColor.textTertiary)
        if let portion = MealPortionEngine.portion(of: entry) {
            Text(MealPortionEngine.text(for: portion))
                .font(AppFont.scaled(11, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(AppColor.textSecondary)
            if inline {
                Text(verbatim: "·")
                    .font(AppFont.scaled(11))
                    .foregroundStyle(AppColor.textTertiary)
            }
        }
        Text(entry.date, format: .dateTime.hour().minute())
            .font(AppFont.scaled(11))
            .monospacedDigit()
            .foregroundStyle(AppColor.textSecondary)
    }

    /// Plain read-outs, not pills: three tinted capsules per row made a
    /// long day a wall of colour. The glyph alone carries the macro's hue.
    @ViewBuilder
    private var macroChips: some View {
        MacroChip.protein(entry.proteinG, style: .plain)
        MacroChip.carbs(entry.carbsG, style: .plain)
        MacroChip.fat(entry.fatG, style: .plain)
    }

    private static func accessibilityLabel(for entry: MealEntry) -> String {
        let time = entry.date.formatted(date: .omitted, time: .shortened)
        let base = String(
            localized: "\(entry.name), \(entry.category.displayName) at \(time), \(entry.calories) kilocalories, \(entry.proteinG) grams protein, \(entry.carbsG) grams carbohydrate, \(entry.fatG) grams fat",
            comment: "VoiceOver readout for one meal entry in Today's meals list."
        )
        guard let portion = MealPortionEngine.portion(of: entry) else { return base }
        return "\(MealPortionEngine.text(for: portion)), \(base)"
    }
}
