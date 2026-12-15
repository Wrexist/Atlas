import SwiftUI

/// The Meals tab's recipe row: the user's hearted recipes, each one tap
/// from the diary day being viewed. Until something is hearted it shows recipes for
/// the meal of the hour, with a hint on how to save one.
struct MealsRecipeShelf: View {
    /// The diary day being viewed; recipes log onto it.
    var logDay = Date()

    @Environment(DataStore.self) private var dataStore
    /// What the toast's Undo takes back: one state, so a log and an
    /// un-heart can't each think the toast is theirs.
    @State private var undoable: Undoable?
    @State private var toastMessage: LocalizedStringResource = ""
    @State private var isToastShowing = false
    @State private var toastID = 0

    private var favorites: [LibraryRecipe] {
        let ids = dataStore.profile.favoriteRecipeIDs
        return RecipeLibraryEngine.bundled.filter { ids.contains($0.id) }
    }

    private var forNow: [LibraryRecipe] {
        let slot = MealCategory.auto(for: Date())
        return Array(RecipeLibraryEngine.bundled.filter { $0.category == slot }.prefix(8))
    }

    var body: some View {
        let favorites = self.favorites
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HomeSectionHeader(
                title: favorites.isEmpty ? "Picked for now" : "Your favorites",
                marked: true
            ) {
                NavigationLink {
                    RecipeLibraryView(logDay: logDay)
                } label: {
                    Text("See all")
                        .font(AppFont.subheadline.weight(.semibold))
                        .foregroundStyle(AppColor.accentPrimary)
                        .minimumHitArea()
                }
            }
            if favorites.isEmpty {
                Label("Tap the heart to save a recipe to your favorites.", systemImage: "heart")
                    .font(AppFont.footnote)
                    .foregroundStyle(AppColor.textSecondary)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: Spacing.md) {
                    ForEach(favorites.isEmpty ? forNow : favorites) { recipe in
                        RecipeShelfCard(
                            recipe: recipe,
                            logDay: logDay,
                            onLogged: { showUndo(.logged($0, fridgeBefore: $1)) },
                            onUnfavorited: { showUndo(.unfavorited(recipe)) }
                        )
                    }
                }
                .scrollTargetLayout()
            }
            // Full-bleed: cards run to the screen edge instead of being
            // cut at the content padding.
            .padding(.horizontal, -Spacing.screenPadding)
            .contentMargins(.horizontal, Spacing.screenPadding, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollClipDisabled()
        }
        .appAnimation(AppAnimation.springSnappy, value: favorites.map(\.id))
        .overlay(alignment: .top) {
            SyncToast(
                isShowing: $isToastShowing,
                message: toastMessage,
                autoDismissAfter: AppAnimation.logSuccessAutoCloseDelay,
                action: .init(label: "Undo", perform: undo),
                presentationID: toastID
            )
        }
    }

    private enum Undoable {
        /// With the fridge rows as they were before the serving came out.
        case logged(MealEntry, fridgeBefore: [FridgeItem])
        case unfavorited(LibraryRecipe)
    }

    /// The plus and the heart sit in corners of a scrolling card, so a
    /// stray tap gets an Undo rather than a meal to hunt down in the diary
    /// or a favourite to find again in the library.
    private func showUndo(_ action: Undoable) {
        undoable = action
        switch action {
        case .logged(let entry, let fridgeBefore):
            toastMessage = RecipeLibraryEngine.loggedMessage(entry, takenFromFridge: fridgeBefore.count)
        case .unfavorited:
            toastMessage = "Removed from favorites"
        }
        toastID += 1
        AppAnimation.with(AppAnimation.toast) { isToastShowing = true }
    }

    private func undo() {
        guard let undoable else { return }
        self.undoable = nil
        switch undoable {
        case .logged(let entry, let fridgeBefore):
            AppAnimation.with(AppAnimation.springSnappy) { dataStore.unlogMealEntry(id: entry.id) }
            FridgeStore.shared.putBack(fridgeBefore)
        case .unfavorited(let recipe):
            guard !dataStore.isFavoriteRecipe(id: recipe.id) else { return }
            AppAnimation.with(AppAnimation.springSnappy) { dataStore.toggleFavoriteRecipe(id: recipe.id) }
        }
        Haptics.impact(.light)
    }
}

