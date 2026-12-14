import SwiftUI

/// One library recipe: an edge-to-edge hero photo with a heart (or a
/// double tap) to save it, per-serving facts, nutrition for the servings
/// being cooked, an ingredient list the user ticks off against what is at
/// home, the method as a checklist with per-step amounts and timers (or a
/// full-screen cooking mode), and one tap to log a serving to today's diary.
struct RecipeDetailView: View {
    let recipe: LibraryRecipe

    @Environment(DataStore.self) private var dataStore
    @Environment(\.locale) private var locale
    @State private var pantry = PantryStore.shared
    @State private var servings: Int
    /// Servings whose missing ingredients went on the shopping list.
    @State private var addedServings: Int?
    /// The serving just logged, which the footer's Undo takes back.
    @State private var loggedEntry: MealEntry?
    /// Fridge rows as they were before the logged serving took from them.
    @State private var fridgeBefore: [FridgeItem] = []
    @State private var isLoggedToastShowing = false
    @State private var loggedMessage: LocalizedStringResource = ""
    @State private var loggedToastID = 0
    @State private var showsTitle = false
    @State private var heartBurst = false
    @State private var steps: [RecipeStepEngine.Step]
    /// Outlives the page, so leaving it doesn't drop a running timer or
    /// the steps ticked off.
    @State private var timers: CookingTimers
    @State private var showsCookingMode = false
    @AppStorage(WeeklyPrepEngine.leftoverOfferKey) private var offersLeftovers = true
    /// The boxes "Save as boxes?" would put in the fridge; nil when there
    /// is no question to ask.
    @State private var leftoverBoxes: Int?
    /// Asked once a visit: a second serving logged doesn't ask again.
    @State private var hasOfferedLeftovers = false
    /// The leftovers just boxed, which the boxes toast's Undo takes back.
    @State private var savedBatch: PrepBoxBatch?
    @State private var isBoxesToastShowing = false
    @State private var boxesMessage: LocalizedStringResource = ""
    @State private var boxesToastID = 0

    /// The diary day "Log 1 serving" lands on: the day the Meals tab was
    /// showing when the recipe was opened, today from anywhere else.
    private let logDay: Date

    /// `servings` opens it scaled for that many, e.g. a prep dish's boxes.
    init(recipe: LibraryRecipe, servings: Int? = nil, logDay: Date = Date()) {
        self.recipe = recipe
        self.logDay = logDay
        let start = min(Self.servingRange.upperBound, max(Self.servingRange.lowerBound, servings ?? recipe.servings))
        // The locale the environment's `\.locale` defaults to.
        let locale = Locale.current
        _servings = State(initialValue: start)
        // Built up front so the method card is there on the first frame.
        _steps = State(initialValue: RecipeStepEngine.steps(for: recipe, servings: start, locale: locale))
        _timers = State(initialValue: CookingTimerStore.shared.timers(
            for: recipe.id,
            recipeName: recipe.displayName(locale: locale)
        ))
    }

    private static let servingRange = 1...12
    private static let heroHeight: CGFloat = 360
    private static let leftoverRowID = "leftover-boxes"

