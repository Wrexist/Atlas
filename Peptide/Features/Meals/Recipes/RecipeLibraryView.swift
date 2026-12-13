import SwiftUI

/// "Recipes & meal prep": the bundled recipe library. Browsing shows a
/// carousel ranked for the user right now, then shelves for simple meal-prep
/// boxes and quick dinners, then everything. One row picks the meal, one row
/// of stacking quick filters narrows it, and a menu sorts the grid.
struct RecipeLibraryView: View {
    @Environment(DataStore.self) private var dataStore
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pantry = PantryStore.shared
    @State private var searchText = ""
    @State private var query = RecipeQuery()
    @State private var recommendations: [RecipeLibraryEngine.Recommendation] = []
    /// The diary day a recipe opened from here logs to.
    var logDay = Date()

    private let recipes = RecipeLibraryEngine.bundled
    private let columns = [
        GridItem(.flexible(), spacing: Spacing.md, alignment: .top),
        GridItem(.flexible(), spacing: Spacing.md, alignment: .top),
    ]

    private var isBrowsing: Bool {
        searchText.isEmpty && query.isDefault
    }

    private var favoriteIDs: Set<String> { dataStore.profile.favoriteRecipeIDs }

    private var filteredRecipes: [LibraryRecipe] {
        RecipeBrowseEngine.apply(query, to: recipes, favorites: favoriteIDs, search: searchText)
    }

    /// Everything the ranking reads, so it re-runs only when one changes.
    private var rankingKey: RankingKey {
        let profile = dataStore.profile
        return RankingKey(
            pantry: pantry.keys,
            favorites: profile.favoriteFoodIDs,
            meals: profile.mealHistory,
            targets: profile.nutritionTargets
        )
    }

