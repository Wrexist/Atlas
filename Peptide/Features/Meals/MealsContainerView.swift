import SwiftUI

/// Meals tab root. Phase D of the training pivot promotes the
/// nutrition surfaces out of the Today scroll into their own
/// top-level tab so food gets first-class real estate alongside
/// training.
///
/// Composed from the existing `HomeMealsSection` — already a self-
/// contained, sheet-owning view that bubbles its modals up the
/// SwiftUI hierarchy — so mounting it here gives the user a
/// single Meals destination without duplicating logic. Spotlight
/// food taps land here: the router switches to `.meals` and the
/// section opens the food library on the pending deep-link.
///
/// Under the diary sit the day's supplements, the same checks as Today's
/// checklist, then the recipe shelf: hearted recipes, each one
/// tap from the diary, with the full library behind "See all".
///
/// "Fridge" heads the tools: what is at home, use-by dates, and recipes
/// that cook from it.
///
/// The fasting tracker, "Plan my day" and Ask Atlas live only
/// here, not on the Today instance of the section — they are nutrition
/// tools, and Today stays curated.
///
/// Progress photos are body-tracking, not nutrition, so they live
/// on the Your Progress screen (`AtlasProgressView`) rather than here.
struct MealsContainerView: View {
    @Environment(DataStore.self) private var dataStore
    @Environment(AppState.self) private var appState
    @State private var storeService = StoreService.shared
    @State private var fridge = FridgeStore.shared
    @State private var shopping = ShoppingListStore.shared
    @State private var pantry = PantryStore.shared
    @Environment(\.locale) private var locale
    @State private var showMealPlan = false
    @State private var showCoach = false
    @State private var showFridge = false
    /// The diary day being viewed, shared by the diary and the recipe shelf.
    @State private var mealDayOffset = 0
    @State private var diaryUndo = DiaryUndoToast()
    @Environment(\.scenePhase) private var scenePhase
    /// When the app last left the foreground, so a past day browsed
    /// before then gives way to today on a later return.
    @State private var backgroundedAt: Date?
    /// The calendar day the diary is drawn for. Every day below derives
    /// from it rather than from `Date()`, so a midnight redraws them
    /// without re-keying the views that own the open log sheets.
    @State private var today = Calendar.current.startOfDay(for: .now)
    #if DEBUG
    @State private var fixtureRecipe = RecipeFixture.recipe
    #endif

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Spacing.lg) {
                    HomeMealsSection(today: today, dayOffset: $mealDayOffset, diaryUndo: diaryUndo)
                    MealsSupplementsCard(day: viewedDay)
                        .scrollReveal()
                    MealsRecipeShelf(logDay: viewedDay)
                        .scrollReveal()
                    FastingCard()
                        .scrollReveal()
                    planningTools
                        .scrollReveal()
                }
                .padding(.horizontal, Spacing.screenPadding)
                .padding(.top, Spacing.lg)
                .padding(.bottom, Spacing.xxxxl)
                .readableContentWidth()
            }
            .pageBackground()
            .overlay { TableSaveToast() }
            // On the screen rather than the diary card, so a delete made far
            // down a long day still shows its Undo.
            .overlay(alignment: .top) {
                VStack(spacing: Spacing.xs) {
                    SyncToast(
                        isShowing: $diaryUndo.isShowing,
                        message: diaryUndo.message,
                        autoDismissAfter: AppAnimation.logSuccessAutoCloseDelay,
                        action: .init(label: "Undo") { diaryUndo.undo(in: dataStore) },
                        presentationID: diaryUndo.presentationID
                    )
                    FastMealOfferToast(tab: .meals)
                }
                .padding(.top, Spacing.sm)
            }
            .navigationTitle("Meals")
            .navigationBarTitleDisplayMode(.large)
            .solidTopScrollEdge()
            .navigationDestination(isPresented: $showFridge) { FridgeView() }
            #if DEBUG
            .navigationDestination(item: $fixtureRecipe) { RecipeDetailView(recipe: $0) }
            #endif
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { ProfileToolbarButton() }
            }
            .sheet(isPresented: $showMealPlan) {
                MealPlanSheet()
                    .environment(dataStore)
                    .liquidGlassPresentation()
            }
            .sheet(isPresented: $showCoach) {
                AIResearchView(brief: coachBrief)
                    .environment(dataStore)
                    .liquidGlassPresentation()
            }
            .closesSheetsForRouting(isPresenting: showMealPlan || showCoach) {
                showMealPlan = false
                showCoach = false
            }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                backgroundedAt = Date()
            case .active:
                if TodayDayEngine.returnsToToday(backgroundedAt: backgroundedAt) { mealDayOffset = 0 }
                backgroundedAt = nil
                today = Calendar.current.startOfDay(for: .now)
            default:
                break
            }
        }
        .onChange(of: appState.todayRequest) { mealDayOffset = 0 }
        .onChange(of: appState.pendingFridgeOpen, initial: true) { consumePendingFridge() }
        .onReceive(
            NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
                .receive(on: DispatchQueue.main)
        ) { _ in
            mealDayOffset = 0
            today = Calendar.current.startOfDay(for: .now)
        }
    }

    private var viewedDay: Date {
        LifestyleDataLogic.mealDay(offset: mealDayOffset, from: today)
    }

    private func consumePendingFridge() {
        guard appState.pendingFridgeOpen else { return }
        appState.pendingFridgeOpen = false
        showFridge = true
    }

    /// Four tools as a 2×2 grid of short tiles: icon and name on one line,
    /// a one-line purpose under it so "Plan my day" and "Weekly prep" don't
    /// read as the same thing. The longer descriptions stay as VoiceOver
    /// hints.
    private var planningTools: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HomeSectionHeader(title: "Plan and cook", marked: true)
            NavigationLink {
                ShoppingListView()
            } label: {
                ShoppingListTile(layout: shopping.layout(pantry: pantry.keys))
            }
            .buttonStyle(ScalePressStyle(pressedScale: 0.98))
            .accessibilityHint(Text("Everything to buy, in the order the store is laid out"))
            .accessibilityIdentifier("shopping-list-tile")
            .onAppear {
                #if DEBUG
                ShoppingListFixture.seedIfRequested(locale: locale)
                #endif
                shopping.syncWeeklyPrep(WeeklyPrepStore.shared, locale: locale)
            }
            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: Spacing.sm), GridItem(.flexible(), spacing: Spacing.sm)],
                spacing: Spacing.sm
            ) {
                NavigationLink {
                    FridgeView()
                } label: {
                    PlanningToolTile(icon: "refrigerator.fill", title: "Fridge", subtitle: "Cook from what you have", badge: fridgeBadge)
                }
                .buttonStyle(ScalePressStyle(pressedScale: 0.97))
                .accessibilityHint(fridgeSubtitle)
                .accessibilityIdentifier("fridge-tile")
                NavigationLink {
                    WeeklyPrepView()
                } label: {
                    PlanningToolTile(icon: "shippingbox.fill", title: "Weekly prep", subtitle: "Batch-cook for the week")
                }
                .buttonStyle(ScalePressStyle(pressedScale: 0.97))
                .accessibilityHint(Text("Batch-cooked dishes, one shopping list, boxes for the week"))
                Button {
                    showMealPlan = true
                } label: {
                    PlanningToolTile(icon: "wand.and.stars", title: "Plan my day", subtitle: "Meals for today's targets")
                }
                .buttonStyle(ScalePressStyle(pressedScale: 0.97))
                .accessibilityHint(Text("Meals from foods you already eat, sized to your targets"))
                Button(action: openCoach) {
                    PlanningToolTile(
                        icon: "sparkles",
                        title: "Ask Winday",
                        subtitle: "Review your week with AI",
                        badge: storeService.canAccessAIFeatures ? nil : Badge("Pro")
                    )
                }
                .buttonStyle(ScalePressStyle(pressedScale: 0.97))
                .accessibilityHint(Text("Review your last 7 days of meals with AI"))
            }
        }
    }

    private var fridgeSubtitle: Text {
        let count = fridge.items.reduce(0) { $0 + $1.count }
        if count == 0 { return Text("Scan your fridge or shopping, track use-by dates") }
        if count == 1 { return Text("1 item at home, cook from what you have") }
        return Text("\(count) items at home, cook from what you have")
    }

    /// Items at or past their use-by day, flagged so they get eaten.
    private var fridgeBadge: Badge? {
        // Counts items, not rows, as the Fridge screen's own chip does.
        let soon = fridge.items.filter {
            FridgeEngine.freshness($0.expiresOn, now: .now, calendar: .current).needsUse
        }.reduce(0) { $0 + $1.count }
        guard soon > 0 else { return nil }
        return Badge("\(soon) to use soon", icon: "clock.fill", tint: AppColor.warning)
    }

    /// Same Pro gate as the research chat it reuses: free users get the
    /// AI paywall from the root instead of the sheet.
    private func openCoach() {
        if storeService.canAccessAIFeatures {
            showCoach = true
        } else {
            appState.presentedPaywall = .aiResearch
        }
    }

    private var coachBrief: AIResearchService.Brief {
        let profile = dataStore.profile
        let week = NutritionCoachEngine.brief(
            NutritionCoachEngine.summary(
                of: profile,
                expenditure: dataStore.expenditureEstimate(),
                targetsFollowEstimate: dataStore.targetsFollowEstimate
            ),
            unit: profile.bodyMetrics.unit
        )
        let atHome = FridgeBriefEngine.lines(
            items: fridge.items, products: fridge.productsByID, now: .now, calendar: .current
        )
        let text = atHome.isEmpty ? week : ([week, "", "At home, from their Winday fridge:"] + atHome).joined(separator: "\n")
        return AIResearchService.Brief(topic: .nutrition, text: text)
    }
}