    private var coverage: (have: Int, total: Int) {
        RecipeLibraryEngine.pantryCoverage(recipe, pantry: pantry.keys)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    hero
                    VStack(alignment: .leading, spacing: Spacing.lg) {
                        header
                        quickFacts
                        nutritionCard
                        // In the page under the servings it's about, so it
                        // never covers a card the way a pinned footer did.
                        leftoverRow
                            .id(Self.leftoverRowID)
                            .appAnimation(AppAnimation.toast, value: leftoverBoxes == nil)
                            .appAnimation(AppAnimation.toast, value: isBoxesToastShowing)
                        ingredientsCard
                        if !steps.isEmpty { methodCard }
                        Text("General guidance, not medical or dietetic advice.")
                            .font(AppFont.caption2)
                            .foregroundStyle(AppColor.textTertiary)
                    }
                    .padding(.horizontal, Spacing.screenPadding)
                    .readableContentWidth()
                }
                .padding(.bottom, Spacing.xl)
            }
            .ignoresSafeArea(edges: .top)
            // On iOS 26 the bar's soft edge let the steps read through the
            // title once it moved into the bar; past the photo it goes solid.
            .solidTopScrollEdge(showsTitle)
            .background(AppColor.background.ignoresSafeArea())
            // The big title under the photo names the screen; the bar only
            // repeats it once that title has scrolled away.
            .onScrollGeometryChange(for: Bool.self) { [heroHeight = Self.heroHeight] geometry in
                geometry.contentOffset.y > heroHeight
            } action: { _, pastHero in
                AppAnimation.with(AppAnimation.quick) { showsTitle = pastHero }
            }
            .navigationTitle(showsTitle ? recipe.displayName(locale: locale) : "")
            .navigationBarTitleDisplayMode(.inline)
            // Over the photo the bar stays clear; once the title moves into it,
            // the bar gets its backdrop so steps don't scroll legibly under it.
            .toolbarBackground(showsTitle ? .visible : .hidden, for: .navigationBar)
            // Step amounts follow the servings stepper.
            .onChange(of: servings) { rebuildSteps() }
            .onChange(of: locale) {
                rebuildSteps()
                timers.recipeName = recipe.displayName(locale: locale)
            }
            .onAppear { CookingTimerStore.shared.keep(timers, recipeName: recipe.displayName(locale: locale)) }
            .onDisappear { CookingTimerStore.shared.release(timers) }
            .closesSheetForRouting($showsCookingMode)
            .fullScreenCover(isPresented: $showsCookingMode) {
                CookingModeView(
                    recipeName: recipe.displayName(locale: locale),
                    steps: steps,
                    done: $timers.doneSteps,
                    timers: timers
                )
            }
            .pinnedFooter {
                logButton
                    .appAnimation(AppAnimation.toast, value: isLoggedToastShowing)
                    .padding(.horizontal, Spacing.screenPadding)
                    .padding(.top, Spacing.lg)
                    .padding(.bottom, Spacing.sm)
            }
            // Asked after a log, with the Log button at the bottom: the
            // offer is scrolled into view so it isn't missed.
            .onChange(of: leftoverBoxes != nil) { _, isAsked in
                guard isAsked else { return }
                AppAnimation.with(AppAnimation.toast) {
                    proxy.scrollTo(Self.leftoverRowID, anchor: .center)
                }
            }
        }
    }

    // MARK: - Header

    private var hero: some View {
        // Captured as a value: the visual-effect closure is @Sendable.
        let heroHeight = Self.heroHeight
        return RecipeImage(recipe: recipe, cornerRadius: 0)
            .frame(height: Self.heroHeight)
            .frame(maxWidth: .infinity)
            .overlay {
                // Top: keeps the status bar and back button legible on a
                // bright photo. Bottom: melts the photo into the page.
                VStack(spacing: 0) {
                    LinearGradient(
                        colors: [AppColor.background.opacity(0.55), AppColor.background.opacity(0)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 120)
                    Spacer(minLength: 0)
                    LinearGradient(
                        colors: [AppColor.background.opacity(0), AppColor.background],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 140)
                }
                .allowsHitTesting(false)
            }
            .overlay { heartBurstView }
            .overlay(alignment: .bottomTrailing) {
                // Clear of the title, which overlaps the photo's bottom edge.
                RecipeFavoriteButton(recipe: recipe, diameter: 44)
                    .padding(.trailing, Spacing.screenPadding)
                    .padding(.bottom, Spacing.xxxxl + Spacing.sm)
            }
            // Pulling down past the top stretches the photo instead of
            // showing a gap above it.
            .visualEffect { content, proxy in
                let pull = max(0, proxy.frame(in: .scrollView).minY)
                return content
                    .scaleEffect(1 + pull / heroHeight, anchor: .bottom)
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2, perform: doubleTapFavorite)
    }

    private var heartBurstView: some View {
        Image(systemName: "heart.fill")
            .font(AppFont.scaled(96, weight: .bold, relativeTo: .largeTitle))
            .foregroundStyle(AppColor.metricHeartRate)
            .scaleEffect(heartBurst ? 1 : 0.4)
            .opacity(heartBurst ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// Double tap only ever saves, like a photo app: un-saving stays on the
    /// heart button so a stray double tap can't drop a favourite.
    private func doubleTapFavorite() {
        if !dataStore.isFavoriteRecipe(id: recipe.id) {
            dataStore.toggleFavoriteRecipeWithFeedback(recipe)
        } else {
            Haptics.selection()
        }
        AppAnimation.with(AppAnimation.springBouncy) { heartBurst = true }
        Task {
            try? await Task.sleep(for: AppAnimation.confirmationHold)
            AppAnimation.with(AppAnimation.fadeIn) { heartBurst = false }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Label(recipe.category.displayName, systemImage: recipe.category.icon)
                .font(AppFont.eyebrow)
                .textCase(.uppercase)
                .foregroundStyle(recipe.category.tint)
            Text(recipe.displayName(locale: locale))
                .font(AppFont.title)
                .foregroundStyle(AppColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if let fridgeDays = recipe.fridgeDays, recipe.mealPrep {
                Label("Makes \(recipe.servings) servings · keeps \(fridgeDays) days in the fridge", systemImage: "shippingbox")
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textSecondary)
            }
        }
        // Pulls the title up onto the photo's faded edge.
        .padding(.top, -Spacing.xxxl)
        .accessibilityElement(children: .combine)
    }

    /// Time and one serving's energy and protein: the three things people
    /// scan a recipe for before reading it.
    private var quickFacts: some View {
        HStack(spacing: Spacing.sm) {
            RecipeFact(icon: .symbol("clock.fill"), value: "\(recipe.minutes)", unit: "min", tint: AppColor.accentLight)
            RecipeFact(icon: .symbol("flame.fill"), value: "\(recipe.calories)", unit: "kcal", tint: AppColor.warning)
            RecipeFact(
                icon: .macro(.protein),
                value: "\(Int(recipe.proteinG.rounded()))",
                unit: String(localized: "g protein"),
                tint: AppColor.macroProtein
            )
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Per serving: \(recipe.minutes) min, \(recipe.calories) kcal, \(Int(recipe.proteinG.rounded())) g protein"))
    }

    // MARK: - Nutrition

    private var nutritionCard: some View {
        let factor = Double(servings)
        return VStack(alignment: .leading, spacing: Spacing.md) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("\(recipe.calories * servings) kcal")
                        .font(AppFont.statValueSmall)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .contentTransition(.numericText())
                        .foregroundStyle(AppColor.textPrimary)
                    Group {
                        if servings == 1 {
                            Text("For 1 serving")
                        } else {
                            Text("For \(servings) servings")
                        }
                    }
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textSecondary)
                }
                Spacer(minLength: Spacing.sm)
                VStack(spacing: Spacing.xxs) {
                    Text("Cooking for")
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textSecondary)
                    servingsStepper
                }
            }
            // Four chips overflow one line at large text sizes; stack
            // them rather than clip the grams.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.sm) { macroChips(factor: factor) }
                VStack(alignment: .leading, spacing: Spacing.xs) { macroChips(factor: factor) }
            }
            .contentTransition(.numericText())
        }
        .padding(Spacing.cardPadding)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
    }

    @ViewBuilder
    private func macroChips(factor: Double) -> some View {
        MacroChip.protein(Int((recipe.proteinG * factor).rounded()))
        MacroChip.carbs(Int((recipe.carbsG * factor).rounded()))
        MacroChip.fat(Int((recipe.fatG * factor).rounded()))
        MacroChip(
            icon: .symbol("leaf.circle.fill"),
            name: String(localized: "fiber"),
            grams: Int((recipe.fiberG * factor).rounded()),
            tint: AppColor.positive
        )
    }

    private var servingsStepper: some View {
        HStack(spacing: Spacing.sm) {
            stepButton(icon: "minus", label: "Fewer servings", delta: -1)
                .disabled(servings <= Self.servingRange.lowerBound)
            Text("\(servings)")
                .font(AppFont.title3)
                .monospacedDigit()
                .contentTransition(.numericText())
                .foregroundStyle(AppColor.textPrimary)
                .frame(minWidth: Spacing.xl)
                .accessibilityHidden(true)
            stepButton(icon: "plus", label: "More servings", delta: 1)
                .disabled(servings >= Self.servingRange.upperBound)
        }
        .accessibilityElement(children: .contain)
        .accessibilityValue(Text("\(servings) servings"))
    }

    private func stepButton(icon: String, label: LocalizedStringKey, delta: Int) -> some View {
        Button {
            AppAnimation.with(AppAnimation.springSnappy) {
                servings = min(Self.servingRange.upperBound, max(Self.servingRange.lowerBound, servings + delta))
            }
            Haptics.selection()
        } label: {
            Image(systemName: icon)
                .font(AppFont.scaled(16, weight: .bold))
                .foregroundStyle(AppColor.accentLight)
                .frame(width: AppFont.scaledValue(36), height: AppFont.scaledValue(36))
                .glassControl(.circle)
                .minimumHitArea()
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.9))
        .accessibilityLabel(label)
    }

    // MARK: - Ingredients

    private var ingredientsCard: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text("Ingredients")
                    .font(AppFont.title3)
                    .foregroundStyle(AppColor.textPrimary)
                Text("You have \(coverage.have) of \(coverage.total) ingredients")
                    .font(AppFont.subheadline)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(coverage.have == coverage.total ? AppColor.success : AppColor.textSecondary)
            }
            .accessibilityElement(children: .combine)
            GlassProgressBar(
                progress: Double(coverage.have) / Double(max(1, coverage.total)),
                gradient: nil
            )
            .accessibilityHidden(true)
            VStack(spacing: 0) {
                ForEach(Array(recipe.ingredients.enumerated()), id: \.offset) { index, ingredient in
                    if index > 0 {
                        Divider().overlay(AppColor.glassBorder)
                    }
                    IngredientRow(
                        name: ingredient.displayName(locale: locale),
                        amount: "\(RecipeLibraryEngine.displayGrams(RecipeLibraryEngine.grams(ingredient, servings: servings))) g",
                        isAtHome: pantry.has(ingredient.pantryKey),
                        isInFridge: pantry.isInFridge(ingredient.pantryKey),
                        toggle: { toggle(ingredient.pantryKey) }
                    )
                }
            }
            if !recipe.seasonings.isEmpty {
                seasoningsList
            }
            Text("Tap what you have at home.")
                .font(AppFont.caption2)
                .foregroundStyle(AppColor.textTertiary)
            addMissingButton
        }
        .padding(Spacing.cardPadding)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
    }

    /// Salt, spices and herbs, needed ones first. Optional ones say so
    /// and never go on the shopping list.
    private var seasoningsList: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("Seasonings")
                .font(AppFont.headline)
                .foregroundStyle(AppColor.textPrimary)
                .padding(.top, Spacing.sm)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(Array(recipe.seasonings.enumerated()), id: \.offset) { index, seasoning in
                    if index > 0 {
                        Divider().overlay(AppColor.glassBorder)
                    }
                    IngredientRow(
                        name: seasoning.displayName(locale: locale),
                        amount: RecipeLibraryEngine.seasoningAmount(seasoning, servings: servings, locale: locale),
                        isOptional: seasoning.optional,
                        isAtHome: pantry.has(seasoning.pantryKey),
                        isInFridge: false,
                        toggle: { toggle(seasoning.pantryKey) }
                    )
                }
            }
        }
    }

    /// What's not at home for the servings being cooked: ingredients by
    /// weight, needed seasonings as a jar to buy.
    private var missing: [(name: String, quantity: ShoppingQuantity)] {
        let ingredients = recipe.ingredients.filter { !pantry.has($0.pantryKey) }.map {
            (name: $0.displayName(locale: locale),
             quantity: ShoppingQuantity(grams: RecipeLibraryEngine.grams($0, servings: servings)))
        }
        let seasonings = recipe.requiredSeasonings.filter { !pantry.has($0.pantryKey) }.map {
            (name: $0.displayName(locale: locale), quantity: ShoppingQuantity())
        }
        return ingredients + seasonings
    }

    /// Puts what's missing on the shopping list at the servings shown;
    /// reads as done until the servings change.
    @ViewBuilder
    private var addMissingButton: some View {
        let toAdd = missing
        if addedServings == servings {
            Label("On your shopping list", systemImage: "checkmark.circle.fill")
                .font(AppFont.subheadline.weight(.semibold))
                .foregroundStyle(AppColor.success)
                .frame(maxWidth: .infinity, minHeight: Spacing.minimumHitTarget)
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
        } else if !toAdd.isEmpty {
            GlassButton(
                title: toAdd.count == 1 ? "Add 1 missing to shopping list" : "Add \(toAdd.count) missing to shopping list",
                icon: "cart.fill.badge.plus",
                style: .secondary,
                isFullWidth: true
            ) {
                addMissing(toAdd)
            }
            .transition(.opacity)
        }
    }

    private func addMissing(_ items: [(name: String, quantity: ShoppingQuantity)]) {
        AppAnimation.with(AppAnimation.springSnappy) {
            ShoppingListStore.shared.add(items, origin: .recipe(id: recipe.id))
            addedServings = servings
        }
        Haptics.success()
    }

    private func toggle(_ pantryKey: String) {
        guard !pantry.isInFridge(pantryKey) else { return }
        AppAnimation.with(AppAnimation.springSnappy) {
            pantry.toggle(pantryKey)
        }
        Haptics.impact(.light)
    }

    // MARK: - Method

    private func rebuildSteps() {
        steps = RecipeStepEngine.steps(for: recipe, servings: servings, locale: locale)
    }

    private var methodCard: some View {
        RecipeMethodCard(
            steps: steps,
            done: $timers.doneSteps,
            timers: timers,
            startCooking: { showsCookingMode = true }
        )
    }

    // MARK: - Log

    @ViewBuilder
    private var logButton: some View {
        if isLoggedToastShowing {
            // Announces itself, so VoiceOver hears the serving was logged
            // although the focused button is swapped out.
            SyncToast(
                isShowing: $isLoggedToastShowing,
                message: loggedMessage,
                autoDismissAfter: AppAnimation.logSuccessAutoCloseDelay,
                action: .init(label: "Undo", perform: undoLog),
                presentationID: loggedToastID
            )
            .frame(maxWidth: .infinity, minHeight: Spacing.minimumHitTarget)
            .transition(.scale(scale: 0.92).combined(with: .opacity))
        } else {
            PrimaryCTAButton(title: "Log 1 serving", icon: "plus.circle.fill", action: log)
                .transition(.opacity)
        }
    }

    private func log() {
        let entry = dataStore.logServing(of: recipe, locale: locale, on: logDay)
        loggedEntry = entry
        fridgeBefore = FridgeStore.shared.take(FridgeDeductEngine.needs(forServingOf: recipe), eatenOn: logDay)
        loggedMessage = RecipeLibraryEngine.loggedMessage(entry, takenFromFridge: fridgeBefore.count)
        loggedToastID += 1
        let leftovers = offeredLeftovers
        AppAnimation.with(AppAnimation.toast) {
            isLoggedToastShowing = true
            if let leftovers {
                hasOfferedLeftovers = true
                leftoverBoxes = leftovers
            }
        }
    }

    private func undoLog() {
        guard let loggedEntry else { return }
        self.loggedEntry = nil
        dataStore.unlogMealEntry(id: loggedEntry.id)
        FridgeStore.shared.putBack(fridgeBefore)
        fridgeBefore = []
        // Nothing was eaten after all, so an unanswered question goes and
        // may come back; boxes already saved keep it from asking twice.
        AppAnimation.with(AppAnimation.toast) { leftoverBoxes = nil }
        if savedBatch == nil { hasOfferedLeftovers = false }
        Haptics.impact(.light)
    }

    // MARK: - Leftovers

    /// The servings cooked less the one eaten, when the switch is on, the
    /// question hasn't been asked this visit and the boxes could be shown.
    /// Not for a dish of this week's prep or one already boxed: that
    /// serving came out of boxes prep day makes or made.
    private var offeredLeftovers: Int? {
        let store = WeeklyPrepStore.shared
        guard offersLeftovers, !hasOfferedLeftovers, store.recipes[recipe.id] != nil,
              !store.plan().recipeIDs.contains(recipe.id),
              !store.boxes.contains(where: { $0.recipeID == recipe.id }) else { return nil }
        return WeeklyPrepEngine.leftoverServings(cooked: servings)
    }

    @ViewBuilder
    private var leftoverRow: some View {
        if isBoxesToastShowing {
            SyncToast(
                isShowing: $isBoxesToastShowing,
                message: boxesMessage,
                autoDismissAfter: AppAnimation.logSuccessAutoCloseDelay,
                action: .init(label: "Undo", perform: undoBoxes),
                presentationID: boxesToastID
            )
            .frame(maxWidth: .infinity, minHeight: Spacing.minimumHitTarget)
            .transition(.scale(scale: 0.92).combined(with: .opacity))
        } else if let count = leftoverBoxes {
            LeftoverBoxesOffer(
                count: Binding(get: { count }, set: { leftoverBoxes = $0 }),
                save: { saveLeftovers(count) },
                dismiss: { AppAnimation.with(AppAnimation.toast) { leftoverBoxes = nil } }
            )
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private func saveLeftovers(_ count: Int) {
        guard let batch = WeeklyPrepStore.shared.addBoxes(recipeID: recipe.id, count: count) else { return }
        savedBatch = batch
        boxesMessage = count == 1
            ? LocalizedStringResource("1 box saved to the fridge")
            : LocalizedStringResource("\(count) boxes saved to the fridge")
        boxesToastID += 1
        Haptics.success()
        AppAnimation.with(AppAnimation.toast) {
            leftoverBoxes = nil
            isBoxesToastShowing = true
        }
    }

    private func undoBoxes() {
        guard let savedBatch else { return }
        self.savedBatch = nil
        WeeklyPrepStore.shared.removeBatch(savedBatch.id)
        Haptics.impact(.light)
    }
}

private struct RecipeFact: View {
    let icon: NutrientIcon
    let value: String
    let unit: String
    let tint: Color

    var body: some View {
        VStack(spacing: Spacing.xs) {
            NutrientIconView(icon: icon, size: 16)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            HStack(alignment: .firstTextBaseline, spacing: Spacing.xxs) {
                Text(value)
                    .font(AppFont.headline)
                    .monospacedDigit()
                    .foregroundStyle(AppColor.textPrimary)
                Text(unit)
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textSecondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Spacing.md)
        .glassSurface(cornerRadius: Spacing.controlCornerRadius)
    }
}

private struct IngredientRow: View {
    let name: String
    /// "450 g", "1 tsk".
    let amount: String
    var isOptional = false
    let isAtHome: Bool
    /// The fridge holds it, so the tick is the fridge's, not the user's.
    let isInFridge: Bool
    let toggle: () -> Void

    private var icon: String {
        if isInFridge { return "refrigerator.fill" }
        return isAtHome ? "checkmark.circle.fill" : "circle"
    }

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: Spacing.md) {
                Image(systemName: icon)
                    .font(AppFont.scaled(20, weight: .semibold))
                    .foregroundStyle(isAtHome ? AppColor.success : AppColor.textTertiary)
                    .contentTransition(.symbolEffect(.replace))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(name)
                        .font(AppFont.body)
                        .foregroundStyle(isAtHome ? AppColor.textSecondary : AppColor.textPrimary)
                        .multilineTextAlignment(.leading)
                    if isOptional {
                        Text("Optional extra")
                            .font(AppFont.caption2)
                            .foregroundStyle(AppColor.textTertiary)
                    }
                }
                Spacer(minLength: Spacing.sm)
                Text(verbatim: amount)
                    .font(AppFont.subheadline)
                    .monospacedDigit()
                    .fixedSize()
                    .contentTransition(.numericText())
                    .foregroundStyle(AppColor.textSecondary)
            }
            .padding(.vertical, Spacing.sm)
            .frame(minHeight: Spacing.minimumHitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.98))
        // At home while the fridge holds it: a tap couldn't change that.
        .disabled(isInFridge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isOptional ? Text("\(name), \(amount), optional extra") : Text(verbatim: "\(name), \(amount)"))
        .accessibilityValue(isInFridge ? Text("In your fridge") : (isAtHome ? Text("At home") : Text("Not at home")))
        .accessibilityAddTraits(isAtHome ? .isSelected : [])
        .accessibilityHint(isInFridge ? Text(verbatim: "") : Text("Marks whether you have it at home"))
    }
}

#Preview {
    NavigationStack {
        if let recipe = RecipeLibraryEngine.bundled.first {
            RecipeDetailView(recipe: recipe)
        }
    }
    .environment(DataStore(seedSampleData: true))
    .preferredColorScheme(.dark)
}