    var body: some View {
        let shown = filteredRecipes
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                if isBrowsing {
                    if !recommendations.isEmpty {
                        recommendedCarousel
                    }
                    shelves
                }
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    categoryChips
                    toggleChips
                }
                resultsHeader(count: shown.count)
                recipeGrid(shown)
            }
            .padding(.top, Spacing.sm)
            .padding(.bottom, Spacing.xxxxl)
            .readableContentWidth()
        }
        .background(AppColor.background.ignoresSafeArea())
        .navigationTitle("Recipes & meal prep")
        .navigationBarTitleDisplayMode(.large)
        .searchable(
            text: $searchText,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "Search recipes or ingredients"
        )
        .scrollDismissesKeyboard(.interactively)
        .task(id: rankingKey) { rank() }
    }

    private func update(_ change: (inout RecipeQuery) -> Void) {
        AppAnimation.with(AppAnimation.springSnappy) { change(&query) }
    }

    // MARK: - Recommended

    private var recommendedCarousel: some View {
        // Captured as a value: the scroll-transition closure is @Sendable.
        let shrinks = !reduceMotion
        return VStack(alignment: .leading, spacing: Spacing.sm) {
            HomeSectionHeader(eyebrow: "For you", title: "Recommended for you")
                .padding(.horizontal, Spacing.screenPadding)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Spacing.md) {
                    ForEach(recommendations) { recommendation in
                        NavigationLink {
                            RecipeDetailView(recipe: recommendation.recipe, logDay: logDay)
                        } label: {
                            RecommendedRecipeCard(
                                recipe: recommendation.recipe,
                                reason: RecipeLibraryEngine.reasonText(recommendation.reasons, locale: locale)
                            )
                        }
                        .buttonStyle(ScalePressStyle(pressedScale: 0.98))
                        .overlay(alignment: .topTrailing) {
                            RecipeFavoriteButton(recipe: recommendation.recipe)
                                .padding(Spacing.lg)
                        }
                        .contextMenu { RecipeFavoriteMenuItem(recipe: recommendation.recipe) }
                        .containerRelativeFrame(.horizontal) { length, _ in length * 0.8 }
                        .scrollTransition { card, phase in
                            card
                                .scaleEffect(shrinks && !phase.isIdentity ? 0.95 : 1)
                                .opacity(phase.isIdentity ? 1 : 0.75)
                        }
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, Spacing.screenPadding, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
        }
        .transition(.opacity)
    }

    // MARK: - Shelves

    @ViewBuilder
    private var shelves: some View {
        RecipeShelf(
            title: "Simple meal prep",
            subtitle: "One pan or tray, few ingredients",
            recipes: RecipeBrowseEngine.simpleMealPrep(in: recipes),
            logDay: logDay
        ) {
            update { $0 = RecipeQuery(toggles: [.mealPrep, .simple], sort: .mostProtein) }
        }
        RecipeShelf(
            title: "Quick dinners",
            subtitle: "Ready in 30 minutes or less",
            recipes: RecipeBrowseEngine.quickDinners(in: recipes),
            logDay: logDay
        ) {
            update { $0 = RecipeQuery(category: .dinner, toggles: [.quick], sort: .quickest) }
        }
    }

    // MARK: - Filters

    private var categoryChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.chipSpacing) {
                ForEach(RecipeCategoryFilter.allCases) { option in
                    GlassChip(option.title, icon: option.icon, isSelected: query.category == option) {
                        update { $0.category = option }
                    }
                }
            }
            .padding(.vertical, Spacing.xs)
        }
        .contentMargins(.horizontal, Spacing.screenPadding, for: .scrollContent)
    }

    private var toggleChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.chipSpacing) {
                ForEach(RecipeToggle.allCases) { toggle in
                    GlassChip(toggle.title, icon: toggle.icon, style: .prominent, isSelected: query.toggles.contains(toggle)) {
                        update { $0.toggles.formSymmetricDifference([toggle]) }
                    }
                }
            }
            .padding(.vertical, Spacing.xs)
        }
        .contentMargins(.horizontal, Spacing.screenPadding, for: .scrollContent)
    }

    private func resultsHeader(count: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
            if isBrowsing {
                Text("All recipes")
                    .font(AppFont.sectionTitle)
                    .foregroundStyle(AppColor.textPrimary)
                    .accessibilityAddTraits(.isHeader)
            } else {
                Text("\(count) recipes")
                    .font(AppFont.sectionTitle)
                    .monospacedDigit()
                    .foregroundStyle(AppColor.textPrimary)
                    .contentTransition(.numericText())
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 0)
            if !query.isDefault || query.sort != .library {
                Button("Clear") {
                    update { $0 = RecipeQuery() }
                }
                .font(AppFont.subheadline.weight(.semibold))
                .foregroundStyle(AppColor.accentPrimary)
                .minimumHitArea()
            }
            sortMenu
        }
        .padding(.horizontal, Spacing.screenPadding)
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort", selection: Binding(get: { query.sort }, set: { sort in update { $0.sort = sort } })) {
                ForEach(RecipeSort.allCases) { sort in
                    Label(sort.title, systemImage: sort.icon).tag(sort)
                }
            }
        } label: {
            Label(query.sort == .library ? "Sort" : query.sort.title, systemImage: "arrow.up.arrow.down")
                .font(AppFont.subheadline.weight(.semibold))
                .foregroundStyle(AppColor.accentPrimary)
                .minimumHitArea()
        }
        .accessibilityLabel("Sort recipes")
    }

    @ViewBuilder
    private func recipeGrid(_ shown: [LibraryRecipe]) -> some View {
        if shown.isEmpty && query.category == .favorites && searchText.isEmpty && query.toggles.isEmpty {
            EmptyStateView(
                icon: "heart",
                title: "No favorites yet",
                message: "Tap the heart on any recipe and it shows up here and on the Meals tab.",
                style: .compact
            )
            .padding(.horizontal, Spacing.screenPadding)
        } else if shown.isEmpty {
            EmptyStateView(
                icon: "magnifyingglass",
                title: "No recipes match",
                message: "Try another ingredient or clear the filter.",
                action: .init(title: "Clear filters", icon: "xmark.circle.fill") {
                    AppAnimation.with(AppAnimation.springSnappy) {
                        searchText = ""
                        query = RecipeQuery()
                    }
                },
                style: .compact
            )
            .padding(.horizontal, Spacing.screenPadding)
        } else {
            LazyVGrid(columns: columns, spacing: Spacing.lg) {
                ForEach(shown) { recipe in
                    NavigationLink {
                        RecipeDetailView(recipe: recipe, logDay: logDay)
                    } label: {
                        RecipeGridCard(recipe: recipe, showsMealPrepBadge: !query.toggles.contains(.mealPrep))
                    }
                    .buttonStyle(ScalePressStyle(pressedScale: 0.97))
                    .overlay(alignment: .topTrailing) {
                        RecipeFavoriteButton(recipe: recipe, diameter: 32)
                            .padding(Spacing.md)
                    }
                    .contextMenu { RecipeFavoriteMenuItem(recipe: recipe) }
                    .scrollReveal()
                }
            }
            .padding(.horizontal, Spacing.screenPadding)
            .appAnimation(AppAnimation.springSnappy, value: query)
        }
    }

