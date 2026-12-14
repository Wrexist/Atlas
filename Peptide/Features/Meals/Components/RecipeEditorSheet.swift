import SwiftUI

/// Create-or-edit a `Recipe`. Top section is name + optional note;
/// the bulk of the screen is the components list — each row is one
/// custom food + portion override + delete button. A "+ Add
/// ingredient" CTA opens an inline picker over the user's
/// `customFoods`.
///
/// The composite-macros card at the top updates live as components
/// change so the user sees what their composed meal will log as.
/// Components rendered in insertion order (the user's mental
/// model: "I added oats first, then banana") rather than
/// alphabetically.
struct RecipeEditorSheet: View {
    let initial: Recipe
    let availableCustomFoods: [CustomFood]
    let onSave: (Recipe) -> Void
    let onDelete: ((UUID) -> Void)?
    let onCancel: () -> Void

    @State private var name: String = ""
    @State private var note: String = ""
    @State private var components: [Recipe.Component] = []
    @State private var pickingFoodForAdd: Bool = false
    @State private var editingComponent: Recipe.Component?
    @State private var showDeleteConfirm: Bool = false

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSave: Bool {
        !trimmedName.isEmpty && !components.isEmpty
    }

    private var isEditing: Bool { onDelete != nil }

    private var hasChanges: Bool {
        name != initial.name || note != (initial.note ?? "") || components != initial.components
    }