/// Photo card with a heart in the corner and, for logging without opening
/// the recipe, a plus that adds one serving to the viewed day.
private struct RecipeShelfCard: View {
    let recipe: LibraryRecipe
    let logDay: Date
    let onLogged: (MealEntry, [FridgeItem]) -> Void
    let onUnfavorited: () -> Void

    @Environment(DataStore.self) private var dataStore
    @Environment(\.locale) private var locale
    /// The log button's circle is fixed, so its glyph stops growing at
    /// the largest non-accessibility size rather than outgrowing it.
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var justLogged = false

    private static let width: CGFloat = 196
    private static let photoHeight: CGFloat = 148
    private static let logButtonSize: CGFloat = 32

    var body: some View {
        NavigationLink {
            RecipeDetailView(recipe: recipe, logDay: logDay)
        } label: {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                RecipeImage(
                    recipe: recipe,
                    cornerRadius: Spacing.concentric(in: Spacing.cardCornerRadius, inset: Spacing.sm)
                )
                .frame(height: Self.photoHeight)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(recipe.displayName(locale: locale))
                        .font(AppFont.subheadline.weight(.semibold))
                        .foregroundStyle(AppColor.textPrimary)
                        .lineLimit(2, reservesSpace: true)
                        .multilineTextAlignment(.leading)
                    // The log button floats over the slot beside this
                    // line (a button can't sit inside the link), so the
                    // slot gives it its own row, clear of the title.
                    HStack(alignment: .center, spacing: Spacing.xs) {
                        Text("\(recipe.calories) kcal · \(Int(recipe.proteinG.rounded())) g protein")
                            .font(AppFont.caption2)
                            .monospacedDigit()
                            .foregroundStyle(AppColor.textSecondary)
                            .lineLimit(2, reservesSpace: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Color.clear.frame(width: Self.logButtonSize, height: Self.logButtonSize)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, Spacing.xs)
                .padding(.bottom, Spacing.xs)
            }
            .padding(Spacing.sm)
            .frame(width: Self.width)
            .glassSurface(cornerRadius: Spacing.cardCornerRadius)
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.97))
        .overlay(alignment: .topTrailing) {
            RecipeFavoriteButton(recipe: recipe, diameter: 32, onUnfavorited: onUnfavorited)
                .padding(Spacing.md)
        }
        .overlay(alignment: .bottomTrailing) {
            // Over the macros row's slot: the card's padding plus the
            // text block's bottom inset.
            logButton
                .padding(.trailing, Spacing.sm)
                .padding(.bottom, Spacing.sm + Spacing.xs)
        }
        .contextMenu { RecipeFavoriteMenuItem(recipe: recipe) }
    }

    private var logButton: some View {
        Button {
            guard !justLogged else { return }
            let entry = dataStore.logServing(of: recipe, locale: locale, on: logDay)
            onLogged(entry, FridgeStore.shared.take(FridgeDeductEngine.needs(forServingOf: recipe), eatenOn: logDay))
            AppAnimation.with(AppAnimation.springBouncy) { justLogged = true }
            Task {
                try? await Task.sleep(for: AppAnimation.logSuccessAutoCloseDelay)
                AppAnimation.with(AppAnimation.settle) { justLogged = false }
            }
        } label: {
            Image(systemName: justLogged ? "checkmark" : "plus")
                .font(AppFont.scaled(13, weight: .bold, in: min(dynamicTypeSize, .xxxLarge)))
                // Logged reads as done in the one accent: the accent fill
                // with the ink made for it.
                .foregroundStyle(justLogged ? AppColor.onAccent : AppColor.accentInkOnWash)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: Self.logButtonSize, height: Self.logButtonSize)
                .background(Circle().fill(justLogged ? AppColor.accentFill : AppColor.accentPrimary.opacity(0.18)))
                .minimumHitArea()
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.88))
        .accessibilityLabel(justLogged ? Text("Logged") : Text("Log 1 serving"))
    }
}

#Preview {
    NavigationStack {
        ScrollView {
            MealsRecipeShelf()
                .padding(.horizontal, Spacing.screenPadding)
        }
    }
    .environment(DataStore(seedSampleData: true))
    .preferredColorScheme(.dark)
}