// MARK: - Ranking

    /// Micronutrients the last 7 full days ran short of, against the Meals
    /// card's references; recipes rich in one rank higher.
    private func weeklyMicroGaps(now: Date, calendar: Calendar) -> Set<MicronutrientEngine.Nutrient> {
        let today = calendar.startOfDay(for: now)
        let days = (1...7).compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
        return MicronutrientEngine.weeklyGaps(days.map { dataStore.mealEntries(for: $0) })
    }

    private func rank() {
        let profile = dataStore.profile
        let now = Date()
        let calendar = Calendar.current
        let targets = profile.nutritionTargets ?? .placeholder
        let consumed = dataStore.consumption(for: now)
        let fiberToday = profile.mealHistory
            .filter { calendar.isDate($0.date, inSameDayAs: now) }
            .compactMap(\.fiberG)
            .reduce(0, +)
        let context = RecipeLibraryEngine.Context(
            favoriteFoodNames: RecipeLibraryEngine.favoriteFoodNames(
                favoriteIDs: profile.favoriteFoodIDs,
                customFoods: profile.customFoods,
                mealHistory: profile.mealHistory
            ),
            needs: RecipeLibraryEngine.Needs(
                remainingCalories: targets.calories - consumed.caloriesKcal,
                remainingProteinG: targets.proteinG - consumed.proteinG,
                remainingFiberG: Double(targets.fiberG) - fiberToday,
                lowMicros: Set(weeklyMicroGaps(now: now, calendar: calendar).compactMap { RecipeLibraryEngine.Micro($0) })
            ),
            now: now,
            calendar: calendar,
            recentMealNames: RecipeLibraryEngine.recentMealNames(in: profile.mealHistory, now: now, calendar: calendar),
            pantry: pantry.keys,
            expiring: FridgeStore.shared.expiringKeys(now: now)
        )
        let ranked = RecipeLibraryEngine.recommend(recipes, context: context)
        AppAnimation.with(AppAnimation.settle) { recommendations = ranked }
    }
}

private struct RankingKey: Hashable {
    let pantry: Set<String>
    let favorites: Set<String>
    let meals: [MealEntry]
    let targets: NutritionTargets?
}

// MARK: - Filter labels

extension RecipeCategoryFilter {
    var title: LocalizedStringKey {
        switch self {
        case .all:       "All"
        case .favorites: "Favorites"
        case .breakfast: "Breakfast"
        case .lunch:     "Lunch"
        case .dinner:    "Dinner"
        case .snack:     "Snacks"
        }
    }

    var icon: String? {
        switch self {
        case .all:       nil
        case .favorites: "heart.fill"
        case .breakfast: MealCategory.breakfast.icon
        case .lunch:     MealCategory.lunch.icon
        case .dinner:    MealCategory.dinner.icon
        case .snack:     MealCategory.snack.icon
        }
    }
}

extension RecipeToggle {
    var title: LocalizedStringKey {
        switch self {
        case .mealPrep:    "Meal prep"
        case .simple:      "Simple"
        case .quick:       "Under 30 min"
        case .highProtein: "40 g+ protein"
        }
    }

    var icon: String {
        switch self {
        case .mealPrep:    "shippingbox.fill"
        case .simple:      "checklist"
        case .quick:       "timer"
        case .highProtein: "bolt.fill"
        }
    }
}

extension RecipeSort {
    var title: LocalizedStringKey {
        switch self {
        case .library:        "Suggested order"
        case .quickest:       "Quickest"
        case .mostProtein:    "Most protein"
        case .fewestCalories: "Fewest calories"
        }
    }

    var icon: String {
        switch self {
        case .library:        "list.bullet"
        case .quickest:       "timer"
        case .mostProtein:    "bolt.fill"
        case .fewestCalories: "flame"
        }
    }
}