    var body: some View {
        NavigationStack {
            EditorPage {
                identitySection
                macrosPreview
                componentsSection
                if isEditing {
                    EditorDeleteButton("Delete recipe") { showDeleteConfirm = true }
                }
            }
            .navigationTitle(isEditing ? "Edit recipe" : "New recipe")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    DiscardChangesCancelButton(hasChanges: hasChanges, onCancel: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: commit)
                        .fontWeight(.semibold)
                        .disabled(!canSave)
                }
            }
            .sheet(isPresented: $pickingFoodForAdd) {
                RecipeFoodPickerSheet(
                    foods: availableCustomFoods,
                    onPick: { food in
                        appendComponent(from: food)
                        pickingFoodForAdd = false
                    },
                    onCancel: { pickingFoodForAdd = false }
                )
            }
            .sheet(item: $editingComponent) { component in
                RecipeComponentEditorSheet(
                    initial: component,
                    onSave: { updated in
                        if let idx = components.firstIndex(where: { $0.id == updated.id }) {
                            components[idx] = updated
                        }
                        editingComponent = nil
                    },
                    onDelete: { id in
                        components.removeAll { $0.id == id }
                        editingComponent = nil
                    },
                    onCancel: { editingComponent = nil }
                )
            }
            .confirmationDialog(
                "Delete this recipe?",
                isPresented: $showDeleteConfirm,
                titleVisibility: .visible
            ) {
                Button("Delete", role: .destructive) {
                    onDelete?(initial.id)
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Past meal logs aren't affected — only the recipe disappears from your library.")
            }
        }
        .interactiveDismissDisabled(hasChanges)
        .onAppear { hydrate() }
    }

    private func hydrate() {
        name = initial.name
        note = initial.note ?? ""
        components = initial.components
    }

    private var identitySection: some View {
        EditorSection {
            TextField("Recipe name (e.g. Morning bowl)", text: $name)
                .font(AppFont.headline)
                .textInputAutocapitalization(.words)
                .foregroundStyle(AppColor.textPrimary)
            TextField("Optional note", text: $note, axis: .vertical)
                .lineLimit(1...3)
                .font(AppFont.body)
                .foregroundStyle(AppColor.textSecondary)
        }
    }

    private var macrosPreview: some View {
        let review = RecipeDataLogic.review(for: livePreview, customFoods: availableCustomFoods)
        let totals = review.totals ?? RecipeDataLogic.totals(for: livePreview, customFoods: availableCustomFoods)
        // An empty new recipe has nothing to fix yet, so it isn't partial.
        let isPartial = !components.isEmpty && review.totals == nil
        return GlassCard(tinted: true, padding: Spacing.md) {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Text(isPartial ? "Partial" : "Logs as")
                    .font(AppFont.eyebrow)
                    .tracking(0.8)
                    .textCase(.uppercase)
                    .foregroundStyle(AppColor.accentLight)
                if isPartial {
                    Text("Fix missing foods or portions before logging.")
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textSecondary)
                }
                HStack(spacing: Spacing.lg) {
                    macroPill(value: "\(totals.calories)", label: "kcal", tint: AppColor.accentLight)
                    macroPill(value: "\(totals.proteinG) g", label: "protein", tint: AppColor.macroProtein)
                    macroPill(value: "\(totals.carbsG) g", label: "carbs", tint: AppColor.macroCarbs)
                    macroPill(value: "\(totals.fatG) g", label: "fat", tint: AppColor.macroFat)
                }
            }
        }
    }

    private func macroPill(value: String, label: LocalizedStringKey, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value)
                .font(AppFont.scaled(16, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(AppColor.textPrimary)
                .contentTransition(.numericText())
            Text(label)
                .font(AppFont.scaled(11, weight: .semibold))
                .foregroundStyle(tint)
                .textCase(.uppercase)
                .tracking(0.4)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    private var livePreview: Recipe {
        Recipe(id: initial.id, name: trimmedName, note: note.isEmpty ? nil : note, components: components)
    }

    private var componentsSection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack {
                EditorSectionHeader(title: Text("Ingredients (\(components.count))"))
                    .contentTransition(.numericText())
                Spacer()
                Button {
                    Haptics.selection()
                    pickingFoodForAdd = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(AppFont.scaled(11, weight: .bold))
                        Text("Add")
                            .font(AppFont.scaled(11, weight: .semibold))
                    }
                    .foregroundStyle(AppColor.accentInkOnWash)
                    .padding(.horizontal, Spacing.sm)
                    .padding(.vertical, 6)
                    .background {
                        Capsule().fill(AppColor.accentPrimary.opacity(0.15))
                    }
                    .minimumHitArea()
                }
                .buttonStyle(.plain)
            }

            EditorSection {
                if components.isEmpty {
                    Text("Tap Add to drop in your first ingredient.")
                        .font(AppFont.footnote)
                        .foregroundStyle(AppColor.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                } else {
                    let unresolved = Set(RecipeDataLogic.review(for: livePreview, customFoods: availableCustomFoods)
                        .unresolved.map(\.id))
                    ForEach(components) { component in
                        componentRow(component, isUnresolved: unresolved.contains(component.id))
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
            }
        }
        .appAnimation(AppAnimation.quick, value: components)
    }

    private func componentRow(_ component: Recipe.Component, isUnresolved: Bool) -> some View {
        // The live name follows renames; the cached one survives a deleted food.
        let food = availableCustomFoods.first { $0.foodID == component.foodID }
        return Button {
            editingComponent = component
        } label: {
            HStack(spacing: Spacing.sm) {
                Image(systemName: "fork.knife")
                    .font(AppFont.scaled(13, weight: .semibold))
                    .foregroundStyle(AppColor.textSecondary)
                    .frame(minWidth: AppFont.scaledValue(22))
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(food?.name ?? component.cachedName)
                        .font(AppFont.body.weight(.semibold))
                        .foregroundStyle(AppColor.textPrimary)
                        .lineLimit(1)
                    if isUnresolved {
                        Label(food == nil ? "Missing food" : "Invalid portion", systemImage: "exclamationmark.triangle.fill")
                            .font(AppFont.scaled(11, weight: .semibold))
                            .foregroundStyle(AppColor.warning)
                    } else {
                        Text(portionDescription(component.portion))
                            .font(AppFont.footnote)
                            .foregroundStyle(AppColor.textSecondary)
                            .monospacedDigit()
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(AppFont.scaled(11))
                    .foregroundStyle(AppColor.textTertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(role: .destructive) {
                components.removeAll { $0.id == component.id }
            } label: {
                Label("Remove ingredient", systemImage: "trash")
            }
        }
    }

    private func portionDescription(_ portion: ScannedProduct.Portion) -> String {
        switch portion {
        case .grams(let g):    return "\(Int(g.rounded())) g"
        case .servings(let s):
            return s == 1 ? String(localized: "1 serving")
                : String(localized: "\(s.formatted(.number.precision(.fractionLength(0...1)))) servings")
        case .wholePackage:    return String(localized: "Whole package")
        case .packages(let n):
            return String(localized: "\(n.formatted(.number.precision(.fractionLength(0...2)))) packages")
        }
    }

    private func appendComponent(from food: CustomFood) {
        let portion = food.toScannedProduct().defaultPortion
        components.append(Recipe.Component(
            foodID: food.foodID,
            cachedName: food.name,
            portion: portion
        ))
    }

    private func commit() {
        Haptics.success()
        let saved = Recipe(
            id: initial.id,
            name: trimmedName,
            note: note.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            components: components,
            updatedAt: Date()
        )
        onSave(saved)
    }
}

/// Inner sheet — picks a custom food to add to a recipe. Uses the
/// same custom-food list the food library exposes; OFF favorites
/// intentionally excluded so a recipe stays composed of foods the
/// user explicitly defined (predictable macros that don't shift if
/// the OFF cache evicts an entry).
struct RecipeFoodPickerSheet: View {
    let foods: [CustomFood]
    let onPick: (CustomFood) -> Void
    let onCancel: () -> Void

    @Environment(DataStore.self) private var dataStore
    @State private var creatingFood: CustomFood?

    var body: some View {
        NavigationStack {
            Group {
                if foods.isEmpty {
                    EmptyStateView(
                        icon: "person.crop.rectangle.stack",
                        title: "No custom foods yet",
                        message: "Recipes are built from your custom foods. Create one and it's added here.",
                        action: .init(title: "Create custom food", icon: "plus") { creatingFood = .blank }
                    )
                } else {
                    EditorPage {
                        EditorSection {
                            ForEach(foods) { food in
                                foodRow(food)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppColor.background.ignoresSafeArea())
            .navigationTitle("Add ingredient")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
            }
            .sheet(item: $creatingFood) { food in
                CustomFoodEditorSheet(
                    initial: food,
                    onSave: { saved in
                        dataStore.saveCustomFood(saved)
                        creatingFood = nil
                        onPick(saved)
                    },
                    onCancel: { creatingFood = nil },
                    onDelete: nil
                )
            }
        }
    }

    private func foodRow(_ food: CustomFood) -> some View {
        Button {
            Haptics.selection()
            onPick(food)
        } label: {
            HStack(spacing: Spacing.md) {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(food.name)
                        .font(AppFont.body)
                        .foregroundStyle(AppColor.textPrimary)
                    Text("\(Int(food.per100g.calories.rounded())) kcal / 100 g")
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textSecondary)
                        .monospacedDigit()
                }
                Spacer(minLength: Spacing.sm)
                Image(systemName: "plus.circle.fill")
                    .font(AppFont.scaled(20))
                    .foregroundStyle(AppColor.accentPrimary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(ScalePressStyle())
    }
}

/// Quick-edit sheet for a single recipe component — change the
/// portion override or remove it from the recipe entirely.
struct RecipeComponentEditorSheet: View {
    let initial: Recipe.Component
    let onSave: (Recipe.Component) -> Void
    let onDelete: (UUID) -> Void
    let onCancel: () -> Void

    @State private var portion: ScannedProduct.Portion = .grams(100)
    /// The typed weight, read on Save: a value-bound field only commits on
    /// Return or focus loss, which the number pad and Save never give.
    @State private var gramsText = ""
    @FocusState private var gramsFocused: Bool
    @Environment(\.locale) private var locale

    private var typedGrams: Double? { FoodPortionInput.grams(gramsText) }

    /// What Save stores; nil while the typed weight is out of range.
    private var savedPortion: ScannedProduct.Portion? {
        guard case .grams = portion else { return portion }
        return typedGrams.map { .grams($0) }
    }

    var body: some View {
        NavigationStack {
            EditorPage {
                EditorSection(verbatimTitle: Text(initial.cachedName), footer: gramsFooter) {
                    portionRow
                }
                EditorDeleteButton("Remove from recipe") {
                    onDelete(initial.id)
                }
            }
            .navigationTitle("Ingredient")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let savedPortion else { return }
                        var updated = initial
                        updated.portion = savedPortion
                        onSave(updated)
                    }
                    .fontWeight(.semibold)
                    .disabled(savedPortion == nil)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { gramsFocused = false }
                }
            }
        }
        .onAppear {
            portion = initial.portion
            if case .grams(let grams) = initial.portion { gramsText = Self.text(grams: grams) }
        }
    }

    private var gramsFooter: Text? {
        guard case .grams = portion else { return nil }
        return Text(verbatim: "\(FoodPortionInput.gramsRange.lowerBound.formatted())–\(FoodPortionInput.gramsRange.upperBound.formatted()) g")
    }

    @ViewBuilder
    private var portionRow: some View {
        switch portion {
        case .grams:
            EditorLabeledRow("Grams") {
                // Type an exact weight; the buttons are for nudging it.
                EditorStepperField(
                    text: $gramsText,
                    unit: "g",
                    step: 5,
                    range: FoodPortionInput.gramsRange,
                    label: Text("Grams")
                ) {
                    TextField("Grams", text: $gramsText)
                        .keyboardType(.numberPad)
                        .focused($gramsFocused)
                        .accessibilityLabel("Grams")
                }
            }
        case .servings(let s):
            EditorLabeledRow("Servings") {
                EditorStepperField(
                    text: servingsText(s),
                    step: 0.5,
                    range: 0.5...10,
                    fractionDigits: 1,
                    label: Text("Servings")
                ) {
                    Text(s.formatted(.number.precision(.fractionLength(0...1))))
                        .contentTransition(.numericText())
                }
            }
        case .wholePackage:
            Text("Whole package")
                .font(AppFont.body)
                .foregroundStyle(AppColor.textPrimary)
        case .packages(let n):
            Text("\(n.formatted(.number.precision(.fractionLength(0...2)))) packages")
                .font(AppFont.body)
                .foregroundStyle(AppColor.textPrimary)
        }
    }

    /// The serving count as text for the stepper, written back as a
    /// serving portion.
    private func servingsText(_ servings: Double) -> Binding<String> {
        Binding(
            get: { servings.formatted(.number.precision(.fractionLength(0...1)).grouping(.never).locale(locale)) },
            set: { text in
                if let value = EditorNumber.parse(text, locale: locale) { portion = .servings(value) }
            }
        )
    }

    private static func text(grams: Double) -> String {
        grams.formatted(.number.precision(.fractionLength(0)).grouping(.never))
    }
}
