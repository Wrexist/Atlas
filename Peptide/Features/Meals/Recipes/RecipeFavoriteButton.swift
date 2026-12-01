import SwiftUI

/// One-tap heart for a library recipe. It sits on photos, so it brings its
/// own glass disc; the heart fills with a bounce so the tap reads as saved.
struct RecipeFavoriteButton: View {
    let recipe: LibraryRecipe
    var diameter: CGFloat = 36
    /// Called after a tap un-hearts the recipe, so a shelf the card then
    /// leaves can offer Undo.
    var onUnfavorited: (() -> Void)?

    @Environment(DataStore.self) private var dataStore

    private var isFavorite: Bool { dataStore.isFavoriteRecipe(id: recipe.id) }
    /// Grows with the heart, which follows Dynamic Type.
    private var disc: CGFloat { AppFont.scaledValue(diameter) }

    var body: some View {
        Button {
            let wasFavorite = isFavorite
            dataStore.toggleFavoriteRecipeWithFeedback(recipe)
            if wasFavorite { onUnfavorited?() }
        } label: {
            Image(systemName: isFavorite ? "heart.fill" : "heart")
                .font(AppFont.scaled(diameter * 0.45, weight: .semibold))
                .foregroundStyle(isFavorite ? AppColor.metricHeartRate : AppColor.textPrimary)
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, value: isFavorite)
                .frame(width: disc, height: disc)
                .glassControl(.circle)
                .minimumHitArea()
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.88))
        .accessibilityLabel(isFavorite ? Text("Remove from favorites") : Text("Add to favorites"))
    }
}

/// Long-press menu shared by every recipe card: heart it without opening it.
struct RecipeFavoriteMenuItem: View {
    let recipe: LibraryRecipe

    @Environment(DataStore.self) private var dataStore

    var body: some View {
        let isFavorite = dataStore.isFavoriteRecipe(id: recipe.id)
        Button {
            dataStore.toggleFavoriteRecipeWithFeedback(recipe)
        } label: {
            Label(
                isFavorite ? LocalizedStringKey("Remove from favorites") : "Add to favorites",
                systemImage: isFavorite ? "heart.slash" : "heart"
            )
        }
    }
}

extension DataStore {
    /// A firmer tap for saving than for un-saving, so the two feel different.
    func toggleFavoriteRecipeWithFeedback(_ recipe: LibraryRecipe) {
        let adding = !isFavoriteRecipe(id: recipe.id)
        AppAnimation.with(AppAnimation.springSnappy) {
            toggleFavoriteRecipe(id: recipe.id)
        }
        if adding { Haptics.impact(.medium) } else { Haptics.selection() }
    }

    /// Logs one serving of a library recipe to `day`'s diary (now's clock
    /// time on a past day) and returns the logged entry, for an Undo.
    @discardableResult
    func logServing(of recipe: LibraryRecipe, locale: Locale, on day: Date = Date()) -> MealEntry {
        let date = LifestyleDataLogic.logTimestamp(on: day)
        let entry = RecipeLibraryEngine.entry(for: recipe, locale: locale, at: date, calendar: .current)
        logMealEntry(entry)
        Haptics.success()
        return entry
    }
}
