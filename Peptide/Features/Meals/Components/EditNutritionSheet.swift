import SwiftUI

/// Lightweight macro-override sheet for the barcode review card. Lets
/// the user correct Open Food Facts data (or the portion math) before
/// logging — common when OFF has stale numbers for a specific product
/// or when the user knows they ate slightly more or less than the
/// portion picker can express.
///
/// Only the four loggable macros are editable. Name and portion stay
/// on the review card so the override stays a focused correction,
/// not a free-form meal builder.
struct EditNutritionSheet: View {
    // Number fields and unit labels hold scaling text, so their widths
    // scale with Dynamic Type instead of clipping "kcal" or "2500".
    @ScaledMetric(relativeTo: .body) private var fieldWidth: CGFloat = 100
    let productName: String
    let initial: LoggableMeal?
    let onSave: (LoggableMeal) -> Void
    let onCancel: () -> Void
    var explanation: LocalizedStringKey = "Enter what you actually ate. Reset on the review screen to restore the original values."

    @State private var calories: String = ""
    @State private var protein: String = ""
    @State private var carbs: String = ""
    @State private var fat: String = ""
    /// The fields as hydrated, so a stray swipe can't discard edits.
    @State private var openedFields: [String] = []
    @FocusState private var isEditing: Bool

    private var hasChanges: Bool { [calories, protein, carbs, fat] != openedFields }

    var body: some View {
        NavigationStack {
            EditorPage {
                Text(productName)
                    .font(AppFont.title3.weight(.semibold))
                    .foregroundStyle(AppColor.textPrimary)
                    .lineLimit(3)
                    .padding(.horizontal, Spacing.xs)
                    .accessibilityAddTraits(.isHeader)

                VStack(alignment: .leading, spacing: Spacing.sm) {
                    EditorSection("Macros", footer: Text(explanation)) {
                        macroField(title: "Calories", unit: "kcal", step: 10, text: $calories)
                        macroField(title: "Protein",  unit: "g",    step: 1,  text: $protein)
                        macroField(title: "Carbs",    unit: "g",    step: 1,  text: $carbs)
                        macroField(title: "Fat",      unit: "g",    step: 1,  text: $fat)
                    }
                    if !isValid {
                        EditorFootnote(text: Text("Enter whole numbers from 0 to 100,000 in every field."),
                                       tint: AppColor.warning)
                    } else if macrosDisagree {
                        EditorFootnote(text: Text("Protein, carbs and fat add up to \(macroCalories) kcal. Check the numbers before saving."),
                                       tint: AppColor.warning)
                    }
                }
                .appAnimation(AppAnimation.quick, value: isValid)
                .appAnimation(AppAnimation.quick, value: macrosDisagree)
            }
            .navigationTitle("Edit nutrition")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    DiscardChangesCancelButton(hasChanges: hasChanges, onCancel: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .fontWeight(.semibold)
                        .disabled(!isValid)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { isEditing = false }
                }
            }
        }
        .interactiveDismissDisabled(hasChanges)
        .onAppear(perform: hydrate)
    }

    private func macroField(title: LocalizedStringKey, unit: String, step: Double, text: Binding<String>) -> some View {
        EditorLabeledRow(title) {
            EditorStepperField(text: text, unit: unit, step: step, label: Text(title)) {
                TextField("0", text: text)
                    .focused($isEditing)
                    .accessibilityLabel(Text(title))
                    .keyboardType(.numberPad)
                    .frame(minWidth: fieldWidth * 0.5)
            }
        }
    }

    /// A product without nutrition data arrives as all zeros; blank
    /// fields ask for the label's values instead of offering "0 kcal".
    private func hydrate() {
        let known = initial.flatMap { meal -> LoggableMeal? in
            let isEmpty = meal.calories == 0 && meal.proteinG == 0 && meal.carbsG == 0 && meal.fatG == 0
            return isEmpty ? nil : meal
        }
        calories = known.map { String($0.calories) } ?? ""
        protein  = known.map { String($0.proteinG) } ?? ""
        carbs    = known.map { String($0.carbsG) } ?? ""
        fat      = known.map { String($0.fatG) } ?? ""
        openedFields = [calories, protein, carbs, fat]
    }

    private var isValid: Bool {
        [calories, protein, carbs, fat].allSatisfy { MacroInput.parse($0) != nil }
    }

    /// Calories implied by the macros (4 / 4 / 9 kcal per gram).
    private var macroCalories: Int {
        4 * (MacroInput.parse(protein) ?? 0) + 4 * (MacroInput.parse(carbs) ?? 0) + 9 * (MacroInput.parse(fat) ?? 0)
    }

    /// A soft check, not a gate: labels round and fibre/alcohol skew the
    /// sum, so only a gap over 15% is worth pointing out.
    private var macrosDisagree: Bool {
        guard let kcal = MacroInput.parse(calories), kcal > 0 else { return false }
        return Double(abs(kcal - macroCalories)) > Double(kcal) * 0.15
    }

    private func save() {
        guard isValid else { return }
        guard
            let kcal = MacroInput.parse(calories),
            let p = MacroInput.parse(protein),
            let c = MacroInput.parse(carbs),
            let f = MacroInput.parse(fat)
        else { return }
        onSave(Self.corrected(initial, calories: kcal, proteinG: p, carbsG: c, fatG: f))
    }

    /// The typed macros, rescaled onto a single component's per-100 g
    /// values. Only the four typed values change: fibre, sugar and
    /// micronutrients the product already carried are kept.
    nonisolated static func corrected(
        _ initial: LoggableMeal?, calories kcal: Int, proteinG p: Int, carbsG c: Int, fatG f: Int
    ) -> LoggableMeal {
        var result = LoggableMeal(calories: kcal, proteinG: p, carbsG: c, fatG: f)
        if var component = initial?.components?.first, initial?.components?.count == 1,
           component.grams.isFinite, component.grams > 0 {
            let previous = component.per100g
            component.per100g = .init(calories: Double(kcal) / component.grams * 100,
                                     proteinG: Double(p) / component.grams * 100,
                                     carbsG: Double(c) / component.grams * 100,
                                     fatG: Double(f) / component.grams * 100,
                                     fiberG: previous.fiberG, sugarsG: previous.sugarsG,
                                     micros: previous.micros)
            result.components = [component]
        }
        return result
    }
}