/// A titled horizontal row of recipe tiles with "See all", which applies
/// the shelf's filters to the grid below.
private struct RecipeShelf: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    let recipes: [LibraryRecipe]
    let logDay: Date
    let showAll: () -> Void

    var body: some View {
        if !recipes.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                HomeSectionHeader(title: title, subtitle: subtitle) {
                    Button(action: showAll) {
                        Text("See all")
                            .font(AppFont.subheadline.weight(.semibold))
                            .foregroundStyle(AppColor.accentPrimary)
                            .minimumHitArea()
                    }
                }
                .padding(.horizontal, Spacing.screenPadding)

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: Spacing.md) {
                        ForEach(recipes.prefix(12)) { recipe in
                            NavigationLink {
                                RecipeDetailView(recipe: recipe, logDay: logDay)
                            } label: {
                                RecipeGridCard(recipe: recipe, showsMealPrepBadge: false)
                                    .frame(width: 168)
                            }
                            .buttonStyle(ScalePressStyle(pressedScale: 0.97))
                            .overlay(alignment: .topTrailing) {
                                RecipeFavoriteButton(recipe: recipe, diameter: 32)
                                    .padding(Spacing.md)
                            }
                            .contextMenu { RecipeFavoriteMenuItem(recipe: recipe) }
                        }
                    }
                    .scrollTargetLayout()
                }
                .contentMargins(.horizontal, Spacing.screenPadding, for: .scrollContent)
                .scrollTargetBehavior(.viewAligned)
            }
        }
    }
}

// MARK: - Cards

private struct RecommendedRecipeCard: View {
    let recipe: LibraryRecipe
    let reason: String

    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            RecipeImage(recipe: recipe, cornerRadius: Spacing.concentric(in: Spacing.cardCornerRadius, inset: Spacing.sm))
                .frame(height: 190)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(reason)
                    .font(AppFont.caption2.weight(.semibold))
                    .foregroundStyle(AppColor.accentLight)
                    .lineLimit(1)
                Text(recipe.displayName(locale: locale))
                    .font(AppFont.headline)
                    .foregroundStyle(AppColor.textPrimary)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
                RecipeMetaLine(recipe: recipe)
            }
            .padding(.horizontal, Spacing.xs)
            .padding(.bottom, Spacing.xs)
        }
        .padding(Spacing.sm)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        .accessibilityElement(children: .combine)
    }
}

/// A recipe as a photo tile: the plate, its name, time and macros. Used by
/// the library grid and the weekly-prep dish picker.
struct RecipeGridCard: View {
    let recipe: LibraryRecipe
    /// Off where every recipe shown is meal prep, so the flag says nothing.
    var showsMealPrepBadge = true

    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            RecipeCutout(recipe: recipe)
                .padding(Spacing.sm)
                .aspectRatio(1, contentMode: .fit)
                .overlay(alignment: .topLeading) {
                    if recipe.mealPrep && showsMealPrepBadge {
                        Label("Meal prep", systemImage: "shippingbox.fill")
                            .font(AppFont.badge)
                            .foregroundStyle(AppColor.textPrimary)
                            .padding(.horizontal, Spacing.sm)
                            .padding(.vertical, Spacing.xs)
                            .glassSurfaceCapsule()
                            .padding(Spacing.sm)
                    }
                }
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(recipe.displayName(locale: locale))
                    .font(AppFont.subheadline.weight(.semibold))
                    .foregroundStyle(AppColor.textPrimary)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
                RecipeMetaLine(recipe: recipe)
            }
            .padding(.horizontal, Spacing.xs)
            .padding(.bottom, Spacing.xs)
        }
        .padding(Spacing.sm)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        .accessibilityElement(children: .combine)
    }
}

/// "25 min · 480 kcal · 38 g protein".
struct RecipeMetaLine: View {
    let recipe: LibraryRecipe

    var body: some View {
        Text("\(recipe.minutes) min · \(recipe.calories) kcal · \(Int(recipe.proteinG.rounded())) g protein")
            .font(AppFont.caption2)
            .monospacedDigit()
            .foregroundStyle(AppColor.textSecondary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }
}

#Preview {
    NavigationStack {
        RecipeLibraryView()
    }
    .environment(DataStore(seedSampleData: true))
    .preferredColorScheme(.dark)
}
