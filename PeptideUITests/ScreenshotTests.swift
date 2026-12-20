import XCTest

/// Captures full-screen screenshots of every main surface so a PR can show
/// real before/after app captures (not code renders).
///
/// Boots the app in **ScreenshotMode** — the app's polished demo-data state
/// — via launch arguments, so every tab is populated and deterministic.
/// Each capture is attached with `.keepAlways` so it survives into the
/// `.xcresult`, which the `screenshots` workflow exports as PNGs.
///
/// Three passes, because the two most recent design changes are invisible to
/// a single default-appearance run:
///
/// - **Dark, default type** — the appearance the app shipped with.
/// - **Light** — every `AppColor` surface and ink token became
///   trait-resolving, and no screen had ever been rendered in light mode.
/// - **Accessibility XXXL** — 393 call sites moved onto a six-step type
///   scale, and `AppFont.scaled` routes through `UIFontMetrics`; the largest
///   content-size category is where truncation would show up.
///
/// Opt-in only: run via the dedicated `Screenshots` workflow (or the
/// `run-ui-tests` label). See `.github/workflows/screenshots.yml`.
final class ScreenshotTests: XCTestCase {

    private var app: XCUIApplication!

    /// Tab bar buttons in display order. Today is the launch tab, so it's
    /// captured before any tap.
    private static let secondaryTabs = ["Train", "Meals", "Biology", "Habits"]

    /// Mirrors `StoreService.paywallEnabled` in the app, which this UI
    /// test target cannot read. Flip both together.
    private static let paywallEnabled = false

    /// The bench press as rows and the detail title show it
    /// (`Exercise.displayName`); the search still takes the dataset name.
    private static let benchDisplay = "Barbell Bench Press (Medium Grip)"

    override func tearDown() {
        app = nil
        super.tearDown()
    }

    // MARK: - Passes

    func test_captureFoodReviewRecovery() {
        launch(appearance: "dark", extraArguments: ["--food-review-fixture"])
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
        app.dismissOverlaysIfNeeded()
        let mealsTab = app.tabBars.buttons["Meals"]
        XCTAssertTrue(mealsTab.waitForExistence(timeout: 10))
        mealsTab.tap()
        XCTAssertTrue(mealsTab.isSelected, "Meals navigation must succeed before testing food recovery")
        let logFood = app.buttons["Log food"].firstMatch
        XCTAssertTrue(logFood.waitForExistence(timeout: 10))
        logFood.tap()
        let scan = app.buttons["Scan meal photo"].firstMatch
        XCTAssertTrue(scan.waitForExistence(timeout: 5))
        scan.tap()
        let resume = app.buttons["Resume review"]
        XCTAssertTrue(resume.waitForExistence(timeout: 10))
        capture(named: "food-draft-recovery")
        resume.tap()
        XCTAssertTrue(app.buttons["meal-scan-log"].waitForExistence(timeout: 10))
        capture(named: "food-scan-review")
        let exact = app.buttons["Enter exact grams"].firstMatch
        for _ in 0..<5 where !exact.isHittable { app.swipeUp() }
        exact.tap()
        XCTAssertTrue(app.navigationBars["Exact portion"].waitForExistence(timeout: 5))
        capture(named: "food-exact-portion")
        app.buttons["Cancel"].firstMatch.tap()
        app.buttons["meal-scan-log"].tap()
        XCTAssertTrue(app.buttons["Undo meal log"].waitForExistence(timeout: 10))
        capture(named: "food-logged-undo")
        app.buttons["Undo meal log"].tap()
        XCTAssertTrue(app.buttons["meal-scan-log"].waitForExistence(timeout: 10))
    }

    /// A scanned Loka Päron: the portion picker in millilitres with glass,
    /// can and bottle picks, and the water it also adds.
    func test_captureBarcodeDrink() {
        for appearance in ["dark", "light"] {
            launch(appearance: appearance, extraArguments: ["--barcode-drink-fixture"])
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let mealsTab = app.tabBars.buttons["Meals"]
            XCTAssertTrue(mealsTab.waitForExistence(timeout: 10))
            mealsTab.tap()
            let logFood = app.buttons["Log food"].firstMatch
            XCTAssertTrue(logFood.waitForExistence(timeout: 10))
            logFood.tap()
            let scanBarcode = app.buttons["Scan barcode"].firstMatch
            XCTAssertTrue(scanBarcode.waitForExistence(timeout: 5))
            scanBarcode.tap()
            XCTAssertTrue(app.staticTexts["Loka Päron"].waitForExistence(timeout: 10))
            capture(named: "drink-\(appearance)-01-ml")
            let package = app.buttons["Package"].firstMatch
            if package.waitForExistence(timeout: 3) {
                package.tap()
                capture(named: "drink-\(appearance)-02-package")
            }
        }
    }

    /// The barcode amount wheel on a scanned Greek yoghurt: tap the
    /// amount to open it, scroll it, halves with −/+, then packages and
    /// grams with the wheel still open, and a hold to open it again.
    func test_capturePortionWheel() {
        let variants: [(name: String, appearance: String, args: [String], labels: [String: String])] = [
            ("sv-dark", "dark", ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"],
             ["meals": "Måltider", "log": "Logga mat", "scan": "Skanna streckkod",
              "serving": "Portion", "package": "Förpackning", "grams": "Gram"]),
            ("en-light", "light", ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"],
             ["meals": "Meals", "log": "Log food", "scan": "Scan barcode",
              "serving": "Serving", "package": "Package", "grams": "Grams"]),
        ]
        for variant in variants {
            let label = { (key: String) in variant.labels[key] ?? key }
            launch(appearance: variant.appearance, extraArguments: ["--barcode-food-fixture"] + variant.args)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let mealsTab = app.tabBars.buttons[label("meals")]
            XCTAssertTrue(mealsTab.waitForExistence(timeout: 10))
            mealsTab.tap()
            let logFood = app.buttons[label("log")].firstMatch
            XCTAssertTrue(logFood.waitForExistence(timeout: 10))
            logFood.tap()
            let scanBarcode = app.buttons[label("scan")].firstMatch
            XCTAssertTrue(scanBarcode.waitForExistence(timeout: 5))
            scanBarcode.tap()
            XCTAssertTrue(app.staticTexts["Grekisk yoghurt 10 %"].waitForExistence(timeout: 10))

            app.buttons[label("serving")].firstMatch.tap()
            let amount = app.descendants(matching: .any)["portion-amount"].firstMatch
            XCTAssertTrue(amount.waitForExistence(timeout: 5))
            capture(named: "wheel-\(variant.name)-01-closed")
            amount.tap()
            let wheel = app.descendants(matching: .any)["portion-wheel"].firstMatch
            XCTAssertTrue(wheel.waitForExistence(timeout: 5))
            Thread.sleep(forTimeInterval: 0.6)
            capture(named: "wheel-\(variant.name)-02-open")
            app.buttons[label("package")].firstMatch.tap()
            Thread.sleep(forTimeInterval: 0.6)
            capture(named: "wheel-\(variant.name)-03-package")
            app.buttons["portion-more"].firstMatch.tap()
            Thread.sleep(forTimeInterval: 0.8)
            capture(named: "wheel-\(variant.name)-04-package-half")
            app.buttons[label("grams")].firstMatch.tap()
            Thread.sleep(forTimeInterval: 0.6)
            capture(named: "wheel-\(variant.name)-05-grams")
            amount.tap()
            XCTAssertTrue(wheel.waitForNonExistence(timeout: 5))
            capture(named: "wheel-\(variant.name)-06-grams-closed")
            amount.press(forDuration: 0.6)
            XCTAssertTrue(wheel.waitForExistence(timeout: 5))
            Thread.sleep(forTimeInterval: 0.6)
            capture(named: "wheel-\(variant.name)-07-hold")
        }
    }

    func test_captureTableScan() {
        captureTableScan(appearance: "dark")
    }

    func test_captureTableScan_lightMode() {
        captureTableScan(appearance: "light")
    }

    /// The whole-table scan end to end on drawn plates: the Latest table
    /// card, lifting, the review grid, the table at rest and in play, and
    /// one dish opened.
    /// A scanned Greek yoghurt: the nutrition facts card under the totals,
    /// with fibre and sugar under carbs, the fat split, then cholesterol,
    /// sodium, potassium and the known vitamins and minerals.
    func test_captureNutritionFacts() {
        for appearance in ["dark", "light"] {
            launch(appearance: appearance, extraArguments: ["--barcode-food-fixture"])
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let mealsTab = app.tabBars.buttons["Meals"]
            XCTAssertTrue(mealsTab.waitForExistence(timeout: 10))
            mealsTab.tap()
            let logFood = app.buttons["Log food"].firstMatch
            XCTAssertTrue(logFood.waitForExistence(timeout: 10))
            logFood.tap()
            let scanBarcode = app.buttons["Scan barcode"].firstMatch
            XCTAssertTrue(scanBarcode.waitForExistence(timeout: 5))
            scanBarcode.tap()
            XCTAssertTrue(app.staticTexts["Grekisk yoghurt 10 %"].waitForExistence(timeout: 10))
            capture(named: "facts-\(appearance)-01-review")
            let calcium = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Calcium")).firstMatch
            XCTAssertTrue(findByScrolling(calcium))
            capture(named: "facts-\(appearance)-02-card")
        }
    }

    /// A quark that meets the EU protein claim, so the claims line and
    /// salt in grams show on the barcode review.
    func test_captureNutritionClaims() {
        let variants: [(name: String, appearance: String, arguments: [String])] = [
            ("sv-dark", "dark", ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"]),
            ("en-light", "light", []),
            ("xxxl-dark", "dark", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]),
        ]
        for variant in variants {
            launch(appearance: variant.appearance, extraArguments: ["--barcode-food-fixture", "--barcode-claims-fixture"] + variant.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let meals = app.tabBars.buttons.element(boundBy: 2)
            XCTAssertTrue(meals.waitForExistence(timeout: 10))
            meals.tap()
            let logFood = app.buttons.matching(NSPredicate(format: "label == 'Log food' OR label == 'Logga mat'")).firstMatch
            XCTAssertTrue(logFood.waitForExistence(timeout: 10))
            logFood.tap()
            let scan = app.buttons.matching(NSPredicate(format: "label == 'Scan barcode' OR label == 'Skanna streckkod'")).firstMatch
            XCTAssertTrue(scan.waitForExistence(timeout: 5))
            scan.tap()
            XCTAssertTrue(app.staticTexts["Kvarg naturell"].waitForExistence(timeout: 10))
            let claims = app.descendants(matching: .any)
                .matching(NSPredicate(format: "label BEGINSWITH 'High in protein' OR label BEGINSWITH 'Hög proteinhalt'"))
                .firstMatch
            XCTAssertTrue(findByScrollingToward(claims), "No claims line on the nutrition facts")
            nudgeIntoUpperHalf(claims)
            capture(named: "claims-\(variant.name)-01")
            let nova = app.descendants(matching: .any)
                .matching(NSPredicate(format: "label BEGINSWITH 'Unprocessed' OR label BEGINSWITH 'Obearbetat'"))
                .firstMatch
            XCTAssertTrue(findByScrollingToward(nova), "No processing line on the nutrition facts")
            nudgeIntoUpperHalf(nova)
            capture(named: "claims-\(variant.name)-01b-nova")
            let salt = app.descendants(matching: .any)
                .matching(NSPredicate(format: "label BEGINSWITH 'Salt'"))
                .firstMatch
            XCTAssertTrue(findByScrollingToward(salt), "No salt row on the nutrition facts")
            capture(named: "claims-\(variant.name)-02-salt")
        }
    }

    private func captureTableScan(appearance: String) {
        launch(appearance: appearance, extraArguments: ["--table-scan-fixture"])
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
        app.dismissOverlaysIfNeeded()
        let mealsTab = app.tabBars.buttons["Meals"]
        XCTAssertTrue(mealsTab.waitForExistence(timeout: 10))
        mealsTab.tap()

        // The fixture opens the scan itself once Meals appears, so the run
        // doesn't hang on a tap landing mid-scroll.
        let flow = app.descendants(matching: .any)["table-scan-flow"]
        XCTAssertTrue(flow.waitForExistence(timeout: 15), "Table scan sheet never opened")
        if element(labelContaining: "Lifting").waitForExistence(timeout: 5) {
            capture(named: "table-\(appearance)-02-lifting")
        }
        let review = element(labelContaining: "Nice table")
        if !review.waitForExistence(timeout: 15) {
            capture(named: "table-\(appearance)-02-stuck")
            XCTFail("Review never appeared")
            return
        }
        sleep(2)
        capture(named: "table-\(appearance)-03-review")
        app.buttons["Close"].firstMatch.tap()

        let card = app.buttons["latest-table-card"]
        for _ in 0..<6 where !(card.exists && card.isHittable) { app.swipeUp() }
        capture(named: "table-\(appearance)-01-latest-card")
        card.tap()
        XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 10))
        sleep(2)
        capture(named: "table-\(appearance)-04-table")
        app.buttons["Play"].tap()
        sleep(2)
        capture(named: "table-\(appearance)-05-play")
        app.buttons["Play"].tap()
        sleep(1)