/// One "Plan and cook" tool: an accent glyph beside its name, and a
/// one-line purpose under both. A badge (use-soon count, Pro) takes the
/// purpose line's place, since it is the more urgent thing to say.
private struct PlanningToolTile: View {
    let icon: String
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    var badge: Badge?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(spacing: Spacing.sm) {
                IconTile(icon, size: 28)
                Text(title)
                    .font(AppFont.subheadline.weight(.semibold))
                    .foregroundStyle(AppColor.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let badge {
                badge
            } else {
                Text(subtitle)
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textSecondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.md)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// The shopping list's entry, full width above the four tools: what's left
/// to buy and a raised ring for how far into the trip.
private struct ShoppingListTile: View {
    let layout: ShoppingListEngine.Layout
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At accessibility sizes the icon goes above the words and the ring
        // steps aside, so the title isn't hyphenated into a narrow column.
        let stacks = typeSize.isAccessibilitySize
        let tileLayout = stacks
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.sm))
            : AnyLayout(HStackLayout(spacing: Spacing.md))
        tileLayout {
            IconTile("cart.fill", size: 40)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text("Shopping list")
                    .font(AppFont.subheadline.weight(.semibold))
                    .foregroundStyle(AppColor.textPrimary)
                Group {
                    if layout.isEmpty {
                        Text("Fills from Weekly prep, recipes and Ask Winday")
                    } else if layout.toBuyCount == 0 {
                        Text("Nothing left to buy")
                    } else {
                        Text("\(layout.toBuyCount) to buy, in store order")
                    }
                }
                .font(AppFont.caption2)
                .foregroundStyle(AppColor.textSecondary)
                .lineLimit(stacks ? nil : 2)
                .fixedSize(horizontal: false, vertical: true)
            }
            if !stacks {
                Spacer(minLength: Spacing.sm)
            }
            if !layout.isEmpty && !stacks {
                MetricRing(
                    progress: layout.progress,
                    diameter: 32,
                    strokeWidth: 4,
                    gradient: [AppColor.accentDark, AppColor.accentPrimary, AppColor.accentLight],
                    raised: true
                ) { EmptyView() }
                .accessibilityHidden(true)
            }
            if !stacks {
                Image(systemName: "chevron.right")
                    .font(AppFont.scaled(13, weight: .semibold))
                    .foregroundStyle(AppColor.textTertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    MealsContainerView()
        .environment(DataStore(seedSampleData: true))
        .environment(AppState())
        .preferredColorScheme(.dark)
}