        let ramen = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Tonkotsu'")).firstMatch
        if ramen.waitForExistence(timeout: 5) {
            ramen.tap()
            sleep(1)
            capture(named: "table-\(appearance)-06-dish")
        }
    }

    private func element(labelContaining text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    func test_captureWorkoutSocialSharing() {
        openCompletedFixture(appearance: "dark")
        app.buttons["Share workout"].tap()
        XCTAssertTrue(app.navigationBars["Share workout"].waitForExistence(timeout: 10))
        for style in [("Exercise highlight", "highlight"), ("Dark summary", "summary")] {
            app.otherElements["workout-share-style"].buttons[style.0].tap()
            for format in ["story", "post", "square", "landscape", "reel"] {
                app.buttons["share-format-\(format)"].tap()
                XCTAssertTrue(app.images["workout-share-rendered-\(style.1)-\(format)"].waitForExistence(timeout: 10))
                capture(named: "social-\(style.1)-\(format)")
            }
        }
        app.buttons["workout-share-preview-video"].tap()
        XCTAssertTrue(app.otherElements["workout-share-video-player"].waitForExistence(timeout: 90))
        capture(named: "social-reel-video-preview")
        app.buttons["workout-share-send"].tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 20))
        capture(named: "social-native-share-sheet")
        app.swipeDown()
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.buttons["recap-done"].waitForExistence(timeout: 5))
    }

    func test_captureWorkoutCompletion() {
        openCompletedFixture(appearance: "dark")
        capture(named: "completion-01-summary")
        app.buttons["Edit"].tap()
        let name = app.textFields["Workout name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        selectAll(in: name)
        name.typeText("Push Workout reviewed")
        app.buttons["save-workout-edits"].tap()
        XCTAssertTrue(app.staticTexts["Push Workout reviewed"].waitForExistence(timeout: 5))
        let exercises = app.buttons["recap-exercises"]
        reveal(exercises)
        exercises.tap()
        XCTAssertTrue(app.navigationBars["Exercises"].waitForExistence(timeout: 5))
        capture(named: "completion-03-exercises")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let muscles = app.buttons["recap-muscles"]
        reveal(muscles)
        muscles.tap()
        XCTAssertTrue(app.navigationBars["Muscle details"].waitForExistence(timeout: 5))
        capture(named: "completion-02-muscle-map")
        app.buttons["Muscle list"].tap()
        capture(named: "completion-02b-muscle-list")
        let triceps = app.buttons["recap-muscle-triceps"]
        reveal(triceps)
        triceps.tap()
        XCTAssertTrue(app.navigationBars["Triceps"].waitForExistence(timeout: 5))
        capture(named: "completion-02c-contributions")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        scrollToTop()
        app.buttons["recap-weekly"].tap()
        XCTAssertTrue(app.navigationBars["This week"].waitForExistence(timeout: 5))
        capture(named: "completion-07-weekly")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["Share workout"].tap()
        XCTAssertTrue(app.navigationBars["Share workout"].waitForExistence(timeout: 5))
        capture(named: "completion-08-share-preview")
        let share = app.buttons["Share"].firstMatch
        reveal(share)
        share.tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 10))
        app.swipeDown()
        app.buttons["Close"].firstMatch.tap()
        app.buttons["recap-done"].tap()
        XCTAssertTrue(app.tabBars.buttons["Train"].waitForExistence(timeout: 5))
    }

    func test_captureWorkoutCompletionLayouts() {
        for appearance in ["light", "dark"] {
            openCompletedFixture(appearance: appearance, arguments: appearance == "dark" ? [
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL", "--completion-long-name"
            ] : [])
            XCTAssertTrue(app.buttons["recap-done"].isHittable)
            capture(named: "completion-layout-\(appearance)")
            let muscles = app.buttons["recap-muscles"]
            reveal(muscles)
            XCTAssertTrue(muscles.isHittable)
            capture(named: "completion-layout-\(appearance)-scrolled")
            app.buttons["recap-done"].tap()
            app.terminate()
        }
    }

    func test_captureWorkoutCompletionEditValidation() {
        openCompletedFixture(appearance: "dark")
        app.buttons["Edit"].tap()
        let firstSet = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "recap-edit-set-")).firstMatch
        XCTAssertTrue(firstSet.waitForExistence(timeout: 5))
        firstSet.tap()
        let load = app.textFields["Load (lb)"].firstMatch
        XCTAssertTrue(load.waitForExistence(timeout: 5))
        selectAll(in: load)
        load.typeText(XCUIKeyboardKey.delete.rawValue)
        let save = app.buttons["save-workout-edits"]
        XCTAssertTrue(waitUntil(save, isEnabled: false), "An empty field must not silently save its previous value")
        capture(named: "completion-editor-invalid-input")
        load.typeText("100")
        XCTAssertTrue(waitUntil(save, isEnabled: true))
        save.tap()
        XCTAssertTrue(app.staticTexts["Workout saved"].waitForExistence(timeout: 5))
        app.buttons["Edit"].tap()
        XCTAssertTrue(firstSet.waitForExistence(timeout: 5))
        firstSet.tap()
        XCTAssertEqual(load.value as? String, "100")
        app.buttons["Cancel"].tap()
        app.buttons["recap-done"].tap()
    }

    /// A saved workout gaining a forgotten set and exercise: the editor,
    /// one more set on the first exercise, the picker, and the result.
    func test_captureEditSavedWorkout() {
        openCompletedFixture(appearance: "dark")
        app.buttons["Edit"].tap()
        let addSet = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "recap-add-set-")).firstMatch
        XCTAssertTrue(addSet.waitForExistence(timeout: 5))
        capture(named: "edit-saved-01-editor")
        addSet.tap()
        capture(named: "edit-saved-02-set-added")
        let addExercise = app.buttons["recap-add-exercise"]
        for _ in 0..<8 where !addExercise.isHittable { app.swipeUp() }
        addExercise.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("Dumbbell Flyes")
        let fly = app.staticTexts["Dumbbell Flyes"].firstMatch
        XCTAssertTrue(fly.waitForExistence(timeout: 10))
        fly.tap()
        capture(named: "edit-saved-03-picker")
        let removeButtons = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "recap-remove-exercise-"))
        let exercisesBefore = removeButtons.count
        app.buttons["Add (1)"].firstMatch.tap()
        XCTAssertTrue(search.waitForNonExistence(timeout: 5))
        XCTAssertEqual(removeButtons.count, exercisesBefore + 1)
        let added = removeButtons.element(boundBy: exercisesBefore)
        for _ in 0..<8 where !added.isHittable { app.swipeUp() }
        capture(named: "edit-saved-04-exercise-added")
        app.buttons["save-workout-edits"].tap()
        XCTAssertTrue(app.staticTexts["Workout saved"].waitForExistence(timeout: 5))
        capture(named: "edit-saved-05-recap")
        app.buttons["recap-done"].tap()
    }

    func test_captureWorkoutCompletionSaveError() {
        launch(appearance: "dark", extraArguments: ["--completion-fixture", "--completion-save-failure"])
        app.dismissOverlaysIfNeeded()
        app.tabBars.buttons["Train"].tap()
        let options = app.buttons["workout-options"]
        XCTAssertTrue(options.waitForExistence(timeout: 15))
        options.tap()
        app.buttons["Finish workout"].firstMatch.tap()
        let finish = app.buttons["confirm-finish-workout"]
        XCTAssertTrue(finish.waitForExistence(timeout: 10))
        reveal(finish)
        finish.tap()
        XCTAssertTrue(app.navigationBars["Save error"].waitForExistence(timeout: 10))
        capture(named: "completion-05-real-save-error")
        XCTAssertFalse(app.staticTexts["Workout saved"].exists)
        app.buttons["Retry"].tap()
        XCTAssertTrue(app.staticTexts["Workout saved"].waitForExistence(timeout: 10))
        capture(named: "completion-05b-retry-success")
        app.buttons["recap-done"].tap()
    }

    private func openCompletedFixture(appearance: String, arguments: [String] = []) {
        launch(appearance: appearance, extraArguments: ["--completion-fixture"] + arguments)
        app.dismissOverlaysIfNeeded()
        app.tabBars.buttons["Train"].tap()
        let options = app.buttons["workout-options"]
        XCTAssertTrue(options.waitForExistence(timeout: 15))
        options.tap()
        app.buttons["Finish workout"].firstMatch.tap()
        let finish = app.buttons["confirm-finish-workout"]
        XCTAssertTrue(finish.waitForExistence(timeout: 10))
        reveal(finish)
        finish.tap()
        XCTAssertTrue(app.staticTexts["Workout saved"].waitForExistence(timeout: 15))
    }

    func test_captureAllTabs() {
        launch(appearance: "dark")
        captureAllTabs(prefix: "dark")
    }

    /// Light mode is driven through the app's own `appDisplayMode` default —
    /// the same key `ThemeManager` reads — rather than the simulator's
    /// appearance, because that's the switch a user actually flips.
    func test_captureAllTabs_lightMode() {
        launch(appearance: "light")
        captureAllTabs(prefix: "light")
    }

    /// Every tab scrolled top to bottom, plus Profile and Settings, so a
    /// whole-app density review sees what sits below the fold — the
    /// all-tabs passes only grab each tab's first screen.
    func test_captureFullPages() {
        launch(appearance: "dark")
        captureFullPages(prefix: "full-dark")
    }

    func test_captureFullPages_lightMode() {
        launch(appearance: "light")
        captureFullPages(prefix: "full-light")
    }

    /// Largest accessibility content-size category. Anything that truncates,
    /// clips, or overlaps at this size is a layout bug, not a preference.
    func test_captureAllTabs_accessibilityTextSize() {
        launch(
            appearance: "dark",
            extraArguments: [
                "-UIPreferredContentSizeCategoryName",
                "UICTContentSizeCategoryAccessibilityXXXL",
            ]
        )
        captureAllTabs(prefix: "xxxl")
    }

    /// Today's plan on the Now card, then its Why sheet, in light, dark
    /// and the largest text size. `--day-plan-fixture` makes today a
    /// training day with no routine to start, so the card plans the day.
    func test_captureDayPlan() {
        let runs: [(name: String, appearance: String, arguments: [String])] = [
            ("light", "light", []),
            ("dark", "dark", []),
            ("xxxl-dark", "dark", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]),
        ]
        for run in runs {
            launch(appearance: run.appearance, extraArguments: ["--day-plan-fixture"] + run.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            // The row combines its texts into one label: "Next, Train chest, At 17:00".
            let row = app.buttons
                .matching(NSPredicate(format: "label CONTAINS 'Train ' OR label CONTAINS 'Easy cardio'"))
                .firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 10), "No plan row on the Now card at the fixture's pinned noon")
            reveal(row)
            capture(named: "dayplan-today-\(run.name)")
            row.tap()
            XCTAssertTrue(app.buttons["Build the session"].firstMatch.waitForExistence(timeout: 5))
            capture(named: "dayplan-why-\(run.name)")
            app.terminate()
        }
    }

    /// The Now card's done row naming tomorrow's routine, then the "Why?"
    /// sheet under a lighter-day row, in light, dark and the largest text
    /// size. `--day-done-fixture` leaves nothing today with Legs tomorrow;
    /// `--why-fixture` leaves only the lighter day's workout, at noon.
    func test_captureWhyAndTomorrow() {
        let runs: [(name: String, appearance: String, arguments: [String])] = [
            ("light", "light", []),
            ("dark", "dark", []),
            ("xxxl-dark", "dark", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]),
        ]
        for run in runs {
            launch(appearance: run.appearance, extraArguments: ["--day-done-fixture"] + run.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let done = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Likely tomorrow: Legs.'")).firstMatch
            XCTAssertTrue(done.waitForExistence(timeout: 10), "No tomorrow line in the Now card's done row")
            reveal(done)
            capture(named: "now-done-tomorrow-\(run.name)")
            app.terminate()

            launch(appearance: run.appearance, extraArguments: ["--why-fixture"] + run.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            // The label backs up the identifier, which a parent's
            // identifier would override.
            let why = app.buttons
                .matching(NSPredicate(format: "identifier == 'why-button' OR label BEGINSWITH 'Why: '"))
                .firstMatch
            XCTAssertTrue(why.waitForExistence(timeout: 10), "No Why? under the lighter-day row")
            reveal(why)
            capture(named: "why-lighter-row-\(run.name)")
            why.tap()
            XCTAssertTrue(app.buttons["Got it"].firstMatch.waitForExistence(timeout: 5), "The Why sheet didn't open")
            capture(named: "why-lighter-\(run.name)")
            app.terminate()
        }
    }

    /// The rest or walk row after two nights of higher resting heart
    /// rate and wrist temperature, and the Why sheet its tap opens, in
    /// light, dark and the largest text size. `--illness-rest-fixture`
    /// leaves only that row, at noon.
    func test_captureIllnessRest() {
        let runs: [(name: String, appearance: String, arguments: [String])] = [
            ("light", "light", []),
            ("dark", "dark", []),
            ("xxxl-dark", "dark", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]),
        ]
        for run in runs {
            launch(appearance: run.appearance, extraArguments: ["--illness-rest-fixture"] + run.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Rest or take an easy walk'")).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 10), "No rest or walk row on the Now card")
            reveal(row)
            capture(named: "illness-rest-row-\(run.name)")
            row.tap()
            XCTAssertTrue(app.buttons["Got it"].firstMatch.waitForExistence(timeout: 5), "The row's tap didn't open the Why sheet")
            capture(named: "illness-rest-why-\(run.name)")
            app.terminate()
        }
    }

    /// The "Why?" sheet under a lighter-day row after resting heart rate
    /// and wrist temperature rose together overnight, in light, dark and the
    /// largest text size. `--illness-fixture` leaves only that workout, at
    /// noon.
    func test_captureIllnessWhy() {
        let runs: [(name: String, appearance: String, arguments: [String])] = [
            ("light", "light", []),
            ("dark", "dark", []),
            ("xxxl-dark", "dark", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]),
        ]
        for run in runs {
            launch(appearance: run.appearance, extraArguments: ["--illness-fixture"] + run.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let why = app.buttons
                .matching(NSPredicate(format: "identifier == 'why-button' OR label BEGINSWITH 'Why: '"))
                .firstMatch
            XCTAssertTrue(why.waitForExistence(timeout: 10), "No Why? under the lighter-day row")
            reveal(why)
            capture(named: "illness-row-\(run.name)")
            why.tap()
            XCTAssertTrue(app.buttons["Got it"].firstMatch.waitForExistence(timeout: 5), "The Why sheet didn't open")
            capture(named: "illness-why-\(run.name)")
            app.terminate()
        }
    }

    /// The "Why?" sheet under a lighter-day row with the welcome line of
    /// the first weeks back, in light, dark and the largest text size.
    /// `--welcome-back-fixture` reads as 18 days off.
    func test_captureWelcomeBackWhy() {
        let runs: [(name: String, appearance: String, arguments: [String])] = [
            ("light", "light", []),
            ("dark", "dark", []),
            ("xxxl-dark", "dark", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]),
        ]
        for run in runs {
            launch(appearance: run.appearance, extraArguments: ["--why-fixture", "--welcome-back-fixture"] + run.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let why = app.buttons
                .matching(NSPredicate(format: "identifier == 'why-button' OR label BEGINSWITH 'Why: '"))
                .firstMatch
            XCTAssertTrue(why.waitForExistence(timeout: 10), "No Why? under the lighter-day row")
            reveal(why)
            why.tap()
            let line = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Welcome back after 18 days'")).firstMatch
            XCTAssertTrue(line.waitForExistence(timeout: 5), "No welcome line in the Why sheet")
            reveal(line)
            capture(named: "welcome-back-why-\(run.name)")
            app.terminate()
        }
    }

    /// The session builder's first exercise with its saved machine
    /// setting under it, reached from Today's plan, in light, dark and the
    /// largest text size. `--builder-note-fixture` gives the first built
    /// exercise a note; the simulator's chest must not be resting.
    func test_captureBuilderNote() {
        let runs: [(name: String, appearance: String, arguments: [String])] = [
            ("light", "light", []),
            ("dark", "dark", []),
            ("xxxl-dark", "dark", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]),
        ]
        for run in runs {
            launch(appearance: run.appearance, extraArguments: ["--day-plan-fixture", "--builder-note-fixture"] + run.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Train '")).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 10), "No plan row on the Now card at the fixture's pinned noon")
            reveal(row)
            row.tap()
            let build = app.buttons["Build the session"].firstMatch
            XCTAssertTrue(build.waitForExistence(timeout: 5))
            build.tap()
            let create = app.buttons["Create workout"].firstMatch
            XCTAssertTrue(create.waitForExistence(timeout: 15), "The builder opened without chest picked")
            create.tap()
            // The card reads as one element; the note is its value.
            let card = app.buttons.matching(NSPredicate(format: "value CONTAINS 'Seat 4'")).firstMatch
            reveal(card)
            capture(named: "builder-note-\(run.name)")
            app.terminate()
        }
    }

    /// The everyday package, in light, dark and the largest text size: a
    /// dive day's rest or walk row and its Why, the plan's Why with "Not
    /// today" and the short version, the Now card's welcome-back line, and
    /// Close the day asking whether everything was logged.
    /// `--dive-fixture` leaves only the dive's row, `--missed-days-fixture`
    /// three missed days, and `--close-day-fixture` only the close row at
    /// 21:00 with the question asked.
    func test_captureEverydayPackage() {
        let runs: [(name: String, appearance: String, arguments: [String])] = [
            ("light", "light", []),
            ("dark", "dark", []),
            ("xxxl-dark", "dark", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]),
        ]
        for run in runs {
            launch(appearance: run.appearance, extraArguments: ["--dive-fixture"] + run.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let dive = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Rest or take an easy walk'")).firstMatch
            XCTAssertTrue(dive.waitForExistence(timeout: 10), "No rest or walk row on the dive day's Now card")
            // Clear of the header and the tab bar, not just hittable, so
            // the row's "You dived today" shows at the largest size too.
            scrollOnScreen(dive)
            XCTAssertTrue(dive.label.contains("You dived today"), "The dive row's detail doesn't say why")
            capture(named: "everyday-dive-row-\(run.name)")
            dive.tap()
            XCTAssertTrue(app.buttons["Got it"].firstMatch.waitForExistence(timeout: 5), "The dive row's tap didn't open the Why sheet")
            let diveLine = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'You dived today.'")).firstMatch
            reveal(diveLine)
            capture(named: "everyday-dive-why-\(run.name)")
            app.terminate()

            launch(appearance: run.appearance, extraArguments: ["--day-plan-fixture"] + run.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let plan = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Train '")).firstMatch
            XCTAssertTrue(plan.waitForExistence(timeout: 10), "No plan row on the Now card at the fixture's pinned noon")
            reveal(plan)
            plan.tap()
            let notToday = app.buttons["Not today"].firstMatch
            XCTAssertTrue(notToday.waitForExistence(timeout: 5), "No Not today in the plan's Why sheet")
            reveal(notToday)
            reveal(app.buttons["Short, 20 min"].firstMatch)
            capture(named: "everyday-plan-why-choices-\(run.name)")
            app.terminate()

            launch(appearance: run.appearance, extraArguments: ["--day-done-fixture", "--missed-days-fixture"] + run.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let welcome = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Count the last 3 days as paused?'")).firstMatch
            XCTAssertTrue(welcome.waitForExistence(timeout: 10), "No welcome-back line on the Now card")
            // Its last row, above the tab bar, so the whole line shows.
            scrollOnScreen(app.buttons["welcome-back-dismiss"].firstMatch)
            capture(named: "everyday-welcome-back-\(run.name)")
            app.terminate()

            launch(appearance: run.appearance, extraArguments: ["--close-day-fixture"] + run.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let close = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Close the day'")).firstMatch
            XCTAssertTrue(close.waitForExistence(timeout: 10), "No Close the day row at the fixture's pinned 21:00")
            reveal(close)
            close.tap()
            let loggedAll = app.buttons["close-day-logged-all"].firstMatch
            XCTAssertTrue(loggedAll.waitForExistence(timeout: 5), "Close the day didn't ask whether everything was logged")
            reveal(loggedAll)
            capture(named: "everyday-close-day-question-\(run.name)")
            app.terminate()
        }
    }

    /// Today's wins with two wins the user added and the evening's Close
    /// the day, then the close opening on those wins in one line and "One
    /// good thing today" with a win picked, in English and Swedish.
    /// `--wins-fixture` seeds the wins, pins the card at 21:00 and
    /// asks for the one good thing whatever the weekday.
    func test_captureTodayWins() {
        let swedish = ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"]
        let runs: [(name: String, appearance: String, arguments: [String])] = [
            ("light", "light", []),
            ("dark", "dark", []),
            ("sv-light", "light", swedish),
        ]
        for run in runs {
            launch(appearance: run.appearance, extraArguments: ["--wins-fixture"] + run.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            captureCard("wins-card", named: "today-wins-\(run.name)")
            let close = app.buttons["wins-close-day"].firstMatch
            reveal(close)
            close.tap()
            let wins = app.descendants(matching: .any)["close-day-wins"].firstMatch
            XCTAssertTrue(wins.waitForExistence(timeout: 5), "The close didn't open on today's wins")
            capture(named: "today-wins-close-\(run.name)")
            // A win picked as the good thing, so the capture shows the
            // filled field and the selected chip.
            let suggestion = app.buttons["close-day-good-thing-suggestion"].firstMatch
            XCTAssertTrue(suggestion.waitForExistence(timeout: 5), "No suggestion chip under the good-thing field")
            reveal(suggestion)
            suggestion.tap()
            XCTAssertTrue(suggestion.isSelected, "The tapped suggestion didn't show as picked")
            capture(named: "today-wins-good-thing-\(run.name)")
            app.terminate()
        }
    }

    /// The day's result after Close the day: the score page once a tap
    /// skips its reveal to the end, then the review card below it, in
    /// English dark and Swedish light. `--wins-fixture` pins the card at
    /// 21:00 and seeds eight closed days before today to compare with.
    func test_captureDayResult() {
        let swedish = ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"]
        let runs: [(name: String, appearance: String, arguments: [String])] = [
            ("dark", "dark", []),
            ("sv-light", "light", swedish),
        ]
        for run in runs {
            launch(appearance: run.appearance, extraArguments: ["--wins-fixture"] + run.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            tapRevealed(app.buttons["wins-close-day"].firstMatch)
            let save = app.buttons["close-day-save"].firstMatch
            XCTAssertTrue(save.waitForExistence(timeout: 5), "The close didn't open")
            save.tap()
            let result = app.descendants(matching: .any)["day-result"].firstMatch
            XCTAssertTrue(result.waitForExistence(timeout: 5), "Close the day didn't show the day's result")
            result.tap()
            XCTAssertTrue(app.buttons["day-result-done"].firstMatch.waitForExistence(timeout: 5), "The result has no Done")
            capture(named: "day-result-\(run.name)")
            let review = app.descendants(matching: .any)["day-result-review"].firstMatch
            XCTAssertTrue(review.waitForExistence(timeout: 5), "The result has no review card")
            reveal(review)
            capture(named: "day-result-review-\(run.name)")
            app.terminate()
        }
    }

    /// The week's plan in the weekly check-in: last week's plan offered to
    /// keep, then a new plan taken through its four taps (goal, doable,
    /// obstacle, if-then), and the plan's line on Today's wins card.
    /// `--weekly-plan-fixture` seeds last week's plan, shows the check-in
    /// whatever the weekday and the if-then whatever the hour.
    func test_captureWeeklyPlan() {
        for appearance in ["light", "dark"] {
            launch(appearance: appearance, extraArguments: ["--weekly-plan-fixture"])
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            captureCard("weekly-plan-step", named: "weekly-plan-keep-\(appearance)")

            tapRevealed(app.buttons["weekly-plan-new"].firstMatch)
            let wishes = app.descendants(matching: .any)["weekly-plan-wishes"].firstMatch
            XCTAssertTrue(wishes.waitForExistence(timeout: 5), "No goals to pick from")
            reveal(wishes)
            capture(named: "weekly-plan-wish-\(appearance)")
            tapRevealed(wishes.buttons.firstMatch)
            tapRevealed(app.buttons["weekly-plan-doable"].firstMatch)
            let obstacles = app.descendants(matching: .any)["weekly-plan-obstacles"].firstMatch
            XCTAssertTrue(obstacles.waitForExistence(timeout: 5), "No obstacles to pick from")
            tapRevealed(obstacles.buttons.firstMatch)
            let option = app.buttons["weekly-plan-option-0"].firstMatch
            reveal(option)
            capture(named: "weekly-plan-if-then-\(appearance)")
            option.tap()
            XCTAssertTrue(app.descendants(matching: .any)["weekly-plan-summary"].firstMatch.waitForExistence(timeout: 5),
                          "The plan wasn't saved")

            scrollToTop()
            let line = app.descendants(matching: .any)["wins-week-plan"].firstMatch
            XCTAssertTrue(findByScrolling(line), "The wins card has no line for the week's plan")
            captureCard("wins-card", named: "weekly-plan-wins-\(appearance)")
            app.terminate()
        }
    }

    private func tapRevealed(_ element: XCUIElement) {
        reveal(element)
        element.tap()
    }

    /// The kind check-in: yesterday's self-compassion line and the low-mood
    /// support card on Today, the check-in with two feeling words named,
    /// and Profile's "Need support?" sheet. `--kind-fixture` seeds the
    /// words, puts the line on Today ahead of recovery and sleep, and shows
    /// the support card.
    func test_captureKindCheckIn() {
        for appearance in ["light", "dark"] {
            launch(appearance: appearance, extraArguments: ["--kind-fixture"])
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            captureCard("coaching-card", named: "kind-line-\(appearance)")
            captureCard("low-mood-support", named: "kind-support-card-\(appearance)")

            let checkIn = app.buttons["daily-check-in-card"].firstMatch
            if findByScrolling(checkIn) {
                let midline = app.windows.firstMatch.frame.midY
                drag(by: midline - checkIn.frame.midY)
                checkIn.tap()
                let words = app.descendants(matching: .any)["feeling-words"].firstMatch
                XCTAssertTrue(words.waitForExistence(timeout: 5), "The check-in didn't show the feeling words")
                reveal(words)
                capture(named: "kind-check-in-\(appearance)")
                closeSheet("Cancel")
            }

            scrollToTop()
            let profile = app.buttons["open-profile"].firstMatch
            XCTAssertTrue(profile.waitForExistence(timeout: 10))
            profile.tap()
            let support = app.buttons["profile-support"].firstMatch
            XCTAssertTrue(findByScrolling(support), "Profile has no Need support? row")
            support.tap()
            let resources = app.descendants(matching: .any)["support-resources"].firstMatch
            XCTAssertTrue(resources.waitForExistence(timeout: 5), "The support sheet didn't open")
            capture(named: "kind-support-sheet-\(appearance)")
            app.terminate()
        }
    }

    /// Rest and recovery: the close after a late shift, last night's note
    /// on the morning's Now card, the minimum day's own part, leftover
    /// boxes after a serving, the next blood test and the Away kit.
    func test_captureRestPackage() {
        let runs: [(name: String, appearance: String, arguments: [String])] = [
            ("light", "light", []),
            ("dark", "dark", []),
            ("xxxl-dark", "dark", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]),
        ]
        for run in runs {
            launch(appearance: run.appearance, extraArguments: ["--close-day-fixture", "--late-shift-fixture"] + run.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let close = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Close the day'")).firstMatch
            XCTAssertTrue(close.waitForExistence(timeout: 10), "No Close the day row at the fixture's pinned 21:00")
            reveal(close)
            close.tap()
            let shortRest = app.staticTexts["close-day-short-rest"].firstMatch
            XCTAssertTrue(shortRest.waitForExistence(timeout: 5), "No short-rest line between tonight's late shift and tomorrow's early one")
            reveal(shortRest)
            capture(named: "restpack-close-day-short-rest-\(run.name)")
            // The field's footnote, so its header and the field show above it.
            reveal(app.staticTexts["It's the first thing in Now tomorrow morning."].firstMatch)
            capture(named: "restpack-close-day-carry-over-\(run.name)")
            app.terminate()

            launch(appearance: run.appearance, extraArguments: ["--carry-over-fixture"] + run.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            // `DayPlanFixture.carryOverNote`, at the fixture's pinned 08:00.
            let note = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Call the dentist'")).firstMatch
            XCTAssertTrue(note.waitForExistence(timeout: 10), "No carry-over row on the morning's Now card")
            scrollOnScreen(note)
            XCTAssertTrue(note.label.contains("From last night"), "The carry-over row's detail doesn't say where it came from")
            capture(named: "restpack-carry-over-row-\(run.name)")
            app.terminate()

            launch(appearance: run.appearance, extraArguments: run.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let minimum = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Minimum day'")).firstMatch
            XCTAssertTrue(minimum.waitForExistence(timeout: 10), "No Minimum day tile on Today")
            reveal(minimum)
            minimum.tap()
            let ownPart = app.staticTexts["Your own part"].firstMatch
            XCTAssertTrue(ownPart.waitForExistence(timeout: 5), "No own part row with the demo's active protocols")
            reveal(ownPart)
            capture(named: "restpack-minimum-day-own-part-\(run.name)")
            let picker = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Your own part'")).firstMatch
            if picker.waitForExistence(timeout: 3) {
                picker.tap()
                if app.buttons["Your medicine"].firstMatch.waitForExistence(timeout: 3) {
                    capture(named: "restpack-minimum-day-own-part-menu-\(run.name)")
                }
            }
            app.terminate()

            launch(appearance: run.appearance, extraArguments: ["--recipe-fixture", "prep-meatballs-cream-sauce"] + run.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            openRecipe(named: "Meatballs in cream sauce with potatoes")
            let log = app.buttons["Log 1 serving"].firstMatch
            XCTAssertTrue(log.waitForExistence(timeout: 5), "No Log 1 serving on the recipe")
            log.tap()
            // Four servings cooked, one eaten.
            let offer = app.staticTexts["Save 3 as boxes?"].firstMatch
            XCTAssertTrue(offer.waitForExistence(timeout: 5), "Logging a serving didn't offer the leftovers as boxes")
            capture(named: "restpack-leftover-boxes-\(run.name)")
            app.terminate()

            launch(appearance: run.appearance, extraArguments: run.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let biology = app.tabBars.buttons["Biology"]
            XCTAssertTrue(biology.waitForExistence(timeout: 10))
            biology.tap()
            app.dismissOverlaysIfNeeded()
            let labs = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Labs'")).firstMatch
            // A fast swipe flings past the row at AX sizes; slow swipes
            // move about half a screen each.
            XCTAssertTrue(labs.waitForExistence(timeout: 10))
            let window = app.windows.firstMatch.frame
            for _ in 0..<15 where labs.frame.maxY > window.maxY - 120 {
                app.swipeUp(velocity: .slow)
            }
            labs.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            let nextTest = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Next blood test'")).firstMatch
            // Light and dark prove the line; at AX sizes the Labs row can
            // sit under the tab bar, so capture whatever the tap reached.
            if run.arguments.isEmpty {
                XCTAssertTrue(nextTest.waitForExistence(timeout: 10), "No next blood test line under the demo's lab draws")
                reveal(nextTest)
            } else if nextTest.waitForExistence(timeout: 10) {
                reveal(nextTest)
            }
            capture(named: "restpack-labs-next-test-\(run.name)")
            app.terminate()

            launch(appearance: run.appearance, extraArguments: ["-equipmentProfile.location.v1", "gym"] + run.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let train = app.tabBars.buttons["Train"]
            XCTAssertTrue(train.waitForExistence(timeout: 10))
            train.tap()
            app.dismissOverlaysIfNeeded()
            discardLeftoverWorkout()
            let plan = app.buttons["Plan a workout"].firstMatch
            // Slow swipes: a fast one can fling past the button at AX sizes.
            for _ in 0..<14 where !(plan.exists && plan.isHittable) {
                app.swipeUp(velocity: .slow)
            }
            XCTAssertTrue(plan.isHittable)
            plan.tap()
            XCTAssertTrue(app.navigationBars["Plan a workout"].waitForExistence(timeout: 10))
            if run.arguments.isEmpty {
                let away = app.buttons["Away"].firstMatch
                reveal(away)
                capture(named: "restpack-kit-gym-\(run.name)")
                away.tap()
                XCTAssertTrue(away.isSelected, "Away didn't become the session builder's place")
            } else {
                // At AX sizes the place is a menu showing only the current one.
                let place = app.buttons["Where you train"].firstMatch
                reveal(place)
                capture(named: "restpack-kit-gym-\(run.name)")
                place.tap()
                let away = app.buttons["Away"].firstMatch
                XCTAssertTrue(away.waitForExistence(timeout: 5))
                away.tap()
                XCTAssertTrue(place.waitForExistence(timeout: 5))
            }
            capture(named: "restpack-kit-away-\(run.name)")
            app.terminate()
        }
    }

    /// A fresh install's first screen. The saved-page key is pinned to 0
    /// so a page left over from another run cannot resume onboarding
    /// mid-flow.
    func test_captureOnboarding() {
        launchFreshInstall(onboardingPage: 0)
        XCTAssertTrue(app.buttons["Let's go"].waitForExistence(timeout: 15), "Onboarding welcome page missing")
        capture(named: "onboarding-01-Welcome")
    }

    /// TrialOfferView is a Guideline 3.1.2 purchase surface. Onboarding
    /// resumes from its saved page, so this starts on the plan page
    /// (`OnboardingStep.plan`, raw value 7) and opens the offer from there.
    func test_captureTrialOffer() throws {
        try XCTSkipUnless(Self.paywallEnabled, "The paywall is switched off, so onboarding skips the trial offer")
        launchFreshInstall(onboardingPage: 7)
        let startPlan = app.buttons["Start my plan"]
        XCTAssertTrue(startPlan.waitForExistence(timeout: 15), "Onboarding plan page missing")
        startPlan.tap()

        let reassurance = app.descendants(matching: .any)["Private by design. No ads, no tracking. Cancel anytime."]
        XCTAssertTrue(reassurance.waitForExistence(timeout: 10), "Trial offer did not appear")
        app.dismissOverlaysIfNeeded()
        capture(named: "onboarding-02-TrialOffer")
    }

    /// Real app navigation and set edits, captured on the remote iOS simulator.
    func test_captureWorkoutFocus() {
        for appearance in ["light", "dark"] {
            launch(appearance: appearance)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20))
            app.dismissOverlaysIfNeeded()
            let train = app.tabBars.buttons["Train"]
            XCTAssertTrue(train.waitForExistence(timeout: 10))
            train.tap()
            app.dismissOverlaysIfNeeded()
            discardLeftoverWorkout()
            let start = app.buttons["Empty workout"]
            reveal(start)
            start.tap()
            let add = app.buttons["Add exercise"].firstMatch
            XCTAssertTrue(add.waitForExistence(timeout: 10))
            add.tap()
            let search = app.searchFields.firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 10))
            search.tap()
            search.typeText("Incline Dumbbell Press")
            let exercise = app.staticTexts["Incline Dumbbell Press"].firstMatch
            XCTAssertTrue(exercise.waitForExistence(timeout: 10))
            exercise.tap()
            let commit = app.buttons["Add (1)"]
            XCTAssertTrue(commit.waitForExistence(timeout: 5))
            commit.tap()
            let addSet = app.buttons["Add set"]
            XCTAssertTrue(addSet.waitForExistence(timeout: 10))
            for _ in 0..<3 { reveal(addSet); addSet.tap() }
            // Only the first set is typed: the rest take its load by
            // carry-forward, and replacing a carried value is where the
            // simulator's text selection kept failing.
            replaceField("workout-weight-1", with: "22.5")
            replaceField("workout-reps-1", with: "10")
            let first = app.buttons["workout-complete-1"]
            reveal(first)
            first.tap()
            let skip = app.buttons["Skip"]
            XCTAssertTrue(skip.waitForExistence(timeout: 5))
            let undo = app.buttons["workout-undo-rest-set"]
            reveal(undo)
            undo.tap()
            XCTAssertFalse(skip.exists)
            reveal(first)
            first.tap()
            XCTAssertTrue(skip.waitForExistence(timeout: 5))
            reveal(skip)
            skip.tap()
            scrollToTop()
            capture(named: "incline-\(appearance)-01-logging")

            let thirdWeight = app.buttons["workout-weight-3"]
            reveal(thirdWeight)
            thirdWeight.tap()
            let pickerDone = app.buttons["set-picker-done"]
            XCTAssertTrue(pickerDone.waitForExistence(timeout: 5))
            app.buttons["set-picker-reps-up"].tap()
            capture(named: "incline-\(appearance)-01b-picker")
            pickerDone.tap()
            XCTAssertEqual(app.buttons["workout-reps-3"].value as? String, "9 reps")

            let second = app.buttons["workout-complete-2"]
            reveal(second)
            second.tap()
            // The progress line answers the set for a few seconds only.
            capture(named: "incline-\(appearance)-02a-reward")
            XCTAssertTrue(skip.waitForExistence(timeout: 5))
            scrollToTop()
            capture(named: "incline-\(appearance)-02-rest")

            app.buttons["Pause workout"].tap()
            capture(named: "incline-\(appearance)-03-paused")
            discardActiveWorkout()
            app.terminate()
        }
    }

    /// The bar | dumbbells switch on the workout card: bench press on the
    /// bar, one tap to dumbbell bench, one tap back.
    func test_captureKitToggle() {
        let runs: [(name: String, appearance: String, extra: [String], words: [String: String])] = [
            ("en-light", "light", [], [
                "Train": "Train", "Empty workout": "Empty workout", "Add exercise": "Add exercise",
                "Add (1)": "Add (1)", "Add set": "Add set",
                "search": "Barbell Bench Press", "bench": "Barbell Bench Press (Medium Grip)",
            ]),
            ("sv-dark", "dark", ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"], [
                "Train": "Träning", "Empty workout": "Tomt pass", "Add exercise": "Lägg till övning",
                "Add (1)": "Lägg till (1)", "Add set": "Lägg till set",
                "search": "Bänkpress med skivstång", "bench": "Bänkpress med skivstång (medelbrett grepp)",
            ]),
        ]
        for run in runs {
            launch(appearance: run.appearance, extraArguments: run.extra)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20))
            app.dismissOverlaysIfNeeded()
            let train = app.tabBars.buttons[run.words["Train"]!]
            XCTAssertTrue(train.waitForExistence(timeout: 10))
            train.tap()
            app.dismissOverlaysIfNeeded()
            discardLeftoverWorkout()
            let start = app.buttons[run.words["Empty workout"]!]
            reveal(start)
            start.tap()
            let add = app.buttons[run.words["Add exercise"]!].firstMatch
            XCTAssertTrue(add.waitForExistence(timeout: 10))
            add.tap()
            let search = app.searchFields.firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 10))
            search.tap()
            search.typeText(run.words["search"]!)
            let exercise = app.staticTexts[run.words["bench"]!].firstMatch
            XCTAssertTrue(exercise.waitForExistence(timeout: 10))
            exercise.tap()
            let commit = app.buttons[run.words["Add (1)"]!]
            XCTAssertTrue(commit.waitForExistence(timeout: 5))
            commit.tap()
            let addSet = app.buttons[run.words["Add set"]!]
            XCTAssertTrue(addSet.waitForExistence(timeout: 10))
            for _ in 0..<2 { reveal(addSet); addSet.tap() }
            replaceField("workout-weight-1", with: "60")
            replaceField("workout-reps-1", with: "8")
            let toggle = app.buttons["workout-kit-toggle"]
            reveal(toggle)
            Thread.sleep(forTimeInterval: 0.6)
            capture(named: "kit-\(run.name)-01-bar")
            toggle.tap()
            Thread.sleep(forTimeInterval: 0.8)
            capture(named: "kit-\(run.name)-02-dumbbells")
            toggle.tap()
            Thread.sleep(forTimeInterval: 0.8)
            capture(named: "kit-\(run.name)-03-back")
            // The discard helper finds its buttons by English label, so the
            // English run goes first and cleans up; the Swedish one, last,
            // just ends.
            if run.extra.isEmpty { discardActiveWorkout() }
            app.terminate()
        }
    }

    /// The set picker on a plate-loaded bar: wheels, a plate step up from
    /// 60 kg, and the keyboard fallback.
    func test_captureSetPicker() {
        for appearance in ["dark", "light"] {
            launch(appearance: appearance)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20))
            app.dismissOverlaysIfNeeded()
            let train = app.tabBars.buttons["Train"]
            XCTAssertTrue(train.waitForExistence(timeout: 10))
            train.tap()
            app.dismissOverlaysIfNeeded()
            discardLeftoverWorkout()
            let start = app.buttons["Empty workout"]
            reveal(start)
            start.tap()
            let add = app.buttons["Add exercise"].firstMatch
            XCTAssertTrue(add.waitForExistence(timeout: 10))
            add.tap()
            let search = app.searchFields.firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 10))
            search.tap()
            search.typeText("Barbell Bench Press - Medium Grip")
            let exercise = app.staticTexts[Self.benchDisplay].firstMatch
            XCTAssertTrue(exercise.waitForExistence(timeout: 10))
            exercise.tap()
            let commit = app.buttons["Add (1)"]
            XCTAssertTrue(commit.waitForExistence(timeout: 5))
            commit.tap()
            replaceField("workout-weight-1", with: "60")
            replaceField("workout-reps-1", with: "8")

            let weight = app.buttons["workout-weight-1"]
            reveal(weight)
            let before = weight.value as? String ?? ""
            weight.tap()
            let done = app.buttons["set-picker-done"]
            XCTAssertTrue(done.waitForExistence(timeout: 5))
            capture(named: "picker-\(appearance)-01-wheels")
            app.buttons["set-picker-weight-up"].tap()
            capture(named: "picker-\(appearance)-02-plate-step")
            app.buttons["set-picker-type"].tap()
            XCTAssertTrue(app.textFields["set-picker-weight-field"].waitForExistence(timeout: 5))
            capture(named: "picker-\(appearance)-03-keyboard")
            done.tap()
            let stepped = weight.value as? String ?? ""
            // One plate step up: 62.5 kg, or 65 lb when the simulator's region uses pounds.
            XCTAssertTrue(stepped.hasPrefix("62.5 ") || stepped.hasPrefix("65 "), "before \(before), after \(stepped)")
            discardActiveWorkout()
            app.terminate()
        }
    }


    /// A timed hold in the live workout: a tuck front lever (a static
    /// exercise, so it opens as a 20 s hold), the idle row, the get-ready
    /// count, the count-up running, the logged hold, the seconds wheel and
    /// the "Hurt a joint" flag. Light, dark and the largest accessibility text size.
    /// Calisthenics on Train: the invite card, the three intro pages, the
    /// card after the intro, and every ladder in the skills sheet.
    func test_captureCalisthenics() {
        let runs: [(name: String, appearance: String, extra: [String])] = [
            ("light", "light", []),
            ("dark", "dark", []),
            ("xxxl", "dark", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]),
        ]
        for run in runs {
            launch(appearance: run.appearance, extraArguments: run.extra)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20))
            app.dismissOverlaysIfNeeded()
            let train = app.tabBars.buttons["Train"]
            XCTAssertTrue(train.waitForExistence(timeout: 10))
            train.tap()
            app.dismissOverlaysIfNeeded()
            discardLeftoverWorkout()
            turnOffCalisthenicsIfOn()

            let invite = app.buttons["calisthenics-invite"]
            reveal(invite)
            capture(named: "cali-\(run.name)-01-invite")
            invite.tap()
            let next = app.buttons["calisthenics-intro-next"]
            XCTAssertTrue(next.waitForExistence(timeout: 10))
            capture(named: "cali-\(run.name)-02-goals")
            next.tap()
            Thread.sleep(forTimeInterval: 0.8)
            capture(named: "cali-\(run.name)-03-levels")
            next.tap()
            Thread.sleep(forTimeInterval: 0.8)
            capture(named: "cali-\(run.name)-04-layout")
            next.tap()

            let card = app.buttons["calisthenics-card"]
            XCTAssertTrue(card.waitForExistence(timeout: 10))
            reveal(card)
            capture(named: "cali-\(run.name)-05-card")
            card.tap()
            let start = app.buttons["calisthenics-skills-start"]
            XCTAssertTrue(start.waitForExistence(timeout: 10))
            Thread.sleep(forTimeInterval: 1.5)
            capture(named: "cali-\(run.name)-06-skills")
            app.swipeUp()
            capture(named: "cali-\(run.name)-07-strength")
            start.tap()
            let addSet = app.buttons["Add set"].firstMatch
            XCTAssertTrue(addSet.waitForExistence(timeout: 10))
            capture(named: "cali-\(run.name)-08-workout")
            discardActiveWorkout()
            app.terminate()
        }
    }

    /// A calisthenics-only user's row on the Now card, naming the step
    /// the session opens with, and its "Why?", in light, dark and the
    /// largest text size.
    func test_captureCalisthenicsDayPlan() {
        let runs: [(name: String, appearance: String, arguments: [String])] = [
            ("light", "light", []),
            ("dark", "dark", []),
            ("xxxl-dark", "dark", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]),
        ]
        for run in runs {
            launch(appearance: run.appearance, extraArguments: ["--calisthenics-day-fixture"] + run.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Tuck Front Lever'")).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 10), "No calisthenics row on the Now card")
            reveal(row)
            capture(named: "cali-now-row-\(run.name)")
            let why = app.buttons
                .matching(NSPredicate(format: "identifier == 'why-button' OR label BEGINSWITH 'Why: '"))
                .firstMatch
            XCTAssertTrue(why.waitForExistence(timeout: 10), "No Why? under the calisthenics row")
            why.tap()
            XCTAssertTrue(app.buttons["Got it"].firstMatch.waitForExistence(timeout: 5), "The Why sheet didn't open")
            capture(named: "cali-now-why-\(run.name)")
            app.terminate()
        }
    }

    /// A previous run's intro may have stuck: turn it off from the sheet's
    /// options so the invite card shows.
    private func turnOffCalisthenicsIfOn() {
        let card = app.buttons["calisthenics-card"]
        guard card.waitForExistence(timeout: 3) else { return }
        reveal(card)
        card.tap()
        let options = app.buttons["Options"]
        XCTAssertTrue(options.waitForExistence(timeout: 10))
        options.tap()
        let off = app.buttons["Turn off calisthenics"]
        XCTAssertTrue(off.waitForExistence(timeout: 5))
        off.tap()
    }

    func test_captureHoldLogging() {
        let runs: [(name: String, appearance: String, extra: [String])] = [
            ("light", "light", []),
            ("dark", "dark", []),
            ("xxxl", "dark", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]),
        ]
        for run in runs {
            launch(appearance: run.appearance, extraArguments: run.extra)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20))
            app.dismissOverlaysIfNeeded()
            let train = app.tabBars.buttons["Train"]
            XCTAssertTrue(train.waitForExistence(timeout: 10))
            train.tap()
            app.dismissOverlaysIfNeeded()
            discardLeftoverWorkout()
            let start = app.buttons["Empty workout"]
            reveal(start)
            start.tap()
            let add = app.buttons["Add exercise"].firstMatch
            XCTAssertTrue(add.waitForExistence(timeout: 10))
            add.tap()
            let search = app.searchFields.firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 10))
            search.tap()
            search.typeText("Tuck Front Lever")
            let exercise = app.staticTexts["Tuck Front Lever"].firstMatch
            XCTAssertTrue(exercise.waitForExistence(timeout: 10))
            exercise.tap()
            let commit = app.buttons["Add (1)"]
            XCTAssertTrue(commit.waitForExistence(timeout: 5))
            commit.tap()
            let addSet = app.buttons["Add set"]
            XCTAssertTrue(addSet.waitForExistence(timeout: 10))
            reveal(addSet)
            addSet.tap()

            let hold = app.buttons["workout-hold-1"]
            reveal(hold)
            capture(named: "hold-\(run.name)-01-idle")

            hold.tap()
            Thread.sleep(forTimeInterval: 2.5)
            capture(named: "hold-\(run.name)-02-get-ready")
            // Past the five-second get-ready count and into the hold.
            Thread.sleep(forTimeInterval: 6)
            capture(named: "hold-\(run.name)-02-running")
            reveal(hold)
            hold.tap()
            let first = app.buttons["workout-complete-1"]
            XCTAssertEqual(first.label, "Set 1 complete")
            capture(named: "hold-\(run.name)-03-logged")

            let seconds = app.buttons["workout-seconds-2"]
            reveal(seconds)
            seconds.tap()
            let done = app.buttons["set-picker-done"]
            XCTAssertTrue(done.waitForExistence(timeout: 5))
            capture(named: "hold-\(run.name)-04-wheel")
            done.tap()

            let options = app.buttons["Options for set 1"]
            scrollOnScreen(options)
            options.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            let hurt = app.descendants(matching: .any)["Hurt a joint"].firstMatch
            XCTAssertTrue(hurt.waitForExistence(timeout: 5))
            hurt.tap()
            XCTAssertEqual(options.value as? String, "Joint pain marked")
            capture(named: "hold-\(run.name)-05-pain")
            discardActiveWorkout()
            app.terminate()
        }
    }

    /// The live muscle progress card under the set panel: two lifts, the
    /// first one two sets in, so the map, percentage and bars all show.
    func test_captureWorkoutMuscleProgress() {
        for appearance in ["light", "dark"] {
            launch(appearance: appearance)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20))
            app.dismissOverlaysIfNeeded()
            let train = app.tabBars.buttons["Train"]
            XCTAssertTrue(train.waitForExistence(timeout: 10))
            train.tap()
            app.dismissOverlaysIfNeeded()
            discardLeftoverWorkout()
            let start = app.buttons["Empty workout"]
            reveal(start)
            start.tap()
            let add = app.buttons["Add exercise"].firstMatch
            XCTAssertTrue(add.waitForExistence(timeout: 10))
            add.tap()
            addExercise("Dumbbell Bicep Curl")
            app.buttons["workout-options"].tap()
            let addMore = app.buttons["Add exercise"].firstMatch
            XCTAssertTrue(addMore.waitForExistence(timeout: 5))
            addMore.tap()
            addExercise("Incline Dumbbell Press")
            let addSet = app.buttons["Add set"]
            XCTAssertTrue(addSet.waitForExistence(timeout: 10))
            for _ in 0..<2 { reveal(addSet); addSet.tap() }
            for index in 1...3 {
                replaceField("workout-weight-\(index)", with: "25")
                replaceField("workout-reps-\(index)", with: "10")
            }
            let skip = app.buttons["Skip"]
            for index in 1...2 {
                let complete = app.buttons["workout-complete-\(index)"]
                reveal(complete)
                complete.tap()
                XCTAssertTrue(skip.waitForExistence(timeout: 5))
                reveal(skip)
                skip.tap()
            }
            let header = app.staticTexts["Muscles this workout"]
            reveal(header)
            capture(named: "muscle-progress-\(appearance)-01-map")
            app.swipeUp()
            capture(named: "muscle-progress-\(appearance)-02-bars")
            discardActiveWorkout()
            app.terminate()
        }
    }

    private func addExercise(_ name: String) {
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText(name)
        let exercise = app.staticTexts[name].firstMatch
        XCTAssertTrue(exercise.waitForExistence(timeout: 10))
        exercise.tap()
        let commit = app.buttons["Add (1)"]
        XCTAssertTrue(commit.waitForExistence(timeout: 5))
        commit.tap()
    }

    func test_capturePremiumTrainingContinuity() {
        launch(appearance: "dark")
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20))
        app.dismissOverlaysIfNeeded()
        app.tabBars.buttons["Train"].tap()
        app.dismissOverlaysIfNeeded()
        discardLeftoverWorkout()
        app.buttons["Exercises"].firstMatch.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("Incline Dumbbell Press")
        let exercise = app.staticTexts["Incline Dumbbell Press"].firstMatch
        XCTAssertTrue(exercise.waitForExistence(timeout: 10))
        capture(named: "premium-01-library")
        exercise.tap()
        capture(named: "premium-02-exercise-detail")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["Routines"].firstMatch.tap()
        app.buttons["Exercises"].firstMatch.tap()
        XCTAssertEqual(app.searchFields.firstMatch.value as? String, "Incline Dumbbell Press")
        XCTAssertTrue(exercise.exists)
        capture(named: "premium-03-restored-search")
        app.buttons["Overview"].firstMatch.tap()
        scrollToTop()
        capture(named: "premium-04-overview")
        let trends = app.buttons["training-trends-disclosure"]
        reveal(trends)
        trends.tap()
        capture(named: "premium-05-training-trends")
    }

    /// Apple Health workouts in the history: a dive Health typed, one it
    /// left as a plain "Workout", the type picker, and the row after the
    /// pick. The fixture clears earlier picks at launch, so reruns start clean.
    func test_captureWorkoutTypes() {
        for appearance in ["dark", "light"] {
            launch(appearance: appearance, extraArguments: ["--health-workouts-fixture"])
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20))
            app.dismissOverlaysIfNeeded()
            // The fixture opens Train on the workout history.
            app.tabBars.buttons["Train"].tap()
            app.dismissOverlaysIfNeeded()
            let untyped = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Choose type")).firstMatch
            XCTAssertTrue(untyped.waitForExistence(timeout: 10), app.debugDescription)
            capture(named: "types-\(appearance)-01-history")
            untyped.tap()
            let typeMenu = app.buttons["workout-type-menu"]
            XCTAssertTrue(typeMenu.waitForExistence(timeout: 5))
            capture(named: "types-\(appearance)-02-sheet")
            let logLifts = app.buttons["log-health-workout-exercises"]
            XCTAssertTrue(logLifts.exists, "An untyped Watch workout offers Log exercises")
            logLifts.tap()
            let editorCancel = app.buttons["Cancel"].firstMatch
            XCTAssertTrue(editorCancel.waitForExistence(timeout: 5))
            capture(named: "types-\(appearance)-02b-log-lifts")
            // The untouched draft closes without a discard prompt.
            editorCancel.tap()
            XCTAssertTrue(typeMenu.waitForExistence(timeout: 5))
            typeMenu.tap()
            // A menu's picker option is a button or a menu item by iOS
            // version; rows behind the sheet only carry "Diving" in a
            // longer combined label, so an exact label match is the option.
            let diving = app.descendants(matching: .any)
                .matching(NSPredicate(format: "label == %@ AND (elementType == %d OR elementType == %d)",
                                      "Diving", XCUIElement.ElementType.button.rawValue,
                                      XCUIElement.ElementType.menuItem.rawValue))
                .firstMatch
            XCTAssertTrue(diving.waitForExistence(timeout: 5))
            capture(named: "types-\(appearance)-03-menu")
            diving.tap()
            capture(named: "types-\(appearance)-04-picked")
            app.buttons["Done"].firstMatch.tap()
            capture(named: "types-\(appearance)-05-history-after")
            app.terminate()
        }
    }

    /// A dive from Health with its depth profile and water temperature.
    func test_captureDiveProfile() {
        for appearance in ["dark", "light"] {
            launch(appearance: appearance, extraArguments: ["--health-workouts-fixture"])
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20))
            app.dismissOverlaysIfNeeded()
            app.tabBars.buttons["Train"].tap()
            app.dismissOverlaysIfNeeded()
            let dive = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Diving")).firstMatch
            XCTAssertTrue(dive.waitForExistence(timeout: 10), app.debugDescription)
            dive.tap()
            XCTAssertTrue(app.buttons["workout-type-menu"].waitForExistence(timeout: 5))
            Thread.sleep(forTimeInterval: 1.0)
            app.swipeUp()
            Thread.sleep(forTimeInterval: 0.8)
            capture(named: "dive-\(appearance)-01-sheet")
            app.terminate()
        }
    }

    func test_captureExerciseRollout() {
        for appearance in ["light", "dark"] {
            launch(appearance: appearance)
            app.dismissOverlaysIfNeeded()
            app.tabBars.buttons["Train"].tap()
            app.dismissOverlaysIfNeeded()
            discardLeftoverWorkout()
            let start = app.buttons["Empty workout"]
            reveal(start)
            start.tap()
            for name in ["Barbell Full Squat", "Dumbbell Bicep Curl", "Pullups", "90/90 Hamstring"] {
                let add = app.buttons["Add exercise"].firstMatch
                reveal(add)
                add.tap()
                let search = app.searchFields.firstMatch
                XCTAssertTrue(search.waitForExistence(timeout: 10))
                search.tap()
                search.typeText(name)
                let result = app.staticTexts[name].firstMatch
                XCTAssertTrue(result.waitForExistence(timeout: 10))
                result.tap()
                app.buttons["Add (1)"].tap()
                XCTAssertTrue(app.buttons["Add set"].waitForExistence(timeout: 10))
                scrollToTop()
                capture(named: "catalog-\(appearance)-\(name.replacingOccurrences(of: "/", with: "-"))")
            }
            discardActiveWorkout()
            app.terminate()
        }
    }

    /// The workout hero, the "How to do it" sheet and an exercise page, each
    /// showing the muscle map.
    func test_captureExerciseHowTo() {
        for appearance in ["dark", "light"] {
            launch(appearance: appearance)
            app.dismissOverlaysIfNeeded()
            let train = app.tabBars.buttons["Train"]
            XCTAssertTrue(train.waitForExistence(timeout: 10))
            train.tap()
            app.dismissOverlaysIfNeeded()
            discardLeftoverWorkout()
            let start = app.buttons["Empty workout"]
            reveal(start)
            start.tap()
            let add = app.buttons["Add exercise"].firstMatch
            XCTAssertTrue(add.waitForExistence(timeout: 10))
            add.tap()
            let search = app.searchFields.firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 10))
            search.tap()
            search.typeText("Hanging Leg Raise")
            let result = app.staticTexts["Hanging Leg Raise"].firstMatch
            XCTAssertTrue(result.waitForExistence(timeout: 10))
            result.tap()
            app.buttons["Add (1)"].tap()
            XCTAssertTrue(app.buttons["Add set"].waitForExistence(timeout: 10))
            scrollToTop()
            capture(named: "howto-\(appearance)-01-workout")

            let howTo = app.buttons["How to do it"].firstMatch
            reveal(howTo)
            howTo.tap()
            Thread.sleep(forTimeInterval: 1.5)
            capture(named: "howto-\(appearance)-02-sheet")
            app.buttons["Done"].firstMatch.tap()
            discardActiveWorkout()

            app.buttons["Exercises"].firstMatch.tap()
            let library = app.searchFields.firstMatch
            XCTAssertTrue(library.waitForExistence(timeout: 10))
            library.tap()
            library.typeText("3/4 Sit-Up\n")
            let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "3/4 Sit-Up")).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 10))
            row.tap()
            Thread.sleep(forTimeInterval: 1.5)
            capture(named: "howto-\(appearance)-03-exercise-page")
            app.terminate()
        }
    }

    /// The sheets Isac flagged for symmetry on build 157: the daily
    /// check-in, the Sleep detail, and Plan a workout before and after a
    /// muscle is picked. Each step skips rather than fails when its entry
    /// point isn't on screen, so one moved button can't sink the rest.
    /// Profile → Work & sleep: the setup card, its three steps, the page
    /// switched on, one weekday's shift editor, and
    /// Today's work line once the week is saved.
    func test_captureWorkHours() {
        let runs: [(name: String, appearance: String, arguments: [String])] = [
            ("dark", "dark", []),
            ("light", "light", []),
            ("sv-dark", "dark", ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"]),
        ]
        for run in runs {
            launch(appearance: run.appearance, extraArguments: run.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let prefix = "work-\(run.name)"

            let profile = app.buttons["open-profile"].firstMatch
            XCTAssertTrue(profile.waitForExistence(timeout: 10))
            profile.tap()
            let row = app.buttons["profile-work-sleep"].firstMatch
            XCTAssertTrue(findByScrolling(row))
            capture(named: "\(prefix)-01-profile-row")
            row.tap()

            let start = app.buttons["work-setup-start"].firstMatch
            XCTAssertTrue(start.waitForExistence(timeout: 5))
            Thread.sleep(forTimeInterval: 1.4)
            capture(named: "\(prefix)-02-setup")
            start.tap()

            let next = app.buttons["setup-next"].firstMatch
            XCTAssertTrue(next.waitForExistence(timeout: 5))
            Thread.sleep(forTimeInterval: 1.4)
            capture(named: "\(prefix)-03-step-shift")
            let presets = app.buttons.matching(identifier: "setup-presets")
            if presets.count > 1 { presets.element(boundBy: 1).tap() }
            next.tap()
            Thread.sleep(forTimeInterval: 0.8)
            capture(named: "\(prefix)-04-step-days")
            next.tap()
            Thread.sleep(forTimeInterval: 0.8)
            capture(named: "\(prefix)-05-step-sleep")
            next.tap()

            let ring = app.descendants(matching: .any)["work-day-ring"].firstMatch
            XCTAssertTrue(ring.waitForExistence(timeout: 5))
            Thread.sleep(forTimeInterval: 1.6)
            capture(named: "\(prefix)-06a-today")
            // The next workday in the strip, so the ring shows a shift
            // whatever day the run lands on.
            let days = app.buttons.matching(identifier: "work-strip-day")
            for index in 1..<max(1, min(days.count, 4)) {
                days.element(boundBy: index).tap()
                Thread.sleep(forTimeInterval: 1.0)
                let summary = ring.value as? String ?? ""
                if !summary.hasPrefix("Day off"), !summary.hasPrefix("Ledig") { break }
            }
            captureScrolled(prefix: "\(prefix)-06-on", maxPages: 6)

            scrollToTop()
            let edit = app.buttons["work-edit-weekday"].firstMatch
            if findByScrolling(edit) {
                edit.tap()
                XCTAssertTrue(app.buttons["shift-save"].firstMatch.waitForExistence(timeout: 5))
                capture(named: "\(prefix)-07-shift-editor")
                app.buttons["shift-save"].firstMatch.tap()
                Thread.sleep(forTimeInterval: 0.8)
            }

            // Drag the end of the 7:00–16:00 shift round to 18:00.
            scrollToTop()
            if ring.waitForExistence(timeout: 3) {
                ringPoint(ring, minute: 16 * 60).press(forDuration: 0.3, thenDragTo: ringPoint(ring, minute: 18 * 60))
                Thread.sleep(forTimeInterval: 1.0)
                capture(named: "\(prefix)-06b-dragged")
            }

            // Demo data lives in memory only, so Today is reached by
            // stepping back rather than by a relaunch.
            let back = app.navigationBars.buttons.element(boundBy: 0)
            if back.waitForExistence(timeout: 3) { back.tap() }
            let done = app.buttons["profile-done"].firstMatch
            if done.waitForExistence(timeout: 3) { done.tap() }
            Thread.sleep(forTimeInterval: 0.8)
            scrollToTop()
            capture(named: "\(prefix)-08-today")
            app.terminate()
        }
    }

    /// Today's "At a glance" trio: Swedish dark and light, English, and
    /// the largest text size. The first frame is grabbed as soon as the
    /// card exists, mid count-up, so the motion can be checked too.
    func test_captureAtAGlance() {
        let swedish = ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"]
        let runs: [(name: String, appearance: String, arguments: [String])] = [
            ("sv-dark", "dark", swedish),
            ("sv-light", "light", swedish),
            ("en-dark", "dark", []),
            ("sv-xxxl", "dark", swedish + [
                "-UIPreferredContentSizeCategoryName",
                "UICTContentSizeCategoryAccessibilityXXXL",
            ]),
        ]
        for run in runs {
            launch(appearance: run.appearance, extraArguments: run.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            let trio = app.descendants(matching: .any)["hero-trio"].firstMatch
            if trio.waitForExistence(timeout: 15) {
                attach(trio.screenshot(), named: "glance-\(run.name)-00-motion")
            }
            app.dismissOverlaysIfNeeded()
            // The card sits low on Today; bring it clear of the tab bar.
            let ring = app.buttons["hero-ring-recovery"].firstMatch
            if findByScrolling(ring) {
                drag(by: app.windows.firstMatch.frame.midY - trio.frame.midY)
            }
            capture(named: "glance-\(run.name)-01-today")
            if trio.exists {
                attach(trio.screenshot(), named: "glance-\(run.name)-02-card")
            }
            app.terminate()
        }
    }

    /// The coaching card's morning paragraph under the At a glance trio,
    /// in Swedish light/dark, English and at AX XXXL.
    func test_captureMorningBrief() {
        let swedish = ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"]
        let runs: [(name: String, appearance: String, arguments: [String])] = [
            ("sv-dark", "dark", swedish),
            ("sv-light", "light", swedish),
            ("en-dark", "dark", []),
            ("sv-xxxl", "dark", swedish + [
                "-UIPreferredContentSizeCategoryName",
                "UICTContentSizeCategoryAccessibilityXXXL",
            ]),
        ]
        for run in runs {
            launch(appearance: run.appearance, extraArguments: run.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let card = app.descendants(matching: .any)["coaching-card"].firstMatch
            if findByScrolling(card) {
                drag(by: app.windows.firstMatch.frame.midY - card.frame.midY)
                Thread.sleep(forTimeInterval: 0.8)
                attach(card.screenshot(), named: "brief-\(run.name)-01-card")
            }
            capture(named: "brief-\(run.name)-02-today")
            app.terminate()
        }
    }

    /// The morning sleep sheet: mid-charge, settled, and scrolled to the
    /// night card, in Swedish light/dark, English and at AX XXXL.
    func test_captureMorningSleep() {
        let swedish = ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"]
        let fixture = ["--morning-sleep-fixture"]
        let runs: [(name: String, appearance: String, arguments: [String])] = [
            ("sv-dark", "dark", swedish + fixture),
            ("sv-light", "light", swedish + fixture),
            ("en-dark", "dark", fixture),
            ("sv-xxxl", "dark", swedish + fixture + [
                "-UIPreferredContentSizeCategoryName",
                "UICTContentSizeCategoryAccessibilityXXXL",
            ]),
        ]
        for run in runs {
            launch(appearance: run.appearance, extraArguments: run.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            let sheet = app.descendants(matching: .any)["morning-sleep"].firstMatch
            XCTAssertTrue(sheet.waitForExistence(timeout: 20), "morning sleep sheet never appeared")
            Thread.sleep(forTimeInterval: 0.9)
            attach(app.screenshot(), named: "morning-\(run.name)-00-charging")
            Thread.sleep(forTimeInterval: 2.5)
            attach(app.screenshot(), named: "morning-\(run.name)-01-top")
            sheet.swipeUp()
            capture(named: "morning-\(run.name)-02-night")
            sheet.swipeUp()
            capture(named: "morning-\(run.name)-03-end")
            // Close it and open the live Energy ring underneath.
            app.buttons["morning-sleep-close"].firstMatch.tap()
            let ring = app.buttons["hero-ring-recovery"].firstMatch
            if ring.waitForExistence(timeout: 10), findByScrolling(ring) {
                ring.tap()
                let energy = app.descendants(matching: .any)["energy-day"].firstMatch
                if energy.waitForExistence(timeout: 10) {
                    capture(named: "morning-\(run.name)-04-energy")
                    app.swipeUp()
                    capture(named: "morning-\(run.name)-05-energy-factors")
                }
            }
            app.terminate()
        }
    }

    /// The Energy and Sleep sheets from Today's rings: charts first, the
    /// why at the foot with "Read more" opened, in Swedish light/dark,
    /// English and at AX XXXL.
    func test_captureEnergySleepSheets() {
        let swedish = ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"]
        let runs: [(name: String, appearance: String, arguments: [String])] = [
            ("sv-dark", "dark", swedish),
            ("sv-light", "light", swedish),
            ("en-dark", "dark", []),
            ("sv-xxxl", "dark", swedish + [
                "-UIPreferredContentSizeCategoryName",
                "UICTContentSizeCategoryAccessibilityXXXL",
            ]),
        ]
        for run in runs {
            for ring in ["recovery", "sleep"] {
                launch(appearance: run.appearance, extraArguments: run.arguments)
                XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
                app.dismissOverlaysIfNeeded()
                let button = app.buttons["hero-ring-\(ring)"].firstMatch
                XCTAssertTrue(button.waitForExistence(timeout: 15))
                if findByScrolling(button) { button.tap() }
                Thread.sleep(forTimeInterval: 1.5)
                captureScrolled(prefix: "sheets-\(run.name)-\(ring)", maxPages: 6)
                let more = app.buttons["hero-explainer-more"].firstMatch
                if more.waitForExistence(timeout: 3) {
                    more.tap()
                    Thread.sleep(forTimeInterval: 0.8)
                    app.swipeUp()
                    capture(named: "sheets-\(run.name)-\(ring)-more")
                }
                app.terminate()
            }
        }
    }

    /// Stress: the line under Today's rings and the Stress section on the
    /// Energy sheet, from the demo snapshot's working day.
    func test_captureStressDay() {
        let swedish = ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"]
        let runs: [(name: String, appearance: String, arguments: [String])] = [
            ("sv-dark", "dark", swedish),
            ("sv-light", "light", swedish),
            ("en-dark", "dark", []),
            ("sv-xxxl", "dark", swedish + [
                "-UIPreferredContentSizeCategoryName",
                "UICTContentSizeCategoryAccessibilityXXXL",
            ]),
        ]
        for run in runs {
            launch(appearance: run.appearance, extraArguments: run.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            captureCard("hero-trio", named: "stress-\(run.name)-01-trio")
            let line = app.buttons["hero-stress"].firstMatch
            XCTAssertTrue(line.waitForExistence(timeout: 15), "stress line never appeared")
            if findByScrolling(line) {
                line.tap()
                Thread.sleep(forTimeInterval: 2)
                capture(named: "stress-\(run.name)-02-sheet")
                // The breathing link sits at the foot of the stress section:
                // scroll to it so even XXXL text reaches the chart.
                let breathe = app.buttons["stress-breathe"].firstMatch
                // XXXL text makes the energy explainer above very long.
                for _ in 0..<16 where !(breathe.exists && breathe.isHittable) {
                    app.swipeUp()
                }
                if breathe.exists && breathe.isHittable {
                    Thread.sleep(forTimeInterval: 0.8)
                    capture(named: "stress-\(run.name)-03-sheet-0")
                    app.swipeDown()
                    Thread.sleep(forTimeInterval: 0.8)
                    capture(named: "stress-\(run.name)-03-sheet-1")
                }
                closeSheet(run.arguments.isEmpty ? "Done" : "Klar")
            }
            let biology = app.tabBars.buttons[run.arguments.isEmpty ? "Biology" : "Biologi"]
            if biology.waitForExistence(timeout: 10) {
                biology.tap()
                app.dismissOverlaysIfNeeded()
                captureCard("stress-trend", named: "stress-\(run.name)-05-biology")
            }
            app.terminate()
        }
    }

    /// Batch A of the glance refresh: Today's Daily goals and Atlas Score,
    /// the Meals macro card, and Profile's level card, each brought
    /// mid-screen and captured as a card.
    func test_captureRingHeroes() {
        let swedish = ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"]
        let runs: [(name: String, appearance: String, arguments: [String], meals: String, profile: String)] = [
            ("sv-dark", "dark", swedish, "Måltider", "Öppna profil"),
            ("sv-light", "light", swedish, "Måltider", "Öppna profil"),
            ("en-dark", "dark", [], "Meals", "Open profile"),
        ]
        for run in runs {
            launch(appearance: run.appearance, extraArguments: run.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            let hero = app.descendants(matching: .any)["today-hero"].firstMatch
            if hero.waitForExistence(timeout: 15) {
                attach(hero.screenshot(), named: "rings-\(run.name)-00-motion")
            }
            app.dismissOverlaysIfNeeded()
            captureCard("today-hero", named: "rings-\(run.name)-01-goals")
            captureCard("atlas-score", named: "rings-\(run.name)-02-score")

            let meals = app.tabBars.buttons[run.meals]
            if meals.waitForExistence(timeout: 5) {
                meals.tap()
                app.dismissOverlaysIfNeeded()
                captureCard("macro-summary", named: "rings-\(run.name)-03-macros")
            }

            let profile = app.buttons[run.profile].firstMatch
            if profile.waitForExistence(timeout: 5) {
                profile.tap()
                captureCard("profile-level", named: "rings-\(run.name)-04-level")
            }
            app.terminate()
        }
    }

    /// Batch B of the glance refresh: Biology's age dial, sleep ring and
    /// movement rings.
    func test_captureBiologyRings() {
        let swedish = ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"]
        let runs: [(name: String, appearance: String, arguments: [String], biology: String)] = [
            ("sv-dark", "dark", swedish, "Biologi"),
            ("sv-light", "light", swedish, "Biologi"),
            ("en-dark", "dark", [], "Biology"),
        ]
        for run in runs {
            launch(appearance: run.appearance, extraArguments: run.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let biology = app.tabBars.buttons[run.biology]
            if biology.waitForExistence(timeout: 10) {
                biology.tap()
                app.dismissOverlaysIfNeeded()
                captureCard("bio-age-hero", named: "bio-\(run.name)-01-age")
                captureCard("sleep-rhythm", named: "bio-\(run.name)-02-sleep")
                captureCard("movement-card", named: "bio-\(run.name)-03-movement")
            }
            app.terminate()
        }
    }

    /// Batch C of the glance refresh: bars and lines. Train's week, the
    /// biomarker sparklines, last night's vitals and Today's doses.
    func test_captureBarsAndLines() {
        let swedish = ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"]
        let runs: [(name: String, appearance: String, arguments: [String], train: String, biology: String)] = [
            ("sv-dark", "dark", swedish, "Träning", "Biologi"),
            ("sv-light", "light", swedish, "Träning", "Biologi"),
            ("en-dark", "dark", [], "Train", "Biology"),
        ]
        for run in runs {
            launch(appearance: run.appearance, extraArguments: run.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            captureCard("daily-plan", named: "bars-\(run.name)-01-doses")

            let train = app.tabBars.buttons[run.train]
            if train.waitForExistence(timeout: 10) {
                train.tap()
                app.dismissOverlaysIfNeeded()
                discardLeftoverWorkout()
                captureCard("train-weekly-goal", named: "bars-\(run.name)-02-week")
            }

            let biology = app.tabBars.buttons[run.biology]
            if biology.waitForExistence(timeout: 10) {
                biology.tap()
                app.dismissOverlaysIfNeeded()
                captureCard("nightly-vitals", named: "bars-\(run.name)-03-vitals")
                captureCard("biomarker-tile", named: "bars-\(run.name)-04-biomarker")
            }
            app.terminate()
        }
    }

    /// Batch D of the glance refresh: the marked section headers on Today
    /// and Meals, the lighter protein amber and training-load history bars
    /// (checked in the sv-light run), and Profile's header on the glance
    /// surface.
    func test_captureConsistency() {
        let swedish = ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"]
        let runs: [(name: String, appearance: String, arguments: [String], meals: String, biology: String, profile: String)] = [
            ("sv-dark", "dark", swedish, "Måltider", "Biologi", "Öppna profil"),
            ("sv-light", "light", swedish, "Måltider", "Biologi", "Öppna profil"),
            ("en-dark", "dark", [], "Meals", "Biology", "Open profile"),
        ]
        for run in runs {
            launch(appearance: run.appearance, extraArguments: run.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            captureCard("daily-plan", named: "cons-\(run.name)-01-today-headers")

            let meals = app.tabBars.buttons[run.meals]
            if meals.waitForExistence(timeout: 10) {
                meals.tap()
                app.dismissOverlaysIfNeeded()
                captureCard("macro-summary", named: "cons-\(run.name)-02-meals-protein")
                captureCard("meals-diary", named: "cons-\(run.name)-03-meals-headers")
            }

            let biology = app.tabBars.buttons[run.biology]
            if biology.waitForExistence(timeout: 10) {
                biology.tap()
                app.dismissOverlaysIfNeeded()
                captureCard("training-load", named: "cons-\(run.name)-04-training-load")
            }

            let profile = app.buttons[run.profile].firstMatch
            if profile.waitForExistence(timeout: 5) {
                profile.tap()
                captureCard("profile-header", named: "cons-\(run.name)-05-profile-header")
            }
            app.terminate()
        }
    }

    /// Scrolls a card mid-screen, then attaches the screen and the card.
    private func captureCard(_ identifier: String, named name: String) {
        let card = app.descendants(matching: .any)[identifier].firstMatch
        guard findByScrolling(card) else { return }
        let window = app.windows.firstMatch.frame
        // A card taller than most of the screen goes to the top instead,
        // under the navigation bar, so its head isn't cut off.
        let target = card.frame.height > window.height * 0.6
            ? window.minY + window.height * 0.15 + card.frame.height / 2
            : window.midY
        drag(by: target - card.frame.midY)
        Thread.sleep(forTimeInterval: 1.5)
        capture(named: "\(name)-screen")
        attach(card.screenshot(), named: "\(name)-card")
    }

    /// Today's Recovery sheet with an overnight vital outside its range.
    func test_captureRecoveryStrain() {
        for appearance in ["dark", "light"] {
            launch(appearance: appearance)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()

            let ring = app.buttons["hero-ring-recovery"].firstMatch
            XCTAssertTrue(ring.waitForExistence(timeout: 10))
            ring.tap()
            Thread.sleep(forTimeInterval: 1.0)
            captureScrolled(prefix: "strain-\(appearance)", maxPages: 3)
            app.terminate()
        }
    }

    /// The habit editor on one page: an existing habit's record and its
    /// read-back, each section in turn, the exact-time wheel, the per-week
    /// count, the goal counter and the look choices; then a new habit.
    func test_captureHabitEditor() {
        let runs: [(name: String, appearance: String, arguments: [String], labels: [String: String])] = [
            ("sv-dark", "dark", ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"],
             ["habits": "Vanor", "edit": "Redigera vana", "new": "Ny vana", "add": "Lägg till",
              "perWeek": "Per vecka", "goal": "Räkna mot ett antal", "look": "Utseende", "cancel": "Avbryt"]),
            ("en-light", "light", ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"],
             ["habits": "Habits", "edit": "Edit habit", "new": "New habit", "add": "Add",
              "perWeek": "Per week", "goal": "Count toward a number", "look": "Look", "cancel": "Cancel"]),
            ("xxxl-dark", "dark", ["-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                                   "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"],
             ["habits": "Habits", "edit": "Edit habit", "new": "New habit", "add": "Add",
              "perWeek": "Per week", "goal": "Count toward a number", "look": "Look", "cancel": "Cancel"]),
        ]
        for run in runs {
            let label = { (key: String) in run.labels[key] ?? key }
            launch(appearance: run.appearance, extraArguments: ["--habits-fixture"] + run.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let tab = app.tabBars.buttons[label("habits")]
            XCTAssertTrue(tab.waitForExistence(timeout: 10))
            tab.tap()
            let floss = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Floss before bed'")).firstMatch
            // The suggestion card above the rows can push the first one down.
            XCTAssertTrue(findByScrolling(floss), "The fixture's habits didn't load")
            capture(named: "habit-editor-\(run.name)-00-list")

            floss.tap()
            XCTAssertTrue(app.navigationBars[label("edit")].waitForExistence(timeout: 5), "Tapping a habit didn't open its editor")
            capture(named: "habit-editor-\(run.name)-01-top")
            // The fixture reminds half an hour before bed, so its offsets show.
            app.swipeUp()
            capture(named: "habit-editor-\(run.name)-02-schedule-reminder")

            let perWeek = app.buttons[label("perWeek")].firstMatch
            reveal(perWeek)
            perWeek.tap()
            capture(named: "habit-editor-\(run.name)-03-per-week")

            let goal = app.switches.matching(NSPredicate(format: "label BEGINSWITH %@", label("goal"))).firstMatch
            reveal(goal)
            goal.tap()
            Thread.sleep(forTimeInterval: 0.6)
            capture(named: "habit-editor-\(run.name)-04-goal")

            // The open time wheel fills the middle at XXXL and eats a
            // centred swipe, so scroll from the sheet's side margin.
            let look = app.staticTexts[label("look")].firstMatch
            XCTAssertTrue(look.waitForExistence(timeout: 10))
            for _ in 0..<12 where !look.isHittable { marginSwipeUp() }
            XCTAssertTrue(look.isHittable, "Couldn't scroll to the Look section")
            marginSwipeUp()
            capture(named: "habit-editor-\(run.name)-05-look")
            marginSwipeUp()
            capture(named: "habit-editor-\(run.name)-06-bottom")
            closeSheet(label("cancel"))
            let discard = app.buttons.matching(NSPredicate(format: "label IN {'Discard changes', 'Släng ändringar'}")).firstMatch
            if discard.waitForExistence(timeout: 3) { discard.tap() }

            let add = app.buttons[label("add")].firstMatch
            XCTAssertTrue(add.waitForExistence(timeout: 10))
            add.tap()
            let newHabit = app.buttons[label("new")].firstMatch
            XCTAssertTrue(newHabit.waitForExistence(timeout: 5), "The add menu didn't open")
            newHabit.tap()
            XCTAssertTrue(app.navigationBars[label("new")].waitForExistence(timeout: 5), "New habit didn't open the editor")
            app.typeText("Brush teeth")
            capture(named: "habit-editor-\(run.name)-07-new")
            app.terminate()
        }
    }

    /// Reminders tied to the day: the list row naming "Before bed", the
    /// editor's anchor chips with their offsets and the "Tonight about"
    /// line, then after waking and after work (the fixture has work hours).
    func test_captureHabitAnchors() {
        let runs: [(name: String, appearance: String, arguments: [String], labels: [String: String])] = [
            ("sv-dark", "dark", ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"],
             ["habits": "Vanor", "edit": "Redigera vana", "beforeBed": "Påminn mig före läggdags",
              "afterWake": "Påminn mig när du vaknat", "afterWork": "Påminn mig efter jobbet",
              "offset": "45 min före läggdags", "cancel": "Avbryt"]),
            ("en-light", "light", ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"],
             ["habits": "Habits", "edit": "Edit habit", "beforeBed": "Remind me before bed",
              "afterWake": "Remind me after waking", "afterWork": "Remind me after work",
              "offset": "45 min before bed", "cancel": "Cancel"]),
            ("xxxl-dark", "dark", ["-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                                   "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"],
             ["habits": "Habits", "edit": "Edit habit", "beforeBed": "Remind me before bed",
              "afterWake": "Remind me after waking", "afterWork": "Remind me after work",
              "offset": "45 min before bed", "cancel": "Cancel"]),
        ]
        for run in runs {
            let label = { (key: String) in run.labels[key] ?? key }
            launch(appearance: run.appearance, extraArguments: ["--habits-fixture"] + run.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let tab = app.tabBars.buttons[label("habits")]
            XCTAssertTrue(tab.waitForExistence(timeout: 10))
            tab.tap()
            let floss = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Floss before bed'")).firstMatch
            // The suggestion card above the rows can push the first one down.
            XCTAssertTrue(findByScrolling(floss), "The fixture's habits didn't load")
            capture(named: "habit-anchors-\(run.name)-00-list")

            floss.tap()
            XCTAssertTrue(app.navigationBars[label("edit")].waitForExistence(timeout: 5), "Tapping a habit didn't open its editor")
            let beforeBed = app.buttons[label("beforeBed")].firstMatch
            revealByMargin(beforeBed)
            XCTAssertTrue(beforeBed.exists, "The anchor chips didn't show")
            capture(named: "habit-anchors-\(run.name)-01-before-bed")

            let offset = app.buttons[label("offset")].firstMatch
            revealByMargin(offset)
            offset.tap()
            Thread.sleep(forTimeInterval: 0.6)
            capture(named: "habit-anchors-\(run.name)-02-offset")

            let afterWake = app.buttons[label("afterWake")].firstMatch
            revealByMargin(afterWake)
            afterWake.tap()
            Thread.sleep(forTimeInterval: 0.6)
            capture(named: "habit-anchors-\(run.name)-03-after-waking")

            let afterWork = app.buttons[label("afterWork")].firstMatch
            revealByMargin(afterWork)
            afterWork.tap()
            Thread.sleep(forTimeInterval: 0.6)
            capture(named: "habit-anchors-\(run.name)-04-after-work")
            closeSheet(label("cancel"))
            let discard = app.buttons.matching(NSPredicate(format: "label IN {'Discard changes', 'Släng ändringar'}")).firstMatch
            if discard.waitForExistence(timeout: 3) { discard.tap() }
            app.terminate()
        }
    }

    /// The one reminder suggestion above the habit rows: the fixture's
    /// Stretch is done shortly before bed, so the card offers a before-bed
    /// reminder; Yes takes it, the card leaves and the row names it.
    func test_captureHabitSuggestion() {
        let runs: [(name: String, appearance: String, arguments: [String], labels: [String: String])] = [
            ("sv-dark", "dark", ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"],
             ["habits": "Vanor", "beforeBed": "Före läggdags"]),
            ("en-light", "light", ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"],
             ["habits": "Habits", "beforeBed": "Before bed"]),
            ("xxxl-dark", "dark", ["-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                                   "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"],
             ["habits": "Habits", "beforeBed": "Before bed"]),
        ]
        for run in runs {
            let label = { (key: String) in run.labels[key] ?? key }
            launch(appearance: run.appearance, extraArguments: ["--habits-fixture"] + run.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let tab = app.tabBars.buttons[label("habits")]
            XCTAssertTrue(tab.waitForExistence(timeout: 10))
            tab.tap()
            let card = app.descendants(matching: .any)["habit-suggestion"].firstMatch
            XCTAssertTrue(card.waitForExistence(timeout: 10), "The fixture's suggestion didn't show")
            capture(named: "habit-suggestion-\(run.name)-00-card")

            let yes = app.buttons["habit-suggestion-yes"].firstMatch
            reveal(yes)
            yes.tap()
            XCTAssertTrue(card.waitForNonExistence(timeout: 5), "Yes didn't take the suggestion")
            let stretch = app.buttons.matching(NSPredicate(
                format: "label CONTAINS 'Stretch' AND label CONTAINS %@", label("beforeBed")
            )).firstMatch
            scrollToTop()
            XCTAssertTrue(findByScrolling(stretch), "Stretch's row didn't name its new reminder")
            capture(named: "habit-suggestion-\(run.name)-01-taken")
            app.terminate()
        }
    }

    /// Forgiving streaks: the list with Floss let go yesterday and water
    /// done as the 2-minute version, a row's menu with the 2-minute
    /// version and "Not today", the row let go, and Close the day asking
    /// about the habits still open. Stretch is only due on weekdays, so a
    /// weekend run opens Floss's menu, whose "Not today" is used up.
    func test_captureHabitForgiving() {
        let runs: [(name: String, appearance: String, arguments: [String], labels: [String: String])] = [
            ("sv-dark", "dark", ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"],
             ["habits": "Vanor", "short": "2-minutersversion", "notToday": "Inte idag"]),
            ("en-light", "light", ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"],
             ["habits": "Habits", "short": "2-minute version", "notToday": "Not today"]),
            ("xxxl-dark", "dark", ["-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                                   "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"],
             ["habits": "Habits", "short": "2-minute version", "notToday": "Not today"]),
        ]
        let isWeekend = Calendar.current.isDateInWeekend(Date())
        for run in runs {
            let label = { (key: String) in run.labels[key] ?? key }
            launch(appearance: run.appearance, extraArguments: ["--habits-fixture"] + run.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let tab = app.tabBars.buttons[label("habits")]
            XCTAssertTrue(tab.waitForExistence(timeout: 10))
            tab.tap()
            let name = isWeekend ? "Floss before bed" : "Stretch"
            let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
            XCTAssertTrue(findByScrolling(row), "The fixture's habits didn't load")
            capture(named: "habit-forgiving-\(run.name)-00-list")

            row.press(forDuration: 1.0)
            let short = app.buttons[label("short")].firstMatch
            XCTAssertTrue(short.waitForExistence(timeout: 5), "The row's menu has no 2-minute version")
            Thread.sleep(forTimeInterval: 0.6)
            capture(named: "habit-forgiving-\(run.name)-01-menu")
            let notToday = app.buttons[label("notToday")].firstMatch
            if !isWeekend {
                XCTAssertTrue(notToday.exists, "The row's menu has no Not today")
                notToday.tap()
                Thread.sleep(forTimeInterval: 0.8)
                capture(named: "habit-forgiving-\(run.name)-02-let-go")
            } else {
                // Close the menu without picking an item.
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)).tap()
                Thread.sleep(forTimeInterval: 0.6)
            }
            app.terminate()

            launch(appearance: run.appearance, extraArguments: ["--close-day-fixture", "--habits-fixture"] + run.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let close = app.buttons.matching(NSPredicate(
                format: "label CONTAINS 'Close the day' OR label CONTAINS 'Avsluta dagen'"
            )).firstMatch
            XCTAssertTrue(close.waitForExistence(timeout: 10), "No Close the day row at the fixture's pinned 21:00")
            reveal(close)
            close.tap()
            let habits = app.descendants(matching: .any)["close-day-habits"].firstMatch
            XCTAssertTrue(habits.waitForExistence(timeout: 5), "Close the day didn't list the habits still open")
            reveal(app.buttons["close-day-habit-done"].firstMatch)
            capture(named: "habit-forgiving-\(run.name)-03-close-day")
            app.terminate()
        }
    }

    /// The Goals page of Habits: the list with its progress, the add menu
    /// and the new-goal editor, scrolled through its sections.
    func test_captureGoals() {
        let runs: [(name: String, appearance: String, arguments: [String], labels: [String: String])] = [
            ("sv-dark", "dark", ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"],
             ["habits": "Vanor", "goals": "Mål", "add": "Lägg till", "newGoal": "Nytt mål", "cancel": "Avbryt"]),
            ("en-light", "light", ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"],
             ["habits": "Habits", "goals": "Goals", "add": "Add", "newGoal": "New goal", "cancel": "Cancel"]),
            ("xxxl-dark", "dark", ["-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                                   "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"],
             ["habits": "Habits", "goals": "Goals", "add": "Add", "newGoal": "New goal", "cancel": "Cancel"]),
        ]
        for run in runs {
            let label = { (key: String) in run.labels[key] ?? key }
            launch(appearance: run.appearance, extraArguments: ["--habits-fixture"] + run.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let tab = app.tabBars.buttons[label("habits")]
            XCTAssertTrue(tab.waitForExistence(timeout: 10))
            tab.tap()
            let page = app.buttons[label("goals")].firstMatch
            XCTAssertTrue(page.waitForExistence(timeout: 10), "The Goals page switch is missing")
            page.tap()
            let spanish = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Spanish'")).firstMatch
            XCTAssertTrue(findByScrolling(spanish), "The fixture's goals didn't load")
            capture(named: "goals-\(run.name)-00-list")

            scrollToTop()
            let add = app.buttons[label("add")].firstMatch
            XCTAssertTrue(add.waitForExistence(timeout: 10))
            add.tap()
            let newGoal = app.buttons[label("newGoal")].firstMatch
            XCTAssertTrue(newGoal.waitForExistence(timeout: 5), "The add menu didn't open")
            newGoal.tap()
            XCTAssertTrue(app.navigationBars[label("newGoal")].waitForExistence(timeout: 5), "New goal didn't open the editor")
            app.typeText("Run a 10k\n")
            capture(named: "goals-\(run.name)-01-new")
            app.swipeUp()
            capture(named: "goals-\(run.name)-02-target")
            app.swipeUp()
            capture(named: "goals-\(run.name)-03-when")
            app.swipeUp()
            capture(named: "goals-\(run.name)-04-nudges")
            closeSheet(label("cancel"))
            let discard = app.buttons.matching(NSPredicate(format: "label IN {'Discard changes', 'Släng ändringar'}")).firstMatch
            if discard.waitForExistence(timeout: 3) { discard.tap() }
        }
    }

    /// Reminders under the habits: the list with its section, the add
    /// menu, a new reminder with each repeat, and an existing one.
    func test_captureLifeReminders() {
        let runs: [(name: String, appearance: String, arguments: [String], labels: [String: String])] = [
            ("sv-dark", "dark", ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"],
             ["habits": "Vanor", "add": "Lägg till", "newReminder": "Ny påminnelse", "editReminder": "Redigera påminnelse",
              "interval": "Intervall", "monthly": "Månadsvis", "cancel": "Avbryt"]),
            ("en-light", "light", ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"],
             ["habits": "Habits", "add": "Add", "newReminder": "New reminder", "editReminder": "Edit reminder",
              "interval": "Interval", "monthly": "Monthly", "cancel": "Cancel"]),
            ("xxxl-dark", "dark", ["-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                                   "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"],
             ["habits": "Habits", "add": "Add", "newReminder": "New reminder", "editReminder": "Edit reminder",
              "interval": "Interval", "monthly": "Monthly", "cancel": "Cancel"]),
        ]
        for run in runs {
            let label = { (key: String) in run.labels[key] ?? key }
            launch(appearance: run.appearance, extraArguments: ["--habits-fixture"] + run.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let tab = app.tabBars.buttons[label("habits")]
            XCTAssertTrue(tab.waitForExistence(timeout: 10))
            tab.tap()
            let bills = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Pay bills'")).firstMatch
            XCTAssertTrue(findByScrolling(bills), "The fixture's reminders didn't load")
            capture(named: "life-reminders-\(run.name)-00-list")

            scrollToTop()
            let add = app.buttons[label("add")].firstMatch
            XCTAssertTrue(add.waitForExistence(timeout: 10))
            add.tap()
            let newReminder = app.buttons[label("newReminder")].firstMatch
            XCTAssertTrue(newReminder.waitForExistence(timeout: 5), "The add menu didn't open")
            capture(named: "life-reminders-\(run.name)-01-menu")
            newReminder.tap()
            XCTAssertTrue(app.navigationBars[label("newReminder")].waitForExistence(timeout: 5), "New reminder didn't open the editor")
            // Return puts the keyboard away so the When and Repeat
            // sections are in view, not hidden behind it.
            app.typeText("Water the plants\n")
            capture(named: "life-reminders-\(run.name)-02-new")

            let interval = app.buttons[label("interval")].firstMatch
            reveal(interval)
            interval.tap()
            Thread.sleep(forTimeInterval: 0.6)
            capture(named: "life-reminders-\(run.name)-03-interval")

            let monthly = app.buttons[label("monthly")].firstMatch
            reveal(monthly)
            monthly.tap()
            Thread.sleep(forTimeInterval: 0.6)
            app.swipeUp()
            capture(named: "life-reminders-\(run.name)-04-monthly")
            closeSheet(label("cancel"))
            let discard = app.buttons.matching(NSPredicate(format: "label IN {'Discard changes', 'Släng ändringar'}")).firstMatch
            if discard.waitForExistence(timeout: 3) { discard.tap() }

            let sheets = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Change bed sheets'")).firstMatch
            XCTAssertTrue(findByScrolling(sheets))
            sheets.tap()
            XCTAssertTrue(app.navigationBars[label("editReminder")].waitForExistence(timeout: 5), "Tapping a reminder didn't open its editor")
            capture(named: "life-reminders-\(run.name)-05-edit")
            app.swipeUp()
            capture(named: "life-reminders-\(run.name)-06-edit-bottom")
            app.terminate()
        }
    }

    /// The template library: the add menu's first item, the gallery's top
    /// with its 3-to-5 line, Floss opened in the editor with Before bed
    /// chosen, the Home group (the fixture's bed sheets show as added), and
    /// the empty Habits tab's featured templates.
    func test_captureHabitTemplates() {
        let runs: [(name: String, appearance: String, arguments: [String], labels: [String: String])] = [
            ("sv-dark", "dark", ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"],
             ["habits": "Vanor", "add": "Lägg till", "fromTemplates": "Från mallar", "templates": "Mallar",
              "new": "Ny vana", "beforeBed": "Påminn mig före läggdags", "cancel": "Avbryt"]),
            ("en-light", "light", ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"],
             ["habits": "Habits", "add": "Add", "fromTemplates": "From templates", "templates": "Templates",
              "new": "New habit", "beforeBed": "Remind me before bed", "cancel": "Cancel"]),
            ("xxxl-dark", "dark", ["-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                                   "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"],
             ["habits": "Habits", "add": "Add", "fromTemplates": "From templates", "templates": "Templates",
              "new": "New habit", "beforeBed": "Remind me before bed", "cancel": "Cancel"]),
        ]
        for run in runs {
            let label = { (key: String) in run.labels[key] ?? key }
            launch(appearance: run.appearance, extraArguments: ["--habits-fixture"] + run.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let tab = app.tabBars.buttons[label("habits")]
            XCTAssertTrue(tab.waitForExistence(timeout: 10))
            tab.tap()
            let add = app.buttons[label("add")].firstMatch
            XCTAssertTrue(add.waitForExistence(timeout: 10))
            add.tap()
            let fromTemplates = app.buttons[label("fromTemplates")].firstMatch
            XCTAssertTrue(fromTemplates.waitForExistence(timeout: 5), "The add menu has no From templates")
            capture(named: "habit-templates-\(run.name)-00-menu")

            fromTemplates.tap()
            XCTAssertTrue(app.navigationBars[label("templates")].waitForExistence(timeout: 5), "From templates didn't open the library")
            capture(named: "habit-templates-\(run.name)-01-gallery")

            // Evening comes before Home, so Floss is opened on the way
            // down; coming back up leaves tiles under the title bar.
            // The grid is lazy: at large text Floss doesn't exist until
            // scrolled to, and a frame read mid-scroll can be a neighbour's.
            let floss = app.buttons["template-floss"].firstMatch
            // Tap it where scrolling found it: a drag inside the sheet
            // left its reported frame behind and the tap missed.
            XCTAssertTrue(findByScrolling(floss), "The gallery has no Floss")
            floss.tap()
            let height = app.windows.firstMatch.frame.height
            XCTAssertTrue(app.navigationBars[label("new")].waitForExistence(timeout: 5), "Floss didn't open the editor")
            let beforeBed = app.buttons[label("beforeBed")].firstMatch
            revealByMargin(beforeBed)
            // The chip's selected trait doesn't always reach XCUI, so the
            // shot is the check that Before bed is chosen.
            capture(named: "habit-templates-\(run.name)-02-floss")
            closeSheet(label("cancel"))
            let discard = app.buttons.matching(NSPredicate(format: "label IN {'Discard changes', 'Släng ändringar'}")).firstMatch
            if discard.waitForExistence(timeout: 3) { discard.tap() }

            let home = app.descendants(matching: .any)["template-group-home"].firstMatch
            reveal(home)
            let sheets = app.buttons["template-bed-sheets"].firstMatch
            reveal(sheets)
            // Lift the group's heading to the top so the shot shows Home.
            // From the side margin: a drag that starts on a tile opens it.
            if home.frame.minY > height * 0.35 {
                let window = app.windows.firstMatch
                let start = window.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.7))
                start.press(forDuration: 0.05, thenDragTo: start.withOffset(
                    CGVector(dx: 0, dy: -(home.frame.minY - height * 0.18))
                ), withVelocity: .slow, thenHoldForDuration: 0.3)
            }
            capture(named: "habit-templates-\(run.name)-03-home")
            app.terminate()

            launch(appearance: run.appearance, extraArguments: run.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let emptyTab = app.tabBars.buttons[label("habits")]
            XCTAssertTrue(emptyTab.waitForExistence(timeout: 10))
            emptyTab.tap()
            let seeAll = app.buttons["see-all-templates"].firstMatch
            XCTAssertTrue(findByScrolling(seeAll), "The empty Habits tab didn't list templates")
            capture(named: "habit-templates-\(run.name)-04-empty")
            app.terminate()
        }
    }

    func test_captureSymmetrySheets() {
        for appearance in ["dark", "light"] {
            launch(appearance: appearance)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()

            // By identifier, and tapped only once the scroll has come to
            // rest mid-screen: the card sits right under "Today's doses",
            // so a tap while a swipe is still coasting lands on a dose row
            // and opens "Log dose" instead.
            let checkIn = app.buttons["daily-check-in-card"].firstMatch
            if findByScrolling(checkIn) {
                let midline = app.windows.firstMatch.frame.midY
                drag(by: midline - checkIn.frame.midY)
                checkIn.tap()
                let sheetTitle = app.navigationBars.matching(NSPredicate(
                    format: "identifier == 'Edit check-in' OR identifier == 'How are you feeling?'"
                )).firstMatch
                XCTAssertTrue(sheetTitle.waitForExistence(timeout: 5))
                capture(named: "sym-\(appearance)-01-checkin")
                closeSheet("Cancel")
            }

            scrollToTop()
            let sleep = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Sleep,'")).firstMatch
            if findByScrolling(sleep) {
                sleep.tap()
                capture(named: "sym-\(appearance)-02-sleep")
                closeSheet("Done")
            }

            let train = app.tabBars.buttons["Train"]
            XCTAssertTrue(train.waitForExistence(timeout: 10))
            train.tap()
            app.dismissOverlaysIfNeeded()
            discardLeftoverWorkout()
            let plan = app.buttons["Plan a workout"].firstMatch
            if findByScrolling(plan) {
                plan.tap()
                XCTAssertTrue(app.navigationBars["Plan a workout"].waitForExistence(timeout: 10))
                capture(named: "sym-\(appearance)-03-builder")
                let back = app.buttons.matching(NSPredicate(format: "label == 'Back'")).firstMatch
                if back.waitForExistence(timeout: 5) {
                    back.tap()
                    capture(named: "sym-\(appearance)-04-builder-picked")
                    app.swipeUp()
                    capture(named: "sym-\(appearance)-05-builder-bottom")
                }
                closeSheet("Cancel")
            }
            app.terminate()
        }
    }

    /// Plan a workout end to end: the picker, a picked muscle, the built
    /// session with its step pictures, the equipment profile for the gym
    /// and for home, and a home session built from that kit.
    func test_captureSessionBuilder() {
        for appearance in ["dark", "light"] {
            openSessionBuilder(appearance: appearance, location: "gym")
            capture(named: "builder-\(appearance)-01-picker")

            let chest = app.buttons["Chest"].firstMatch
            XCTAssertTrue(findByScrolling(chest))
            chest.tap()
            Thread.sleep(forTimeInterval: 0.8)
            capture(named: "builder-\(appearance)-02-picked")
            app.swipeUp()
            capture(named: "builder-\(appearance)-03-picked-bottom")

            createWorkout()
            capture(named: "builder-\(appearance)-04-plan")
            app.swipeUp()
            Thread.sleep(forTimeInterval: 0.6)
            capture(named: "builder-\(appearance)-05-plan-scrolled")

            // Back opens the picker at its top; a swipe down here would
            // pull the sheet closed.
            app.buttons["Back"].firstMatch.tap()
            Thread.sleep(forTimeInterval: 0.6)
            openEquipment()
            capture(named: "builder-\(appearance)-06-equipment-gym")
            app.terminate()

            // Home gets its own launch: the place is read from the argument
            // domain, so the run does not depend on tapping inside the
            // stacked equipment sheet.
            openSessionBuilder(appearance: appearance, location: "home")
            let abs = app.buttons["Abs"].firstMatch
            XCTAssertTrue(findByScrolling(abs))
            abs.tap()
            createWorkout()
            capture(named: "builder-\(appearance)-07-plan-home-abs")
            app.swipeUp()
            Thread.sleep(forTimeInterval: 0.6)
            capture(named: "builder-\(appearance)-08-plan-home-abs-scrolled")
            app.buttons["Back"].firstMatch.tap()
            Thread.sleep(forTimeInterval: 0.6)
            openEquipment()
            capture(named: "builder-\(appearance)-09-equipment-home")
            app.terminate()
        }
    }

    /// Swiping a planned exercise opens its next-best list; in the
    /// workout, the Swap pill trades the current lift and offers Undo.
    func test_captureExerciseSwap() {
        for appearance in ["dark", "light"] {
            openSessionBuilder(appearance: appearance, location: "gym")
            let chest = app.buttons["Chest"].firstMatch
            XCTAssertTrue(findByScrolling(chest))
            chest.tap()
            createWorkout()
            let first = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Exercise 1,'")).firstMatch
            XCTAssertTrue(first.waitForExistence(timeout: 5))
            first.swipeLeft()
            XCTAssertTrue(app.navigationBars["Swap exercise"].waitForExistence(timeout: 5))
            capture(named: "swap-\(appearance)-01-builder-sheet")
            let best = app.buttons["swap-option-0"].firstMatch
            XCTAssertTrue(best.waitForExistence(timeout: 5))
            best.tap()
            Thread.sleep(forTimeInterval: 0.8)
            capture(named: "swap-\(appearance)-02-builder-swapped")

            let start = app.buttons["Start workout"].firstMatch
            XCTAssertTrue(start.waitForExistence(timeout: 5))
            start.tap()
            let swap = app.buttons["Swap"].firstMatch
            XCTAssertTrue(swap.waitForExistence(timeout: 10))
            Thread.sleep(forTimeInterval: 1)
            capture(named: "swap-\(appearance)-03-workout")
            swap.tap()
            let undo = app.buttons["Undo swap"].firstMatch
            XCTAssertTrue(undo.waitForExistence(timeout: 5))
            capture(named: "swap-\(appearance)-04-workout-swapped")
            undo.press(forDuration: 1.0)
            Thread.sleep(forTimeInterval: 0.6)
            capture(named: "swap-\(appearance)-05-workout-menu")
            // Tap the set hint under the menu: the menu covers the top
            // third, and a tap on it picks an item instead of closing it.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.66)).tap()
            Thread.sleep(forTimeInterval: 0.8)
            discardLeftoverWorkout()
            app.terminate()
        }
    }

    private func openSessionBuilder(appearance: String, location: String) {
        launch(appearance: appearance, extraArguments: ["-equipmentProfile.location.v1", location])
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
        app.dismissOverlaysIfNeeded()
        let train = app.tabBars.buttons["Train"]
        XCTAssertTrue(train.waitForExistence(timeout: 10))
        train.tap()
        app.dismissOverlaysIfNeeded()
        discardLeftoverWorkout()
        let plan = app.buttons["Plan a workout"].firstMatch
        XCTAssertTrue(findByScrolling(plan))
        plan.tap()
        XCTAssertTrue(app.navigationBars["Plan a workout"].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1)
    }

    private func createWorkout() {
        let create = app.buttons["Create workout"].firstMatch
        XCTAssertTrue(create.waitForExistence(timeout: 5))
        create.tap()
        XCTAssertTrue(app.navigationBars["Your workout"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
    }

    private func openEquipment() {
        let equipment = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Equipment'")).firstMatch
        XCTAssertTrue(equipment.waitForExistence(timeout: 5))
        equipment.tap()
        // Titled "Equipment · Gym" / "Equipment · Home".
        let sheet = app.navigationBars.matching(NSPredicate(format: "identifier BEGINSWITH 'Equipment'")).firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.6)
    }

    /// A recipe's method list and cooking mode, for before/after shots of
    /// the step layout: the list untouched, then with step 1 ticked, then
    /// cooking mode on a step with a timer (idle and running) and on a
    /// later step.
    /// The seasonings under a recipe's ingredients (needed ones, then the
    /// optional extras), the method line that lists them, and cooking mode
    /// with an optional one on its step.
    func test_captureRecipeSeasonings() {
        let variants: [(name: String, appearance: String, args: [String], labels: [String: String])] = [
            ("sv-dark", "dark", ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"],
             ["meals": "Måltider", "title": "Lax med rostade rotfrukter", "seasonings": "Kryddor",
              "method": "Gör så här", "cook": "Laga steg för steg", "next": "Nästa steg"]),
            ("en-light", "light", ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"],
             ["meals": "Meals", "title": "Salmon with roasted root vegetables", "seasonings": "Seasonings",
              "method": "Method", "cook": "Cook step by step", "next": "Next step"]),
        ]
        for variant in variants {
            let label = { (key: String) in variant.labels[key] ?? key }
            launch(appearance: variant.appearance,
                   extraArguments: variant.args + ["--recipe-fixture", "prep-salmon-root-vegetables"])
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let meals = app.tabBars.buttons[label("meals")]
            XCTAssertTrue(meals.waitForExistence(timeout: 10))
            meals.tap()
            app.dismissOverlaysIfNeeded()
            XCTAssertTrue(app.staticTexts[label("title")].firstMatch.waitForExistence(timeout: 10))

            let seasonings = app.staticTexts[label("seasonings")].firstMatch
            XCTAssertTrue(findByScrolling(seasonings))
            let top = app.windows.firstMatch.frame.minY + 160
            drag(by: top - seasonings.frame.minY)
            capture(named: "seasonings-\(variant.name)-00-list")

            let method = app.staticTexts[label("method")].firstMatch
            XCTAssertTrue(findByScrolling(method))
            drag(by: app.windows.firstMatch.frame.minY + 120 - method.frame.minY)
            capture(named: "seasonings-\(variant.name)-01-method")

            let cook = app.buttons[label("cook")].firstMatch
            XCTAssertTrue(findByScrolling(cook))
            let midline = app.windows.firstMatch.frame.midY
            if cook.frame.midY > midline { drag(by: midline - cook.frame.midY) }
            cook.tap()
            capture(named: "seasonings-\(variant.name)-02-cook-step1")
            let next = app.buttons[label("next")].firstMatch
            if next.waitForExistence(timeout: 3) {
                next.tap()
                next.tap()
                capture(named: "seasonings-\(variant.name)-03-cook-step3")
            }
            app.terminate()
        }
    }

    /// The three dishes rewritten after they tasted flat, in Swedish:
    /// ingredients with seasonings, then the method.
    func test_captureRewrittenRecipes() {
        let dishes = [
            ("prep-pork-tenderloin-gorgonzola-potatoes", "Fläskfilé med gorgonzolasås och potatis"),
            ("prep-bacon-wrapped-cheese-chicken-potatoes", "Baconlindad ostfylld kycklingfilé med gräddsås och potatis"),
            ("prep-cod-shrimp-brown-butter-potatoes", "Torskrygg med räkor, brynt smör och potatis"),
        ]
        for (index, dish) in dishes.enumerated() {
            launch(appearance: "dark",
                   extraArguments: ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE", "--recipe-fixture", dish.0])
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let meals = app.tabBars.buttons["Måltider"]
            XCTAssertTrue(meals.waitForExistence(timeout: 10))
            meals.tap()
            app.dismissOverlaysIfNeeded()
            XCTAssertTrue(app.staticTexts[dish.1].firstMatch.waitForExistence(timeout: 10))
            let top = app.windows.firstMatch.frame.minY + 120
            // The card header is one combined element: "Ingredienser, Du
            // har 0 av 15 ingredienser".
            let ingredients = app.descendants(matching: .any).matching(
                NSPredicate(format: "label BEGINSWITH 'Ingredienser,'")).firstMatch
            XCTAssertTrue(findByScrolling(ingredients) || findByScrollingBack(ingredients))
            drag(by: top - ingredients.frame.minY)
            capture(named: "rewritten-\(index)-00-ingredients")
            let method = app.staticTexts["Gör så här"].firstMatch
            XCTAssertTrue(findByScrolling(method))
            drag(by: top - method.frame.minY)
            capture(named: "rewritten-\(index)-01-method")
            drag(by: -500)
            capture(named: "rewritten-\(index)-02-method-end")
            app.terminate()
        }
    }

    func test_captureRecipeSteps() {
        for appearance in ["dark", "light"] {
            launch(appearance: appearance, extraArguments: ["--recipe-fixture", "prep-meatballs-cream-sauce"])
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            openRecipe(named: "Meatballs in cream sauce with potatoes")
            app.swipeUp()
            capture(named: "recipe-\(appearance)-00-serving")
            app.swipeDown()

            let method = app.staticTexts["Method"].firstMatch
            XCTAssertTrue(findByScrolling(method))
            let top = app.windows.firstMatch.frame.minY + 120
            drag(by: top - method.frame.minY)
            capture(named: "recipe-\(appearance)-01-method")

            let stepOne = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Step 1:'")).firstMatch
            if stepOne.waitForExistence(timeout: 3) {
                stepOne.tap()
                capture(named: "recipe-\(appearance)-02-method-step1-done")
                stepOne.tap()
            }
            drag(by: -400)
            capture(named: "recipe-\(appearance)-03-method-bottom")

            let cook = app.buttons["Cook step by step"].firstMatch
            XCTAssertTrue(findByScrolling(cook))
            // Lift it clear of the floating Log button and tab bar, which
            // would otherwise take the tap.
            let midline = app.windows.firstMatch.frame.midY
            if cook.frame.midY > midline { drag(by: midline - cook.frame.midY) }
            cook.tap()
            capture(named: "recipe-\(appearance)-04-cook-step1")
            let timer = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Timer'")).firstMatch
            if timer.waitForExistence(timeout: 3) {
                timer.tap()
                capture(named: "recipe-\(appearance)-05-cook-timer-running")
            }
            let next = app.buttons["Next step"].firstMatch
            if next.waitForExistence(timeout: 3) {
                next.tap()
                capture(named: "recipe-\(appearance)-06-cook-step2")
                next.tap()
                next.tap()
                next.tap()
                capture(named: "recipe-\(appearance)-07-cook-last")
            }
            app.terminate()
        }
    }

    /// The recipe library: shelves while browsing, then stacked quick
    /// filters with the result count and sort menu.
    func test_captureRecipeLibraryFilters() {
        for appearance in ["dark", "light"] {
            launch(appearance: appearance)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let meals = app.tabBars.buttons["Meals"]
            XCTAssertTrue(meals.waitForExistence(timeout: 10))
            meals.tap()
            app.dismissOverlaysIfNeeded()
            let seeAll = app.buttons["See all"].firstMatch
            XCTAssertTrue(findByScrolling(seeAll))
            seeAll.tap()
            XCTAssertTrue(app.staticTexts["Recipes & meal prep"].firstMatch.waitForExistence(timeout: 10))
            capture(named: "recipes-\(appearance)-00-top")
            app.swipeUp()
            capture(named: "recipes-\(appearance)-01-shelves")

            let mealPrep = app.buttons["Meal prep"].firstMatch
            XCTAssertTrue(findByScrolling(mealPrep))
            mealPrep.tap()
            let simple = app.buttons["Simple"].firstMatch
            if simple.waitForExistence(timeout: 3) { simple.tap() }
            Thread.sleep(forTimeInterval: 0.6)
            capture(named: "recipes-\(appearance)-02-simple-meal-prep")

            let sort = app.buttons["Sort recipes"].firstMatch
            if sort.waitForExistence(timeout: 3) {
                sort.tap()
                capture(named: "recipes-\(appearance)-03-sort-menu")
                let protein = app.buttons["Most protein"].firstMatch
                if protein.waitForExistence(timeout: 3) { protein.tap() }
                Thread.sleep(forTimeInterval: 0.6)
                capture(named: "recipes-\(appearance)-04-most-protein")
            }
            app.terminate()
        }
    }

    /// Every surface that shows the protein / carbs / fat icons: the
    /// diary rows, the food library, and the targets editor.
    func test_captureMacroIcons() {
        for appearance in ["dark", "light"] {
            launch(appearance: appearance)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let meals = app.tabBars.buttons["Meals"]
            XCTAssertTrue(meals.waitForExistence(timeout: 10))
            meals.tap()
            app.dismissOverlaysIfNeeded()
            capture(named: "macro-\(appearance)-01-meals")

            let chip = app.descendants(matching: .any)
                .matching(NSPredicate(format: "label CONTAINS 'grams protein'")).firstMatch
            if findByScrolling(chip) {
                capture(named: "macro-\(appearance)-02-diary")
            }

            scrollToTop()
            let logFood = app.buttons["Log food"].firstMatch
            if findByScrolling(logFood) {
                logFood.tap()
                let search = app.buttons["Search foods"].firstMatch
                if search.waitForExistence(timeout: 5) {
                    search.tap()
                    Thread.sleep(forTimeInterval: 1.5)
                    capture(named: "macro-\(appearance)-03-library")
                    closeSheet("Close")
                    closeSheet("Done")
                }
            }

            scrollToTop()
            let targets = app.buttons["Edit targets"].firstMatch
            if findByScrolling(targets) {
                targets.tap()
                Thread.sleep(forTimeInterval: 1)
                capture(named: "macro-\(appearance)-04-targets")
                app.swipeUp()
                capture(named: "macro-\(appearance)-05-targets-macros")
            }
            app.terminate()
        }
    }

    /// The Meals tab's nutrition rings on demo data, in both appearances.
    func test_captureNutritionRings() {
        for appearance in ["dark", "light"] {
            launch(appearance: appearance)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()

            let meals = app.tabBars.buttons["Meals"]
            XCTAssertTrue(meals.waitForExistence(timeout: 10))
            meals.tap()
            app.dismissOverlaysIfNeeded()
            capture(named: "rings-\(appearance)-01-under")

            app.terminate()
        }
    }

    /// The routine list from `--routines-fixture` (full body, push, pull,
    /// legs, shoulders, abs): each card's body figure lights the muscles
    /// its exercises work, in Swedish dark, English light and the largest
    /// accessibility size.
    func test_captureRoutineFigures() {
        let variants: [(name: String, appearance: String, arguments: [String])] = [
            ("sv-dark", "dark", ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"]),
            ("en-light", "light", []),
            ("xxxl-dark", "dark", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]),
        ]
        for variant in variants {
            launch(appearance: variant.appearance, extraArguments: ["--routines-fixture"] + variant.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let train = app.tabBars.buttons.element(boundBy: 1)
            XCTAssertTrue(train.waitForExistence(timeout: 10))
            train.tap()
            app.dismissOverlaysIfNeeded()
            let routines = app.buttons.matching(NSPredicate(format: "label IN %@", ["Routines", "Rutiner"])).firstMatch
            // At accessibility sizes the section pills become a menu.
            if !routines.waitForExistence(timeout: 5) {
                let menu = app.buttons.matching(NSPredicate(format: "label == %@", "Section")).firstMatch
                XCTAssertTrue(menu.waitForExistence(timeout: 5), app.debugDescription)
                menu.tap()
            }
            XCTAssertTrue(routines.waitForExistence(timeout: 5))
            routines.tap()
            Thread.sleep(forTimeInterval: 1.5)
            capture(named: "routine-figures-\(variant.name)-01-top")
            app.swipeUp()
            Thread.sleep(forTimeInterval: 1)
            capture(named: "routine-figures-\(variant.name)-02-more")
            app.terminate()
        }
    }

    /// The calisthenics figures: every ladder strip (the front lever playing
    /// its unlock first), then every step's top and bottom, in Swedish dark,
    /// English light and the largest text size.
    func test_captureSkillFigures() {
        let variants: [(name: String, appearance: String, arguments: [String])] = [
            ("sv-dark", "dark", ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"]),
            ("en-light", "light", []),
            ("xxxl-dark", "dark", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]),
        ]
        for variant in variants {
            launch(appearance: variant.appearance, extraArguments: ["--skill-figures-fixture"] + variant.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            let gallery = app.descendants(matching: .any)["skill-figures-gallery"].firstMatch
            XCTAssertTrue(gallery.waitForExistence(timeout: 15), app.debugDescription)
            // Mid-unlock: the ring has filled and the figure is moving into
            // the new step.
            captureNow(named: "skill-figures-\(variant.name)-00-unlocking", after: 1.4)
            capture(named: "skill-figures-\(variant.name)-01-top")
            for page in 2...12 {
                app.swipeUp()
                capture(named: String(format: "skill-figures-%@-%02d", variant.name, page))
            }
            app.terminate()
        }
    }

    /// Swapping in a saved routine: a part swipe on the "Axlar" fixture's
    /// military press shows Swap beside Delete, Swap opens the next-best
    /// list with the bar | dumbbells toggle, the toggle puts the dumbbell
    /// press in the slot, and the toast's Undo puts the bar press back.
    func test_captureRoutineSwap() {
        let variants: [(name: String, appearance: String, arguments: [String], words: [String: String])] = [
            ("sv-dark", "dark", ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"],
             ["press": "Stående militärpress", "Swap": "Byt", "Undo": "Ångra"]),
            ("en-light", "light", [], ["press": "Standing Military Press", "Swap": "Swap", "Undo": "Undo"]),
            ("xxxl-dark", "dark", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"],
             ["press": "Standing Military Press", "Swap": "Swap", "Undo": "Undo"]),
        ]
        for (number, variant) in variants.enumerated() {
            launch(appearance: variant.appearance, extraArguments: ["--routines-fixture"] + variant.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let train = app.tabBars.buttons.element(boundBy: 1)
            XCTAssertTrue(train.waitForExistence(timeout: 10))
            train.tap()
            app.dismissOverlaysIfNeeded()
            let routines = app.buttons.matching(NSPredicate(format: "label IN %@", ["Routines", "Rutiner"])).firstMatch
            if !routines.waitForExistence(timeout: 5) {
                let menu = app.buttons.matching(NSPredicate(format: "label == %@", "Section")).firstMatch
                XCTAssertTrue(menu.waitForExistence(timeout: 5), app.debugDescription)
                menu.tap()
            }
            XCTAssertTrue(routines.waitForExistence(timeout: 5))
            routines.tap()
            let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Axlar,'")).firstMatch
            XCTAssertTrue(findByScrolling(card))
            card.tap()
            let press = app.staticTexts[variant.words["press"]!].firstMatch
            XCTAssertTrue(press.waitForExistence(timeout: 10))
            Thread.sleep(forTimeInterval: 1)
            capture(named: "routine-swap-\(variant.name)-01-routine")
            // A slow part swipe: a fast full swipe would run Delete.
            let window = app.windows.firstMatch.frame
            let origin = app.coordinate(withNormalizedOffset: .zero)
            let from = origin.withOffset(CGVector(dx: window.width * 0.85, dy: press.frame.midY))
            let to = origin.withOffset(CGVector(dx: window.width * 0.45, dy: press.frame.midY))
            from.press(forDuration: 0.1, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.2)
            let swap = app.buttons[variant.words["Swap"]!].firstMatch
            XCTAssertTrue(swap.waitForExistence(timeout: 5), app.debugDescription)
            Thread.sleep(forTimeInterval: 0.6)
            capture(named: "routine-swap-\(variant.name)-02-swipe")
            swap.tap()
            let toggle = app.buttons["workout-kit-toggle"].firstMatch
            XCTAssertTrue(toggle.waitForExistence(timeout: 5), app.debugDescription)
            Thread.sleep(forTimeInterval: 1)
            capture(named: "routine-swap-\(variant.name)-03-sheet")
            toggle.tap()
            Thread.sleep(forTimeInterval: 1.2)
            capture(named: "routine-swap-\(variant.name)-04-swapped")
            // The toast's Undo puts the bar press back, which also leaves
            // the saved routine as the next run expects it. The last run
            // has no next one, and at accessibility sizes the slower
            // capture can outlast the toast.
            guard number < variants.count - 1 else { app.terminate(); continue }
            let undo = app.buttons[variant.words["Undo"]!].firstMatch
            XCTAssertTrue(undo.waitForExistence(timeout: 3), app.debugDescription)
            undo.tap()
            XCTAssertTrue(press.waitForExistence(timeout: 5))
            Thread.sleep(forTimeInterval: 0.8)
            capture(named: "routine-swap-\(variant.name)-05-undone")
            app.terminate()
        }
    }

    /// The week's energy balance line under the day's macros on Meals,
    /// from the seeded six past days; Swedish dark and light, English dark
    /// and the largest accessibility size.
    func test_captureEnergyBalance() {
        let variants: [(name: String, appearance: String, arguments: [String])] = [
            ("sv-dark", "dark", ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"]),
            ("sv-light", "light", ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"]),
            ("en-dark", "dark", []),
            ("sv-xxxl", "dark", ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE",
                                 "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]),
        ]
        for variant in variants {
            launch(appearance: variant.appearance, extraArguments: variant.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let meals = app.tabBars.buttons.element(boundBy: 2)
            XCTAssertTrue(meals.waitForExistence(timeout: 10))
            meals.tap()
            app.dismissOverlaysIfNeeded()
            Thread.sleep(forTimeInterval: 1.5)
            let line = app.buttons["meals-energy-balance"]
            XCTAssertTrue(line.waitForExistence(timeout: 10))
            if !line.isHittable { app.swipeUp() }
            Thread.sleep(forTimeInterval: 1)
            capture(named: "balance-\(variant.name)-01-meals")
            line.tap()
            Thread.sleep(forTimeInterval: 1.5)
            capture(named: "balance-\(variant.name)-02-targets")
            app.terminate()
        }
    }

    /// The Meals page top and its diary (amounts with piece counts, one
    /// picture tile, plain macro read-outs, the streak row) in Swedish
    /// dark, English light and the largest accessibility size.
    func test_captureMealsDiary() {
        let variants: [(name: String, appearance: String, arguments: [String])] = [
            ("sv-dark", "dark", ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"]),
            ("en-light", "light", []),
            ("xxxl-dark", "dark", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]),
        ]
        for variant in variants {
            launch(appearance: variant.appearance, extraArguments: variant.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let meals = app.tabBars.buttons.element(boundBy: 2)
            XCTAssertTrue(meals.waitForExistence(timeout: 10))
            meals.tap()
            app.dismissOverlaysIfNeeded()
            Thread.sleep(forTimeInterval: 1)
            capture(named: "meals-diary-\(variant.name)-01-top")
            app.swipeUp()
            Thread.sleep(forTimeInterval: 1)
            capture(named: "meals-diary-\(variant.name)-02-diary")
            app.swipeUp()
            Thread.sleep(forTimeInterval: 1)
            capture(named: "meals-diary-\(variant.name)-03-streak")
            app.terminate()
        }
    }

    /// The diary's pictures from `--food-pictures-fixture`: a meal scanned
    /// from a photo shows that photo, McFlurry and a cheeseburger meal
    /// their own food, an unknown food a neutral glyph; Swedish dark,
    /// English light and the largest accessibility size.
    func test_captureFoodPictures() {
        let variants: [(name: String, appearance: String, arguments: [String])] = [
            ("sv-dark", "dark", ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"]),
            ("en-light", "light", []),
            ("xxxl-dark", "dark", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]),
        ]
        for variant in variants {
            launch(appearance: variant.appearance, extraArguments: variant.arguments + ["--food-pictures-fixture"])
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let meals = app.tabBars.buttons.element(boundBy: 2)
            XCTAssertTrue(meals.waitForExistence(timeout: 10))
            meals.tap()
            app.dismissOverlaysIfNeeded()
            Thread.sleep(forTimeInterval: 2)
            capture(named: "food-pictures-\(variant.name)-01-top")
            app.swipeUp()
            Thread.sleep(forTimeInterval: 1)
            capture(named: "food-pictures-\(variant.name)-02-diary")
            app.swipeUp()
            Thread.sleep(forTimeInterval: 1)
            capture(named: "food-pictures-\(variant.name)-03-more")
            app.terminate()
        }
    }

    /// Every edit sheet from `-editorGallery <id>`, top and scrolled. One
    /// test per variant, so each fits a Screenshots run's time budget.
    func test_captureEditorSheetsSwedishDark() {
        captureEditorSheets(variant: "sv-dark", appearance: "dark",
                            arguments: ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"])
    }

    func test_captureEditorSheetsEnglishLight() {
        captureEditorSheets(variant: "en-light", appearance: "light", arguments: [])
    }

    func test_captureEditorSheetsLargestText() {
        captureEditorSheets(variant: "xxxl-dark", appearance: "dark",
                            arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
    }

    private func captureEditorSheets(variant: String, appearance: String, arguments: [String]) {
        let ids = [
            "custom-food", "edit-nutrition", "food-portion", "meal-description",
            "recipe-editor", "recipe-component", "replace-food", "fridge-item",
            "workout-saved", "custom-exercise", "journal-note", "journal-history",
            "lab-entry", "lab-scan", "protocol-note", "edit-today",
            "edit-biomarkers", "weigh-ins",
        ]
        for id in ids {
            launch(appearance: appearance, extraArguments: ["-editorGallery", id] + arguments)
            continueAfterFailure = true
            _ = app.wait(for: .runningForeground, timeout: 15)
            let sheet = app.descendants(matching: .any)["editor-gallery-\(id)"].firstMatch
            if !sheet.waitForExistence(timeout: 8) {
                app.dismissOverlaysIfNeeded()
                _ = sheet.waitForExistence(timeout: 5)
            }
            capture(named: "editor-\(id)-\(variant)-01-top")
            app.swipeUp()
            Thread.sleep(forTimeInterval: 0.5)
            attach(app.screenshot(), named: "editor-\(id)-\(variant)-02-scrolled")
            app.terminate()
        }
    }

    /// "Edit meal" on a three-food dinner from `--meal-editor-fixture`:
    /// the food rows, then one food weighed up and one removed, then the
    /// Add food search, in Swedish dark, English light and at the largest
    /// accessibility size.
    func test_captureMealEditor() {
        let variants: [(name: String, appearance: String, arguments: [String])] = [
            ("sv-dark", "dark", ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"]),
            ("en-light", "light", []),
            ("xxxl-dark", "dark", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]),
        ]
        for variant in variants {
            launch(appearance: variant.appearance, extraArguments: ["--meal-editor-fixture"] + variant.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let meals = app.tabBars.buttons.element(boundBy: 2)
            XCTAssertTrue(meals.waitForExistence(timeout: 10))
            meals.tap()
            let add = app.buttons["meal-food-add"].firstMatch
            XCTAssertTrue(add.waitForExistence(timeout: 10), "Meal editor did not open")
            Thread.sleep(forTimeInterval: 1)
            capture(named: "meal-editor-\(variant.name)-01-top")
            XCTAssertTrue(findByScrolling(add), "Add food not found")
            capture(named: "meal-editor-\(variant.name)-02-foods")
            let more = app.buttons.matching(identifier: "meal-food-more").firstMatch
            if more.exists && more.isHittable {
                more.tap()
                more.tap()
            }
            let removes = app.buttons.matching(identifier: "meal-food-remove")
            if removes.count > 2 {
                let last = removes.element(boundBy: 2)
                if last.isHittable { last.tap() }
            }
            Thread.sleep(forTimeInterval: 1)
            capture(named: "meal-editor-\(variant.name)-03-edited")
            if add.isHittable {
                add.tap()
                Thread.sleep(forTimeInterval: 1.5)
                capture(named: "meal-editor-\(variant.name)-04-add")
                // Smart search: an amount plus a Swedish word finds the
                // seeded "Chicken rice bowl" lunch and adds 200 g of it.
                let field = app.searchFields.firstMatch
                if field.waitForExistence(timeout: 5) {
                    field.tap()
                    field.typeText(variant.name.hasPrefix("sv") ? "200 g kyckling" : "200g chiken")
                    Thread.sleep(forTimeInterval: 2.5)
                    let hit = app.buttons.containing(NSPredicate(format: "label CONTAINS[c] %@", "Chicken rice bowl")).firstMatch
                    if hit.waitForExistence(timeout: 5) && hit.isHittable { hit.tap() }
                    Thread.sleep(forTimeInterval: 1)
                    capture(named: "meal-editor-\(variant.name)-05-smart-search")
                }
            }
            app.terminate()
        }
    }

    /// Logging food in words: "Type or dictate" in Log food, the words sheet with its Dictate row, and
    /// "Add food by text or voice" on a scan review with its sheet, in
    /// Swedish dark, English light and at the largest accessibility size.
    func test_captureTypeOrDictate() {
        let variants: [(name: String, appearance: String, arguments: [String], sv: Bool)] = [
            ("sv-dark", "dark", ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"], true),
            ("en-light", "light", [], false),
            ("xxxl-dark", "dark", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"], false),
        ]
        for variant in variants {
            func label(_ en: String, _ sv: String) -> String { variant.sv ? sv : en }
            launch(appearance: variant.appearance, extraArguments: variant.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let meals = app.tabBars.buttons.element(boundBy: 2)
            XCTAssertTrue(meals.waitForExistence(timeout: 10))
            meals.tap()
            let logFood = app.buttons[label("Log food", "Logga mat")].firstMatch
            XCTAssertTrue(findByScrolling(logFood), "Log food not found")
            logFood.tap()
            let words = app.buttons[label("Type or dictate", "Skriv eller diktera")].firstMatch
            XCTAssertTrue(words.waitForExistence(timeout: 5), "Type or dictate missing from Log food")
            capture(named: "words-\(variant.name)-02-menu")
            words.tap()
            // The one-time AI sharing consent comes first on a fresh install.
            let allow = app.buttons[label("Allow", "Tillåt")].firstMatch
            if allow.waitForExistence(timeout: 3) { allow.tap() }
            let field = app.descendants(matching: .any)["meal-description-field"].firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 10), "Words sheet did not open")
            Thread.sleep(forTimeInterval: 1)
            capture(named: "words-\(variant.name)-03-sheet")
            // Focus on appear can be lost when the consent sheet closes first.
            field.tap()
            field.typeText(label("Double cheeseburger medium meal with a Fanta", "Dubbel cheeseburgare mellanmeny med Fanta"))
            Thread.sleep(forTimeInterval: 0.5)
            capture(named: "words-\(variant.name)-04-typed")
            app.terminate()

            launch(appearance: variant.appearance, extraArguments: ["--food-review-fixture"] + variant.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let mealsAgain = app.tabBars.buttons.element(boundBy: 2)
            XCTAssertTrue(mealsAgain.waitForExistence(timeout: 10))
            mealsAgain.tap()
            let logAgain = app.buttons[label("Log food", "Logga mat")].firstMatch
            XCTAssertTrue(findByScrolling(logAgain))
            logAgain.tap()
            let scan = app.buttons[label("Scan meal photo", "Skanna måltidsfoto")].firstMatch
            XCTAssertTrue(scan.waitForExistence(timeout: 5))
            scan.tap()
            let resume = app.buttons[label("Resume review", "Fortsätt granskningen")].firstMatch
            XCTAssertTrue(resume.waitForExistence(timeout: 10))
            resume.tap()
            let add = app.buttons["meal-scan-add-words"].firstMatch
            XCTAssertTrue(add.waitForExistence(timeout: 10), "Add food by text or voice missing from the review")
            for _ in 0..<5 where !add.isHittable { app.swipeUp() }
            Thread.sleep(forTimeInterval: 1)
            capture(named: "words-\(variant.name)-05-review-add")
            add.tap()
            XCTAssertTrue(app.descendants(matching: .any)["meal-description-dictate"].waitForExistence(timeout: 10))
            Thread.sleep(forTimeInterval: 1)
            capture(named: "words-\(variant.name)-06-add-sheet")
            app.terminate()
        }
    }

    /// Barcodes after a meal photo, from `--package-scan-fixture`: the
    /// review's "Scan package barcodes" row, the package found and matched
    /// to the scan's yoghurt, the plate with it ticked, and the review row
    /// "From the package" with the scan's grams kept, in Swedish dark,
    /// English light and at the largest accessibility size.
    func test_capturePackageScan() {
        let variants: [(name: String, appearance: String, arguments: [String], sv: Bool)] = [
            ("sv-dark", "dark", ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"], true),
            ("en-light", "light", [], false),
            ("xxxl-dark", "dark", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"], false),
        ]
        for variant in variants {
            func label(_ en: String, _ sv: String) -> String { variant.sv ? sv : en }
            launch(appearance: variant.appearance,
                   extraArguments: ["--food-review-fixture", "--package-scan-fixture"] + variant.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let meals = app.tabBars.buttons.element(boundBy: 2)
            XCTAssertTrue(meals.waitForExistence(timeout: 10))
            meals.tap()
            let logFood = app.buttons[label("Log food", "Logga mat")].firstMatch
            XCTAssertTrue(findByScrolling(logFood), "Log food not found")
            logFood.tap()
            let scan = app.buttons[label("Scan meal photo", "Skanna måltidsfoto")].firstMatch
            XCTAssertTrue(scan.waitForExistence(timeout: 5))
            scan.tap()
            let resume = app.buttons[label("Resume review", "Fortsätt granskningen")].firstMatch
            XCTAssertTrue(resume.waitForExistence(timeout: 10))
            resume.tap()
            let packages = app.buttons["meal-scan-packages"].firstMatch
            XCTAssertTrue(packages.waitForExistence(timeout: 10), "Scan package barcodes missing from the review")
            for _ in 0..<6 where !packages.isHittable { app.swipeUp() }
            Thread.sleep(forTimeInterval: 1)
            capture(named: "packages-\(variant.name)-01-review-row")
            packages.tap()
            let digits = app.descendants(matching: .any)["package-scan-digits"].firstMatch
            XCTAssertTrue(digits.waitForExistence(timeout: 10), "Package scan sheet did not open")
            Thread.sleep(forTimeInterval: 1)
            capture(named: "packages-\(variant.name)-02-sheet")
            digits.tap()
            digits.typeText("7300000000011")
            app.buttons["package-scan-look-up"].firstMatch.tap()
            let use = app.buttons["package-scan-use"].firstMatch
            XCTAssertTrue(use.waitForExistence(timeout: 10), "Package was not found")
            Thread.sleep(forTimeInterval: 1)
            capture(named: "packages-\(variant.name)-03-found")
            use.tap()
            XCTAssertTrue(app.staticTexts[label("From the package", "Från förpackningen")].firstMatch
                .waitForExistence(timeout: 5), "The plate did not mark the yoghurt as from the package")
            Thread.sleep(forTimeInterval: 1)
            capture(named: "packages-\(variant.name)-04-plate")
            // The granola is at home: one tap instead of a scan.
            let fridgeRow = app.buttons["package-scan-fridge"].firstMatch
            XCTAssertTrue(fridgeRow.waitForExistence(timeout: 5), "Fridge products missing from the package sheet")
            for _ in 0..<4 where !fridgeRow.isHittable { app.swipeUp() }
            capture(named: "packages-\(variant.name)-04b-fridge")
            fridgeRow.tap()
            XCTAssertTrue(use.waitForExistence(timeout: 5), "Fridge product did not open")
            Thread.sleep(forTimeInterval: 1)
            capture(named: "packages-\(variant.name)-04c-fridge-found")
            use.tap()
            Thread.sleep(forTimeInterval: 1)
            app.swipeUp()
            capture(named: "packages-\(variant.name)-04d-plate-two")
            app.buttons["package-scan-done"].firstMatch.tap()
            let packaged = app.staticTexts["Grekisk yoghurt 10 %"].firstMatch
            Thread.sleep(forTimeInterval: 1)
            for _ in 0..<6 where !(packaged.exists && packaged.isHittable) { app.swipeDown() }
            capture(named: "packages-\(variant.name)-05-review-matched")
            app.terminate()
        }
    }

    /// The shopping list mid-trip from `--shopping-list-fixture`: its tile
    /// on Meals, the aisles in store order, then the basket and "At home
    /// already" at the bottom, in Swedish dark, English light and at the
    /// largest accessibility size.
    func test_captureShoppingList() {
        let variants: [(name: String, appearance: String, arguments: [String])] = [
            ("sv-dark", "dark", ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"]),
            ("en-light", "light", []),
            ("xxxl-dark", "dark", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]),
        ]
        for variant in variants {
            launch(appearance: variant.appearance, extraArguments: ["--shopping-list-fixture"] + variant.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let meals = app.tabBars.buttons.element(boundBy: 2)
            XCTAssertTrue(meals.waitForExistence(timeout: 10))
            meals.tap()
            app.dismissOverlaysIfNeeded()
            let tile = app.buttons["shopping-list-tile"].firstMatch
            XCTAssertTrue(findByScrolling(tile), "Shopping list tile not found")
            let midline = app.windows.firstMatch.frame.midY
            drag(by: midline - tile.frame.midY)
            capture(named: "shopping-\(variant.name)-00-tile")
            tile.tap()
            XCTAssertTrue(app.descendants(matching: .any)["shopping-list"].waitForExistence(timeout: 10))
            Thread.sleep(forTimeInterval: 1)
            capture(named: "shopping-\(variant.name)-01-top")
            app.swipeUp()
            Thread.sleep(forTimeInterval: 1)
            capture(named: "shopping-\(variant.name)-02-middle")
            let basket = app.descendants(matching: .any)["shopping-basket"]
            for _ in 0..<8 where !(basket.exists && basket.isHittable) {
                app.swipeUp()
            }
            Thread.sleep(forTimeInterval: 1)
            capture(named: "shopping-\(variant.name)-03-basket")
            let finish = app.buttons["shopping-finish"].firstMatch
            if finish.waitForExistence(timeout: 5) {
                finish.tap()
                Thread.sleep(forTimeInterval: 1.5)
                capture(named: "shopping-\(variant.name)-04-finish")
            }
            app.terminate()
        }
    }

    /// The weekly fiber line under the Meals tab's diary, in
    /// Swedish dark, English light and the largest text size.
    /// `--fiber-line-fixture` reads the last week as 17 g a day.
    func test_captureFiberLine() {
        let variants: [(name: String, appearance: String, arguments: [String])] = [
            ("sv-dark", "dark", ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"]),
            ("en-light", "light", []),
            ("xxxl-dark", "dark", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]),
        ]
        for variant in variants {
            launch(appearance: variant.appearance, extraArguments: ["--fiber-line-fixture"] + variant.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let meals = app.tabBars.buttons.element(boundBy: 2)
            XCTAssertTrue(meals.waitForExistence(timeout: 10))
            meals.tap()
            app.dismissOverlaysIfNeeded()
            let line = app.staticTexts
                .matching(NSPredicate(format: "label CONTAINS '17 g a day' OR label CONTAINS '17 g/dag'"))
                .firstMatch
            XCTAssertTrue(findByScrolling(line), "No weekly fiber line under the diary")
            capture(named: "fiber-line-\(variant.name)")
            app.terminate()
        }
    }

    /// The fridge from `--fridge-fixture`: compact rows with their quick
    /// actions, the past-use-by list with "Throw out all", the "Use some"
    /// sheet, and the toast after throwing everything out.
    func test_captureFridge() {
        let variants: [(name: String, appearance: String, arguments: [String])] = [
            ("sv-dark", "dark", ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"]),
            ("en-light", "light", []),
            ("xxxl-dark", "dark", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]),
        ]
        for variant in variants {
            launch(appearance: variant.appearance, extraArguments: ["--fridge-fixture"] + variant.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let meals = app.tabBars.buttons.element(boundBy: 2)
            XCTAssertTrue(meals.waitForExistence(timeout: 10))
            meals.tap()
            app.dismissOverlaysIfNeeded()
            let tile = app.buttons["fridge-tile"].firstMatch
            XCTAssertTrue(findByScrolling(tile), "Fridge tile not found")
            tile.tap()
            Thread.sleep(forTimeInterval: 1.5)
            capture(named: "fridge-\(variant.name)-01-top")
            let throwAll = app.buttons["fridge-throw-out-all"].firstMatch
            XCTAssertTrue(findByScrolling(throwAll), "Throw out all not found")
            let midline = app.windows.firstMatch.frame.midY
            drag(by: midline * 0.6 - throwAll.frame.midY)
            Thread.sleep(forTimeInterval: 1)
            capture(named: "fridge-\(variant.name)-02-expired")
            let use = app.buttons["fridge-use"].firstMatch
            if findByScrolling(use) {
                capture(named: "fridge-\(variant.name)-03-lists")
                use.tap()
                Thread.sleep(forTimeInterval: 1.5)
                capture(named: "fridge-\(variant.name)-04-use-sheet")
                app.swipeDown()
                Thread.sleep(forTimeInterval: 1)
                scrollToTop()
            }
            if findByScrolling(throwAll) {
                throwAll.tap()
                Thread.sleep(forTimeInterval: 1)
                capture(named: "fridge-\(variant.name)-05-thrown-out")
            }
            app.terminate()
        }
    }

    /// The day cards under the diary from the seeded day: the fat balance
    /// and the nutrition analysis card opened.
    func test_captureNutritionDayCards() {
        let variants: [(name: String, appearance: String, arguments: [String])] = [
            ("sv-dark", "dark", ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"]),
            ("en-light", "light", []),
            ("xxxl-dark", "dark", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]),
        ]
        for variant in variants {
            launch(appearance: variant.appearance, extraArguments: variant.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let meals = app.tabBars.buttons.element(boundBy: 2)
            XCTAssertTrue(meals.waitForExistence(timeout: 10))
            meals.tap()
            app.dismissOverlaysIfNeeded()
            let fat = app.descendants(matching: .any)
                .matching(NSPredicate(format: "label BEGINSWITH 'Fat balance' OR label BEGINSWITH 'Fettbalans'"))
                .firstMatch
            XCTAssertTrue(findByScrollingToward(fat), "No fat balance card under the diary")
            let midline = app.windows.firstMatch.frame.midY
            drag(by: midline * 0.5 - fat.frame.midY)
            Thread.sleep(forTimeInterval: 1)
            capture(named: "nutrition-day-\(variant.name)-01-fat")
            drag(by: -midline * 0.5)
            Thread.sleep(forTimeInterval: 1)
            capture(named: "nutrition-day-\(variant.name)-01b-fat-end")
            let analysis = app.buttons
                .matching(NSPredicate(format: "label BEGINSWITH 'Nutrition analysis' OR label BEGINSWITH 'Näringsanalys'"))
                .firstMatch
            XCTAssertTrue(findByScrolling(analysis), "No nutrition analysis card under the fat balance")
            // The open state is remembered on the device, so only open it when closed.
            if let state = analysis.value as? String, state == "Collapsed" || state == "Hopfälld" {
                analysis.tap()
            }
            let opened = app.staticTexts
                .matching(NSPredicate(format: "label == 'Energy split' OR label == 'Energifördelning'"))
                .firstMatch
            XCTAssertTrue(opened.waitForExistence(timeout: 5), "Nutrition analysis did not open")
            drag(by: midline * 0.4 - analysis.frame.midY)
            Thread.sleep(forTimeInterval: 1)
            capture(named: "nutrition-day-\(variant.name)-02-analysis")
            app.swipeUp()
            Thread.sleep(forTimeInterval: 1)
            capture(named: "nutrition-day-\(variant.name)-03-analysis-more")
            app.swipeUp()
            Thread.sleep(forTimeInterval: 1)
            capture(named: "nutrition-day-\(variant.name)-04-analysis-end")
            app.terminate()
        }
    }

    /// The Meals water row in Swedish, in light mode, and at the largest
    /// accessibility size: no quick-add label may be cut.
    func test_captureMealsWaterRow() {
        let variants: [(name: String, appearance: String, arguments: [String])] = [
            ("sv-dark", "dark", ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"]),
            ("en-light", "light", []),
            ("xxxl-dark", "dark", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]),
        ]
        for variant in variants {
            launch(appearance: variant.appearance, extraArguments: variant.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let meals = app.tabBars.buttons.element(boundBy: 2)
            XCTAssertTrue(meals.waitForExistence(timeout: 10))
            meals.tap()
            app.dismissOverlaysIfNeeded()
            let chip = app.buttons["waterQuickAdd"].firstMatch
            XCTAssertTrue(findByScrolling(chip), "Water quick-add not found on Meals")
            capture(named: "water-row-\(variant.name)")
            app.terminate()
        }
    }

    /// Supplements: the list with timing hints, the catalog, and one
    /// entry's dose, timing, combinations and cautions.
    func test_captureSupplementCatalog() {
        let variants: [(name: String, appearance: String, arguments: [String])] = [
            ("sv-dark", "dark", ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"]),
            ("en-light", "light", []),
        ]
        for variant in variants {
            launch(appearance: variant.appearance, extraArguments: variant.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let meals = app.tabBars.buttons.element(boundBy: 2)
            XCTAssertTrue(meals.waitForExistence(timeout: 10))
            meals.tap()
            app.dismissOverlaysIfNeeded()
            let manage = app.buttons["supplementsManage"].firstMatch
            XCTAssertTrue(findByScrolling(manage), "Supplements Manage not found on Meals")
            manage.tap()
            capture(named: "supplements-\(variant.name)-01-list")
            let scan = app.buttons["supplementScan"].firstMatch
            XCTAssertTrue(findByScrolling(scan), "Scan button not found")
            capture(named: "supplements-\(variant.name)-01b-scan-chip")
            scan.tap()
            capture(named: "supplements-\(variant.name)-01c-scan")
            app.buttons["supplementScanCancel"].firstMatch.tap()
            let browse = app.buttons["supplementCatalogLink"].firstMatch
            XCTAssertTrue(findByScrolling(browse), "Catalog link not found")
            browse.tap()
            capture(named: "supplements-\(variant.name)-02-catalog")
            let ashwagandha = app.buttons["supplementCatalogRow-ashwagandha"].firstMatch
            XCTAssertTrue(findByScrolling(ashwagandha), "Ashwagandha not found in the catalog")
            ashwagandha.tap()
            capture(named: "supplements-\(variant.name)-03-ashwagandha")
            app.swipeUp()
            capture(named: "supplements-\(variant.name)-04-ashwagandha-cautions")
            app.navigationBars.buttons.element(boundBy: 0).tap()
            let search = app.searchFields.firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 5))
            search.tap()
            search.typeText(variant.name.hasPrefix("sv") ? "Järn" : "Iron")
            let iron = app.buttons["supplementCatalogRow-iron"].firstMatch
            XCTAssertTrue(iron.waitForExistence(timeout: 5), "Iron not found in the catalog")
            iron.tap()
            capture(named: "supplements-\(variant.name)-05-iron")
            app.terminate()
        }
    }

    /// Train's first screen (title above the pills, the week hero, the
    /// start keys) in Swedish dark and English light, and Biology top to
    /// bottom in Swedish: nothing may run past the screen edges.
    func test_captureTrainOverviewFit() {
        let variants: [(name: String, appearance: String, arguments: [String])] = [
            ("sv-dark", "dark", ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"]),
            ("en-light", "light", []),
        ]
        for variant in variants {
            launch(appearance: variant.appearance, extraArguments: variant.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let train = app.tabBars.buttons.element(boundBy: 1)
            XCTAssertTrue(train.waitForExistence(timeout: 10))
            train.tap()
            app.dismissOverlaysIfNeeded()
            capture(named: "train-fit-\(variant.name)-01-top")
            app.swipeUp()
            capture(named: "train-fit-\(variant.name)-02-scrolled")
            if variant.name == "sv-dark" {
                let biology = app.tabBars.buttons.element(boundBy: 3)
                biology.tap()
                app.dismissOverlaysIfNeeded()
                captureScrolled(prefix: "train-fit-\(variant.name)-03-biology", maxPages: 10)
            }
            app.terminate()
        }
    }

    /// About you: diet, pregnancy and medicines, then the personal
    /// warning they put on ashwagandha and the catalog's "Not for you" tag.
    func test_captureSupplementHealthFacts() {
        let variants: [(name: String, appearance: String, arguments: [String])] = [
            ("sv-dark", "dark", ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"]),
            ("en-light", "light", []),
        ]
        for variant in variants {
            launch(appearance: variant.appearance, extraArguments: variant.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let meals = app.tabBars.buttons.element(boundBy: 2)
            XCTAssertTrue(meals.waitForExistence(timeout: 10))
            meals.tap()
            app.dismissOverlaysIfNeeded()
            let manage = app.buttons["supplementsManage"].firstMatch
            XCTAssertTrue(findByScrolling(manage), "Supplements Manage not found on Meals")
            manage.tap()
            let about = app.buttons["supplementHealthFacts"].firstMatch
            XCTAssertTrue(findByScrolling(about), "About you not found")
            about.tap()
            let thyroid = app.switches["healthFactsFlag-thyroidMedicine"].firstMatch
            XCTAssertTrue(thyroid.waitForExistence(timeout: 5), "Thyroid toggle not found")
            thyroid.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
            capture(named: "healthfacts-\(variant.name)-01-about-you")
            app.swipeUp()
            capture(named: "healthfacts-\(variant.name)-01b-blood-tests")
            app.buttons["healthFactsDone"].firstMatch.tap()
            capture(named: "healthfacts-\(variant.name)-02-list")
            let browse = app.buttons["supplementCatalogLink"].firstMatch
            XCTAssertTrue(findByScrolling(browse), "Catalog link not found")
            browse.tap()
            let ashwagandha = app.buttons["supplementCatalogRow-ashwagandha"].firstMatch
            XCTAssertTrue(findByScrolling(ashwagandha), "Ashwagandha not found in the catalog")
            capture(named: "healthfacts-\(variant.name)-03-catalog")
            ashwagandha.tap()
            capture(named: "healthfacts-\(variant.name)-04-ashwagandha")
            app.terminate()
        }
    }

    /// Water on Today (checklist glass, toast with the filling body and
    /// repeated Undo) and on Meals (minus and equal-width quick-adds).
    func test_captureWaterFill() {
        for appearance in ["dark", "light"] {
            launch(appearance: appearance)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()

            let glass = app.buttons.matching(
                NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@", "+250 mL", "+8 oz")
            ).firstMatch
            if findByScrolling(glass) {
                glass.tap()
                glass.tap()
                // The toast closes 5 s after the last tap and CI captures
                // are slow, so take the minus before the settled shot.
                let undo = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Remove")).firstMatch
                captureNow(named: "water-\(appearance)-01-today-rising", after: 0.1)
                if undo.waitForExistence(timeout: 2) { undo.tap() }
                capture(named: "water-\(appearance)-03-today-undo")
            }

            let meals = app.tabBars.buttons["Meals"]
            XCTAssertTrue(meals.waitForExistence(timeout: 10))
            meals.tap()
            app.dismissOverlaysIfNeeded()
            let addWater = app.buttons.matching(
                NSPredicate(format: "label BEGINSWITH %@ OR label BEGINSWITH %@", "Add 500", "Add 16")
            ).firstMatch
            XCTAssertTrue(findByScrolling(addWater), "Water quick-add not found on Meals")
            capture(named: "water-\(appearance)-04-meals-before")
            addWater.tap()
            addWater.tap()
            captureNow(named: "water-\(appearance)-05-meals-rising", after: 0.1)
            capture(named: "water-\(appearance)-06-meals-filled")
            app.buttons["Remove water"].firstMatch.tap()
            capture(named: "water-\(appearance)-07-meals-minus")

            app.terminate()
        }
    }

    /// A capture mid-animation, without `capture`'s settle wait.
    private func captureNow(named name: String, after delay: TimeInterval) {
        Thread.sleep(forTimeInterval: delay)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// The Meals tab, which `--recipe-fixture` has opened on the recipe.
    private func openRecipe(named name: String) {
        let meals = app.tabBars.buttons["Meals"]
        XCTAssertTrue(meals.waitForExistence(timeout: 10))
        meals.tap()
        app.dismissOverlaysIfNeeded()
        XCTAssertTrue(app.staticTexts[name].firstMatch.waitForExistence(timeout: 10))
    }

    /// Scrolls the current screen until `element` is hittable.
    private func findByScrolling(_ element: XCUIElement) -> Bool {
        for _ in 0..<8 {
            if element.exists && element.isHittable { return true }
            app.swipeUp()
        }
        return element.exists && element.isHittable
    }

    /// Scrolls whichever way the element lies, so a list that opens
    /// already past it (a restored scroll offset) still finds it.
    private func findByScrollingToward(_ element: XCUIElement) -> Bool {
        let window = app.windows.firstMatch.frame
        for _ in 0..<12 {
            if element.exists && element.isHittable { return true }
            // A full swipe can overshoot a nearby row at AX sizes and bounce
            // back and forth; once it's on the page, settle it with short drags.
            if element.exists && abs(element.frame.midY - window.midY) < window.height {
                nudgeIntoUpperHalf(element)
                if element.isHittable { return true }
            }
            if element.exists && element.frame.maxY < window.midY {
                app.swipeDown()
            } else {
                app.swipeUp()
            }
        }
        return element.exists && element.isHittable
    }

    /// Hittable can still mean "under the bottom action bar"; drag in short
    /// margin strokes until the element sits between the nav bar and the
    /// window's middle, backing off if a stroke overshoots under the bar.
    private func nudgeIntoUpperHalf(_ element: XCUIElement) {
        let window = app.windows.firstMatch
        let height = window.frame.height
        func drag(from: CGFloat, to: CGFloat) {
            let start = window.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: from))
            let end = window.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: to))
            // Hold at the end so the scroll view doesn't coast past the target.
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        for _ in 0..<8 {
            let top = element.frame.minY
            if top > height * 0.45 {
                drag(from: 0.6, to: 0.5)
            } else if top < height * 0.2 {
                drag(from: 0.5, to: 0.6)
            } else {
                return
            }
        }
    }

    private func findByScrollingBack(_ element: XCUIElement) -> Bool {
        for _ in 0..<12 {
            if element.exists && element.isHittable { return true }
            app.swipeDown()
        }
        return element.exists && element.isHittable
    }

    private func closeSheet(_ title: String) {
        let button = app.buttons[title].firstMatch
        if button.waitForExistence(timeout: 3) { button.tap() }
        Thread.sleep(forTimeInterval: 0.6)
    }

    func test_captureMuscleTraining() {
        for appearance in ["light", "dark"] {
            launch(appearance: appearance)
            app.dismissOverlaysIfNeeded()
            let train = app.tabBars.buttons["Train"]
            XCTAssertTrue(train.waitForExistence(timeout: 10))
            train.tap()
            app.dismissOverlaysIfNeeded()
            if !train.isSelected { train.tap() }
            XCTAssertTrue(train.isSelected)
            discardLeftoverWorkout()
            // Demo data seeds no finished Atlas session, so the body map
            // and its period control are hidden until this run finishes
            // one below.
            capture(named: "body-\(appearance)-00-before-workout")
            let start = app.buttons["Empty workout"]
            reveal(start)
            start.tap()
            let add = app.buttons["Add exercise"].firstMatch
            XCTAssertTrue(add.waitForExistence(timeout: 10))
            add.tap()
            let search = app.searchFields.firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 10))
            search.tap()
            search.typeText("Incline Dumbbell Press")
            let exercise = app.staticTexts["Incline Dumbbell Press"].firstMatch
            XCTAssertTrue(exercise.waitForExistence(timeout: 10))
            exercise.tap()
            app.buttons["Add (1)"].tap()
            replaceField("workout-weight-1", with: "22.5")
            replaceField("workout-reps-1", with: "10")
            let complete = app.buttons["workout-complete-1"]
            reveal(complete)
            complete.tap()
            app.buttons["workout-options"].tap()
            app.buttons["Workout overview"].tap()
            XCTAssertTrue(app.staticTexts["Muscles trained"].waitForExistence(timeout: 10))
            capture(named: "body-\(appearance)-03-session")
            // The header button cycles Both -> Front -> Back -> Both.
            let bodySide = app.buttons["training-body-side"].firstMatch
            reveal(bodySide)
            bodySide.tap()
            XCTAssertEqual(bodySide.value as? String, "Front")
            capture(named: "body-\(appearance)-03a-front")
            bodySide.tap()
            XCTAssertEqual(bodySide.value as? String, "Back")
            capture(named: "body-\(appearance)-03b-back")
            bodySide.tap()
            // The menu passes its identifier down to its icon and label too.
            let explore = app.buttons["explore-trained-muscles"].firstMatch
            scrollOnScreen(explore)
            explore.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            app.buttons["Upper chest"].firstMatch.tap()
            let selectedHistory = app.buttons["selected-muscle-history"]
            reveal(selectedHistory)
            capture(named: "body-\(appearance)-03c-selected")
            selectedHistory.tap()
            XCTAssertTrue(app.staticTexts["Incline Dumbbell Press"].firstMatch.waitForExistence(timeout: 5))
            capture(named: "body-\(appearance)-04-muscle-history")
            app.buttons["muscle-history-done"].tap()
            let overviewDone = app.buttons["workout-overview-done"]
            XCTAssertTrue(overviewDone.waitForExistence(timeout: 5))
            overviewDone.tap()
            // The completed exercise exposes a direct finish action.
            app.buttons["Finish workout"].firstMatch.tap()
            let finish = app.buttons["confirm-finish-workout"]
            XCTAssertTrue(finish.waitForExistence(timeout: 10))
            // The optional effort/note form can put Save below the medium
            // sheet's fold. Scroll inside the visible sheet before tapping.
            app.swipeUp()
            finish.tap()
            XCTAssertTrue(app.staticTexts["Workout saved"].firstMatch.waitForExistence(timeout: 10))
            let summaryDone = app.buttons["recap-done"]
            XCTAssertTrue(summaryDone.waitForExistence(timeout: 5))
            capture(named: "body-\(appearance)-05-completed")
            summaryDone.tap()
            app.dismissOverlaysIfNeeded()
            let period = app.otherElements["training-map-period"]
            reveal(period)
            period.buttons["Today"].tap()
            capture(named: "body-\(appearance)-01-today")
            period.buttons["30 days"].tap()
            capture(named: "body-\(appearance)-02-month")
            scrollToTop()
            capture(named: "body-\(appearance)-06-training-history")
            app.terminate()
        }
    }

    /// The exercise library's filters: body tiles, a picked region, the
    /// equipment menu open and both filters applied — Swedish dark,
    /// English light.
    func test_captureExerciseFilters() {
        let variants: [(name: String, appearance: String, arguments: [String])] = [
            ("sv-dark", "dark", ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"]),
            ("en-light", "light", []),
        ]
        for variant in variants {
            launch(appearance: variant.appearance, extraArguments: variant.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let train = app.tabBars.buttons.element(boundBy: 1)
            XCTAssertTrue(train.waitForExistence(timeout: 10))
            train.tap()
            app.dismissOverlaysIfNeeded()
            discardLeftoverWorkout()
            app.buttons.matching(NSPredicate(format: "label IN %@", ["Exercises", "Övningar"])).firstMatch.tap()
            XCTAssertTrue(app.buttons["muscle-tile-all"].waitForExistence(timeout: 10))
            capture(named: "filters-\(variant.name)-01-all")

            tapMuscleTile("core")
            capture(named: "filters-\(variant.name)-02-core")

            tapMuscleTile("legs")
            app.buttons["exercise-equipment-menu"].tap()
            capture(named: "filters-\(variant.name)-03-equipment-menu")
            let barbell = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ OR label BEGINSWITH %@", "Barbell", "Skivstång")).firstMatch
            XCTAssertTrue(barbell.waitForExistence(timeout: 5))
            barbell.tap()
            capture(named: "filters-\(variant.name)-04-legs-barbell")

            tapMuscleTile("back")
            app.swipeUp()
            capture(named: "filters-\(variant.name)-05-back-scrolled")

            tapMuscleTile("mobility")
            capture(named: "filters-\(variant.name)-06-mobility")
            app.terminate()
        }
    }

    /// Taps a body tile, scrolling the horizontal tile row to it first:
    /// tiles past the screen edge exist but can't be hit.
    private func tapMuscleTile(_ group: String) {
        let tile = app.buttons["muscle-tile-\(group)"]
        XCTAssertTrue(tile.waitForExistence(timeout: 5))
        // isHittable itself fails on an off-screen tile, so judge by frame.
        let row = app.scrollViews.containing(.button, identifier: "muscle-tile-chest").firstMatch
        let screen = app.windows.firstMatch.frame
        // A swipe flings the row past the tile, so drag it by exactly the
        // distance that centres the tile, a screen-width at most per drag.
        for _ in 0..<6 where tile.frame.minX < screen.minX + 8 || tile.frame.maxX > screen.maxX - 8 {
            let start = row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let reach = screen.width * 0.4
            let end = start.withOffset(CGVector(dx: min(max(screen.midX - tile.frame.midX, -reach), reach), dy: 0))
            start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
            Thread.sleep(forTimeInterval: 0.5)
        }
        tile.tap()
    }

    func test_captureMuscleActivation() {
        for appearance in ["dark", "light"] {
            launch(appearance: appearance)
            app.dismissOverlaysIfNeeded()
            let train = app.tabBars.buttons["Train"]
            XCTAssertTrue(train.waitForExistence(timeout: 10))
            train.tap()
            app.dismissOverlaysIfNeeded()
            discardLeftoverWorkout()
            app.buttons["Exercises"].firstMatch.tap()

            let search = app.searchFields.firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 10))
            search.tap()
            search.typeText("Barbell Bench Press - Medium Grip\n")
            // Rows combine their children, so match the row button by label prefix.
            let exercise = app.buttons.matching(
                NSPredicate(format: "label BEGINSWITH %@", Self.benchDisplay)
            ).firstMatch
            XCTAssertTrue(exercise.waitForExistence(timeout: 10))
            exercise.tap()
            // The title sits right above the showcase card; position by
            // frame (headings can report isHittable == false).
            let heading = app.staticTexts[Self.benchDisplay].firstMatch
            scrollOnScreen(heading)
            // Lift the card to the top so the whole figure clears the tab bar.
            drag(by: -min(heading.frame.minY - 110, 280))
            capture(named: "activation-\(appearance)-01-detail")
            let triceps = app.buttons["muscle-row-Triceps"]
            reveal(triceps)
            triceps.tap()
            capture(named: "activation-\(appearance)-02-focused")
            app.swipeDown()
            app.navigationBars.buttons.firstMatch.tap()

            if app.buttons["Cancel"].exists { app.buttons["Cancel"].tap() }
            let picker = app.buttons["exercise-body-picker"].firstMatch
            XCTAssertTrue(picker.waitForExistence(timeout: 10))
            picker.tap()
            capture(named: "activation-\(appearance)-03-picker")
            app.buttons["Back"].firstMatch.tap()
            capture(named: "activation-\(appearance)-04-picker-back")
            app.buttons["body-picker-confirm"].tap()
            capture(named: "activation-\(appearance)-05-filtered")
            app.terminate()
        }
    }

    /// Sets a set row's weight or reps through the picker sheet's keyboard
    /// fallback, so the typed value is exact; the row button then reads it
    /// back as its accessibility value ("22.5 kilograms", "10 reps").
    private func replaceField(_ identifier: String, with value: String) {
        let row = app.buttons[identifier]
        let fieldID = identifier.hasPrefix("workout-weight") ? "set-picker-weight-field" : "set-picker-reps-field"
        var stored = ""
        // The simulator occasionally drops keystrokes from a fast typeText
        // ("22.5" lands as "22"); one retry separates that from a real
        // formatting bug, which fails both attempts.
        for _ in 0..<2 {
            reveal(row)
            row.tap()
            let type = app.buttons["set-picker-type"]
            XCTAssertTrue(type.waitForExistence(timeout: 5))
            type.tap()
            let field = app.textFields[fieldID]
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            selectAll(in: field)
            field.typeText(value)
            app.buttons["set-picker-done"].tap()
            XCTAssertTrue(row.waitForExistence(timeout: 5))
            stored = (row.value as? String ?? "").replacingOccurrences(of: " reps", with: "")
            if stored == value || stored.hasPrefix(value + " ") { return }
        }
        XCTFail("Expected \(value), found \(stored)")
    }

    /// Selects a field's whole value so typing replaces it. A trailing-edge
    /// tap can land between the digits of right-aligned numeric text, which
    /// leaves part of the old value behind after a run of deletes.
    private func selectAll(in field: XCUIElement) {
        field.tap()
        field.press(forDuration: 1.2)
        let selectAll = app.menuItems["Select All"]
        if selectAll.waitForExistence(timeout: 2) {
            selectAll.tap()
        } else {
            // Numeric fields can select their entire single token on double tap.
            field.doubleTap()
        }
    }

    /// A toolbar button can update a frame after the edit that changes it,
    /// so poll rather than read `isEnabled` once.
    private func waitUntil(_ element: XCUIElement, isEnabled enabled: Bool) -> Bool {
        let predicate = NSPredicate(format: "isEnabled == %@", NSNumber(value: enabled))
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        return XCTWaiter.wait(for: [expectation], timeout: 5) == .completed
    }

    /// Waits for "Empty workout" to return before the caller terminates the
    /// app. Terminating straight after the alert tap can kill the process
    /// before the delete lands, and the session then survives into the next
    /// launch.
    private func discardActiveWorkout() {
        app.buttons["workout-options"].tap()
        app.buttons["Discard workout"].tap()
        app.alerts.buttons["Discard"].tap()
        XCTAssertTrue(app.buttons["Empty workout"].waitForExistence(timeout: 10))
    }

    /// A test that stops mid-workout leaves its session persisted, and the
    /// Train tab re-presents it full screen on the next launch, hiding
    /// "Empty workout" from every later test.
    private func discardLeftoverWorkout() {
        if app.buttons["workout-options"].waitForExistence(timeout: 3) {
            discardActiveWorkout()
        }
    }

    /// Scrolls a sheet up by dragging in its left margin, clear of
    /// wheels and other controls that would take a centred swipe.
    /// `reveal` for sheets with an open time wheel: scrolls from the
    /// side margin so the wheel never takes the swipe.
    private func revealByMargin(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 10))
        for dy in [(0.75, 0.3), (0.3, 0.75)] {
            for _ in 0..<8 where !element.isHittable {
                let window = app.windows.firstMatch
                window.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: dy.0))
                    .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: dy.1)))
            }
        }
        XCTAssertTrue(element.isHittable)
        // Then lift it into the upper half, so what opens under it (offset
        // pills, the tonight line) is in the shot and not under Save.
        let height = app.windows.firstMatch.frame.height
        for _ in 0..<6 where element.frame.midY > height * 0.4 {
            let window = app.windows.firstMatch
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.6))
                .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.45)))
        }
    }

    private func marginSwipeUp() {
        let window = app.windows.firstMatch
        let start = window.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.75))
        let end = window.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.3))
        start.press(forDuration: 0.05, thenDragTo: end)
    }

    private func reveal(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 10))
        // Search downward first, then back up for rows that keyboard
        // dismissal left above the viewport. Checking before every swipe
        // matters in sheets: a swipe down at the top dismisses the sheet.
        let swipes: [() -> Void] = [{ self.app.swipeUp() }, { self.app.swipeDown() }]
        for swipe in swipes {
            for _ in 0..<6 {
                if element.isHittable { return }
                swipe()
            }
        }
        XCTAssertTrue(element.isHittable)
    }

    /// SwiftUI `Menu` buttons can report `isHittable == false` while fully on
    /// screen, so this scrolls by frame instead and the caller taps by
    /// coordinate. It swipes down only when the element sits above the
    /// viewport, so a sheet already at its top is never swiped away.
    private func scrollOnScreen(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 10))
        let window = app.windows.firstMatch.frame
        for _ in 0..<10 {
            let frame = element.frame
            if frame.minY < window.minY + 100 {
                drag(by: 250)
            } else if frame.maxY > window.maxY - 120 {
                drag(by: -250)
            } else {
                return
            }
        }
        XCTFail("\(element.label) never scrolled on screen: \(element.frame) in \(window)")
    }

    /// A slow press-and-drag scrolls by roughly its own length, where a
    /// swipe flings far enough to jump right past a mid-sized target.
    private func drag(by points: CGFloat) {
        let center = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        center.press(forDuration: 0.1, thenDragTo: center.withOffset(CGVector(dx: 0, dy: points)),
                     withVelocity: .slow, thenHoldForDuration: 0.3)
    }

    /// Where `minute` sits on the work-and-sleep ring's track: the ring
    /// is 22 pt thick, its knobs ride the middle of it.
    private func ringPoint(_ ring: XCUIElement, minute: Int) -> XCUICoordinate {
        let size = ring.frame.width
        let radius = Double(size) / 2 - 11
        let angle = Double(minute) / 1440 * 2 * .pi
        return ring.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .withOffset(CGVector(dx: radius * sin(angle), dy: -radius * cos(angle)))
    }

    private func scrollToTop() {
        for _ in 0..<3 { app.swipeDown() }
    }

    // MARK: - Helpers

    /// Onboarding not completed, resuming at `onboardingPage`. Argument
    /// values beat whatever an earlier run left in the app's defaults.
    private func launchFreshInstall(onboardingPage: Int) {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = [
            "-hasCompletedOnboarding", "NO",
            "-onboarding.lastPage.v2", String(onboardingPage),
            "-appDisplayMode", "dark",
            // Unsigned test build: keeps CloudKit from killing the app.
            "--unsigned-build",
        ]
        app.launch()
        app.dismissOverlaysIfNeeded()
    }

    private func launch(appearance: String, extraArguments: [String] = []) {
        continueAfterFailure = false
        app = XCUIApplication()
        // On top of the returning-user state, flip ScreenshotMode on (its
        // key is read by ScreenshotMode.init) and pin the appearance (read
        // by ThemeManager.init).
        app.launchArguments = XCUIApplication.demoDataArguments + [
            "-appDisplayMode", appearance,
        ] + extraArguments
        app.launch()
    }

    /// Walks the five tabs and captures each, failing on a missing or
    /// unselected tab so a capture can never be filed under the wrong
    /// name. The Biology tab additionally opens the paywall — see
    /// `capturePaywall`.
    ///
    /// First-launch overlays can appear at any point in this sequence,
    /// none gated on a specific screen. The list of them lives on
    /// `XCUIApplication.dismissOverlaysIfNeeded()`.
    ///
    /// Left unhandled, any of them silently absorbs the *next* tap instead
    /// of blocking it (the control underneath still receives touches, or
    /// the tap lands on the overlay's own button by screen-position
    /// coincidence), so a tab switch silently no-ops or the overlay
    /// dismisses one tap later than expected — pushing every subsequent
    /// screenshot's label out of sync with what's actually on screen, and
    /// dropping the last tab (and the paywall step) off the end entirely.
    /// `app.dismissOverlaysIfNeeded()` clears them before they can do that.
    private func captureAllTabs(prefix: String) {
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
        app.dismissOverlaysIfNeeded()
        capture(named: "\(prefix)-01-Today")

        for (offset, tab) in Self.secondaryTabs.enumerated() {
            let button = app.tabBars.buttons[tab]
            XCTAssertTrue(button.waitForExistence(timeout: 5), "\(tab) tab missing")
            button.tap()
            app.dismissOverlaysIfNeeded()
            XCTAssertTrue(button.isSelected, "\(tab) tab should be selected before its capture")
            capture(named: String(format: "%@-%02d-%@", prefix, offset + 2, tab))

            if tab == "Biology" {
                capturePaywall(prefix: prefix, slot: offset + 3)
            }
        }
    }

    private func captureFullPages(prefix: String) {
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
        app.dismissOverlaysIfNeeded()
        captureScrolled(prefix: "\(prefix)-01-Today")

        for (offset, tab) in Self.secondaryTabs.enumerated() {
            let button = app.tabBars.buttons[tab]
            guard button.waitForExistence(timeout: 5) else { continue }
            button.tap()
            app.dismissOverlaysIfNeeded()
            captureScrolled(prefix: String(format: "%@-%02d-%@", prefix, offset + 2, tab))
        }

        let profile = app.buttons["Open profile"].firstMatch
        guard profile.waitForExistence(timeout: 5) else { return }
        profile.tap()
        captureScrolled(prefix: "\(prefix)-06-Profile")
        scrollToTop()
        let settings = app.buttons["Settings"].firstMatch
        if settings.waitForExistence(timeout: 5) {
            settings.tap()
            captureScrolled(prefix: "\(prefix)-07-Settings")
        }
    }

    /// Captures one screen per swipe until the content stops moving, so a
    /// short screen yields one image and a long one its full length.
    private func captureScrolled(prefix: String, maxPages: Int = 8) {
        for page in 1...maxPages {
            capture(named: String(format: "%@-p%02d", prefix, page))
            let before = app.screenshot().pngRepresentation
            app.swipeUp()
            Thread.sleep(forTimeInterval: 0.8)
            if app.screenshot().pngRepresentation == before { return }
        }
    }

    /// The paywall (App Store screenshot slot 8). Demo mode always renders
    /// Bio Age locked — `ScreenshotMode` seeds no HealthKit history — so
    /// `BioAgeHeroSection`'s "Unlock with Pro" pill is on screen right
    /// after the Biology capture above. Its `accessibilityLabel` is
    /// "Unlock biological age with Pro" (`BioAgeHeroSection.unlockPill`);
    /// tapping it calls `BiologyView.presentPaywall()`, which presents
    /// `PaywallView` as a sheet.
    ///
    /// `PaywallView`'s `.task` awaits `StoreService.loadProducts()` before
    /// the pricing rows render. The `PeptideUICapture` scheme wires
    /// `Peptide/Resources/Products.storekit` as its test action's
    /// `storeKitConfiguration` (see `project.yml`), so the three real
    /// product IDs resolve locally, in-process, with no network or
    /// sandbox account — the wait below gives that local resolution time
    /// to put a plan's name ("Atlas Pro Annual", "Atlas Pro Årsvis") on
    /// screen before the capture.
    ///
    /// Skips rather than fails if the button or the sheet doesn't show,
    /// matching `captureAllTabs`'s per-tab tolerance: a renamed control on
    /// this one screen shouldn't fail the whole capture run. The skip is
    /// reported, though, because it also drops the Close isHittable check.
    private func capturePaywall(prefix: String, slot: Int) {
        let unlockButton = app.buttons["Unlock biological age with Pro"]
        guard unlockButton.waitForExistence(timeout: 5) else {
            return reportSkippedPaywall("the 'Unlock biological age with Pro' button is missing")
        }
        unlockButton.tap()

        let closeButton = app.buttons["Close"]
        guard closeButton.waitForExistence(timeout: 5) else {
            return reportSkippedPaywall("the paywall's Close button is missing")
        }
        let planName = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Winday Pro '")).firstMatch
        _ = planName.waitForExistence(timeout: 5)
        app.dismissOverlaysIfNeeded()
        capture(named: String(format: "%@-%02d-Paywall", prefix, slot))

        // Close must stay reachable at every text size, including the
        // accessibility sizes this suite runs at: a purchase surface the
        // user cannot dismiss is an App Review risk. Tapping it also
        // returns the loop above to the Habits tab.
        XCTAssertTrue(closeButton.isHittable, "Paywall Close button is off-screen")
        closeButton.tap()
    }

    /// Visible in the job log (as a GitHub warning) and in the result
    /// bundle, without failing the capture run.
    private func reportSkippedPaywall(_ reason: String) {
        let message = "Paywall capture and its Close isHittable check skipped: \(reason)."
        print("::warning::\(message)")
        let note = XCTAttachment(string: message)
        note.name = "SKIPPED-paywall"
        note.lifetime = .keepAlways
        add(note)
    }

    private func capture(named name: String) {
        // Let the screen settle past its appear animation before grabbing.
        Thread.sleep(forTimeInterval: 1.0)
        attach(app.screenshot(), named: name)
    }

    private func attach(_ screenshot: XCUIScreenshot, named name: String) {
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// The pause sheet with "Injured" picked and an area chosen, in
    /// Swedish light/dark, English and at AX XXXL.
    func test_captureInjuryPause() {
        let swedish = ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"]
        let runs: [(name: String, appearance: String, arguments: [String])] = [
            ("sv-dark", "dark", swedish),
            ("sv-light", "light", swedish),
            ("en-dark", "dark", []),
            ("sv-xxxl", "dark", swedish + [
                "-UIPreferredContentSizeCategoryName",
                "UICTContentSizeCategoryAccessibilityXXXL",
            ]),
        ]
        for run in runs {
            launch(appearance: run.appearance, extraArguments: run.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let profile = app.buttons["open-profile"].firstMatch
            XCTAssertTrue(profile.waitForExistence(timeout: 10))
            profile.tap()
            let settings = app.buttons["open-settings"].firstMatch
            XCTAssertTrue(settings.waitForExistence(timeout: 5))
            settings.tap()
            let row = app.buttons["settings-pause"].firstMatch
            XCTAssertTrue(findByScrolling(row), "pause row not found")
            row.tap()
            Thread.sleep(forTimeInterval: 1.0)
            capture(named: "injury-\(run.name)-00-sheet")
            let injured = app.buttons.matching(NSPredicate(format: "label IN %@", ["Injured", "Skadad"])).firstMatch
            XCTAssertTrue(injured.waitForExistence(timeout: 5))
            injured.tap()
            Thread.sleep(forTimeInterval: 0.8)
            capture(named: "injury-\(run.name)-01-injured")
            let knee = app.buttons["pause-area-hipKnee"].firstMatch
            if findByScrolling(knee) { knee.tap() }
            Thread.sleep(forTimeInterval: 0.8)
            capture(named: "injury-\(run.name)-02-area")
            app.terminate()
        }
    }

    /// Train's "Fresh today" card, and the builder a chip opens, in
    /// Swedish light/dark, English and at AX XXXL.
    func test_captureFreshMuscles() {
        let swedish = ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"]
        let runs: [(name: String, appearance: String, arguments: [String])] = [
            ("sv-dark", "dark", swedish),
            ("sv-light", "light", swedish),
            ("en-dark", "dark", []),
            ("sv-xxxl", "dark", swedish + [
                "-UIPreferredContentSizeCategoryName",
                "UICTContentSizeCategoryAccessibilityXXXL",
            ]),
        ]
        for run in runs {
            launch(appearance: run.appearance, extraArguments: run.arguments + ["--fresh-muscles-fixture"])
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            let train = app.tabBars.buttons.element(boundBy: 1)
            XCTAssertTrue(train.waitForExistence(timeout: 10))
            train.tap()
            Thread.sleep(forTimeInterval: 1.2)
            capture(named: "fresh-\(run.name)-00-train")
            let card = app.descendants(matching: .any)["fresh-muscles"].firstMatch
            if findByScrolling(card) {
                drag(by: app.windows.firstMatch.frame.midY - card.frame.midY)
                Thread.sleep(forTimeInterval: 0.8)
                capture(named: "fresh-\(run.name)-01-card")
                let chip = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'fresh-'")).firstMatch
                if chip.exists {
                    chip.tap()
                    Thread.sleep(forTimeInterval: 1.5)
                    capture(named: "fresh-\(run.name)-02-builder")
                }
            }
            app.terminate()
        }
    }

    /// Today's Health monitor on a morning breathing rate sits above the
    /// user's range: the extra tile next to HRV, RHR and sleep. Swedish
    /// dark and light, English dark and the largest accessibility size.
    func test_captureHealthMonitor() {
        let variants: [(name: String, appearance: String, arguments: [String])] = [
            ("sv-dark", "dark", ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"]),
            ("sv-light", "light", ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"]),
            ("en-dark", "dark", []),
            ("sv-xxxl", "dark", ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE",
                                 "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]),
        ]
        for variant in variants {
            launch(appearance: variant.appearance, extraArguments: variant.arguments)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            app.dismissOverlaysIfNeeded()
            Thread.sleep(forTimeInterval: 1.5)
            let monitor = app.otherElements["health-monitor"]
            var swipes = 0
            while !(monitor.exists && monitor.isHittable) && swipes < 14 {
                app.swipeUp()
                swipes += 1
            }
            XCTAssertTrue(monitor.exists)
            Thread.sleep(forTimeInterval: 1)
            capture(named: "monitor-\(variant.name)-01-today")
            app.terminate()
        }
    }
}
