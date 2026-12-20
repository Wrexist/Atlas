import SwiftUI
import PhotosUI
import ImageIO
import UIKit

/// End-to-end meal-scanner sheet: picks an image (camera or library),
/// posts it to `MealScannerService`, surfaces a per-item review where the
/// user can adjust portions, drop misfires, and save items to their food
/// library, then writes one `.photo`-sourced `MealEntry` per kept item
/// through `dataStore.logMealEntry(_:)`.
///
/// "Take photo" launches a live rear-camera capture via `CameraPicker`
/// (UIImagePickerController), and "Choose from library" opens the system photo picker.
/// The camera option hides on simulators and devices without a usable
/// camera so the user only sees actions that work.
struct MealScanFlow: View {
    @Environment(DataStore.self) private var dataStore
    let onClose: () -> Void
    /// The meal the user came to log (Today's Now card), kept over the
    /// time of day for a photo taken today.
    private let initialCategory: MealCategory?

    /// Opened from "Type or dictate": goes straight to the words sheet.
    private let startsWithWords: Bool

    init(
        initialCategory: MealCategory? = nil,
        startsWithWords: Bool = false,
        onClose: @escaping () -> Void,
        logDay: Date = Date()
    ) {
        self.initialCategory = initialCategory
        self.startsWithWords = startsWithWords
        self.onClose = onClose
        self.logDay = logDay
        _category = State(initialValue: initialCategory ?? MealCategory.auto(for: Date()))
        _categoryPickedByHand = State(initialValue: initialCategory != nil)
    }

    @State private var selectedItem: PhotosPickerItem?
    @State private var image: UIImage?
    @State private var phase: Phase = .pickImage
    /// Per-item editable results from the scan. Each row carries its own
    /// portion + include + saved-to-library state so the user can tune
    /// the plate before logging.
    @State private var items: [EditableFoodItem] = []
    @State private var errorText: String?
    /// The error is about the photo itself, so the card offers another
    /// photo instead of retrying this one.
    @State private var errorNeedsNewPhoto = false
    @State private var category: MealCategory = MealCategory.auto(for: Date())
    /// Set once the user taps the category picker, so a later time change
    /// never overrides their choice, even when it matches the time's default.
    @State private var categoryPickedByHand = false
    /// The dish the model thinks these items add up to, when they add up to
    /// one. Nil for a tray of unrelated things, which is what keeps the
    /// combine control from appearing where it would make no sense.
    @State private var suggestedMealName: String?
    /// The scan-level reading — what it is, a summary, the model's tips.
    @State private var insight: ScanInsight?
    /// Editable because the model's name is a guess. Seeded from
    /// `suggestedMealName` and only ever shown when combining.
    @State private var mealName: String = ""
    @State private var logAsOneMeal = false
    @State private var isShowingCamera = false
    @State private var isShowingLibrary = false
    /// The source the user tapped before being asked for AI-sharing
    /// consent, resumed once they allow it.
    @State private var pendingSource: ImageSource?
    @State private var showConsent = false
    @State private var showScanLimitPaywall = false
    /// Free-tier AI scans left this week; `nil` for Pro. Refreshed when
    /// the picker appears and after each successful scan.
    @State private var scansRemaining: Int?
    @State private var storeService = StoreService.shared
    @State private var cameraDeniedAlert: CameraDeniedReason?
    /// Tracks the in-flight image-load and Anthropic analysis tasks so
    /// they get cancelled when the sheet is dismissed. Without this,
    /// closing the sheet mid-scan leaves the 30-second Anthropic call
    /// running to completion (burning proxy quota for a request the
    /// user abandoned) and mutating @State on a now-detached view.
    @State private var inFlightTask: Task<Void, Never>?
    /// Honors the photo's EXIF creation date so picking yesterday's
    /// dinner from the library at 10am today logs the meal into
    /// yesterday's bucket (audit Meals HIGH 2). Camera captures
    /// stamp Date() since there's no asset to read from.
    @State private var capturedAtDate: Date = Date()
    @State private var chosenLogDate: Date?
    @State private var hasLogged = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var recovery: MealScanDraft?
    @State private var draftError: String?
    @State private var draftPhoto: Data?
    @State private var isDescribing = false
    /// Set only for a photo just taken with the LiDAR camera.
    @State private var photoScale: PhotoScale?
    @State private var mealText = ""
    @State private var openedWords = false
    /// "Add more" on the review: words for what the photo or the first
    /// description missed, read and appended to the items.
    @State private var isAddingWords = false
    /// "Scan packages": barcodes swap in exact label values per food.
    @State private var isScanningPackages = false
    /// The row whose "Scan the package" opened the scanner, if one did.
    @State private var packageTarget: UUID?
    @State private var addText = ""
    @State private var isReadingAddition = false
    @State private var additionError: String?
    /// The description behind the current analysis, so a failed
    /// "Describe a meal" retries the text rather than asking for a photo.
    @State private var describedMeal: String?
    @State private var draftGeneration = MealScanDraftStore.shared.generation
    @State private var checkedDraft = false
    @State private var discardConfirmation = false
    /// Retake reuses the discard dialog but names what the user tapped.
    @State private var discardIsRetake = false
    @State private var pendingEntries: [MealEntry] = []
    @State private var undoRequested = false
    /// What the last log taught the scanner, so Undo can take it back.
    @State private var recordedCorrections: [ScanCorrectionMemory.Recorded] = []
    /// Day the Meals screen was showing when the scan started.
    var logDay: Date = Date()

    /// When the meal is logged. Viewing today keeps the photo's own
    /// capture time (a photo of last night's dinner lands last night).
    /// Viewing a past day puts it on that day unless the photo was taken
    /// on it, or today: a past day left open overnight must not swallow
    /// this morning's breakfast. The review names a day that isn't today.
    private var logDate: Date {
        if let chosenLogDate { return chosenLogDate }
        let calendar = Calendar.current
        if calendar.isDateInToday(logDay) || calendar.isDate(capturedAtDate, inSameDayAs: logDay)
            || (image != nil && calendar.isDateInToday(capturedAtDate)) {
            return capturedAtDate
        }
        return LifestyleDataLogic.logTimestamp(on: logDay)
    }

    private enum ImageSource { case camera, library, words }

    private enum Phase: Equatable {
        case pickImage
        case analyzing
        case review
        case error
        case saving, logged, saveError
    }

    /// Drives the alert that explains why the camera couldn't open and
    /// what the user can do next. `.denied` deep-links to Settings;
    /// `.restricted` (parental controls) only tells the user to use
    /// the photo library instead.
    private enum CameraDeniedReason: Identifiable {
        case denied
        case restricted
        var id: Self { self }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: Spacing.lg) {
                Group {
                    switch phase {
                    case .pickImage:  picker
                    case .analyzing:  analyzing
                    case .review:     reviewCard
                    case .error:      errorCard
                    case .saving: ProgressView(undoRequested ? "Undoing meal…" : "Saving meal…")
                    case .logged: loggedCard
                    case .saveError: saveErrorCard
                    }
                }
                .transition(.asymmetric(
                    insertion: .move(edge: .trailing).combined(with: .opacity),
                    removal: .opacity
                ))
            }
            .appAnimation(AppAnimation.springSmooth, value: phase)
            // The whole sheet swaps when the AI read lands, so VoiceOver
            // focus drops onto whatever survives; say what arrived.
            .onChange(of: phase) { _, phase in
                if let message = announcement(for: phase) {
                    AccessibilityNotification.Announcement(message).post()
                }
            }
            .padding(Spacing.xl)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(AppColor.background)
            .navigationTitle("Meal scan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        guard draftGeneration == MealScanDraftStore.shared.generation else { onClose(); return }
                        if phase == .logged { finishLogged() }
                        else if phase != .review && phase != .saveError || persistDraft() { onClose() }
                    }
                        .foregroundStyle(AppColor.textSecondary)
                        .disabled(phase == .saving)
                }
            }
        }
        // Analysing too: a stray swipe would cancel the read and lose a
        // camera photo of a plate that may already be eaten.
        .interactiveDismissDisabled(
            phase == .analyzing || phase == .review || phase == .saving || phase == .logged || phase == .saveError
        )
        .task {
            loadDraft()
            // The words sheet goes up once this sheet has landed; a
            // presentation started mid-transition is dropped.
            guard startsWithWords, (try? await Task.sleep(for: AppAnimation.sheetDismissDelay)) != nil else { return }
            openWordsIfAsked()
        }
        // Debounced: every keystroke and stepper tap changes the draft, and
        // each save JSON-encodes the photo on the main actor. Close, the
        // scene going inactive and disappearing still save at once.
        .task(id: draftSnapshot) {
            guard (try? await Task.sleep(for: .milliseconds(500))) != nil, phase == .review else { return }
            persistDraft()
        }
        .onChange(of: scenePhase) { _, value in
            if value != .active && phase == .review { _ = persistDraft() }
        }
        .confirmationDialog(
            discardDialogTitle,
            isPresented: $discardConfirmation,
            titleVisibility: .visible
        ) {
            Button(discardDialogAction, role: .destructive) { discardDraft() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(discardIsRetake
                 ? "Your edits will be lost."
                 : "Removes this device's unfinished scan and its edits. Logged meals are kept.")
        }
        .onDisappear {
            if phase == .review { _ = persistDraft() }
            inFlightTask?.cancel()
            inFlightTask = nil
        }
        .onChange(of: selectedItem) { _, newValue in
            inFlightTask?.cancel()
            inFlightTask = Task { await loadImage(from: newValue) }
        }
        .photosPicker(
            isPresented: $isShowingLibrary,
            selection: $selectedItem,
            matching: .images,
            photoLibrary: .shared()
        )
        .task(id: storeService.isProUser) { refreshScansRemaining() }
        .sheet(isPresented: $showScanLimitPaywall, onDismiss: refreshScansRemaining) {
            PaywallView(source: .mealScanLimit)
                .environment(dataStore)
                .liquidGlassPresentation()
        }
        .sheet(isPresented: $showConsent, onDismiss: resumeAfterConsent) {
            AIConsentSheet(whatIsSent: "The meal photo you take or pick, or the meal you describe.")
                .liquidGlassPresentation()
        }
        .sheet(isPresented: $isDescribing) {
            MealDescriptionSheet(text: $mealText) { text in
                isDescribing = false
                image = nil
                describedMeal = text
                photoScale = nil
                capturedAtDate = Date()
                chosenLogDate = nil
                phase = .analyzing
                inFlightTask?.cancel()
                inFlightTask = Task { await runAnalysis(describing: text) }
            }
            .liquidGlassPresentation()
        }
        .sheet(isPresented: $isAddingWords) {
            MealDescriptionSheet(
                text: $addText,
                title: "Add more food",
                placeholder: "A Coke"
            ) { text in
                isAddingWords = false
                inFlightTask?.cancel()
                inFlightTask = Task { await addDescribed(text) }
            }
            .liquidGlassPresentation()
        }
        .sheet(isPresented: $isScanningPackages, onDismiss: { _ = persistDraft() }) {
            PackageScanSheet(items: $items, preferredTarget: packageTarget)
                .liquidGlassPresentation()
        }
        .fullScreenCover(isPresented: $isShowingCamera) {
            Group {
                if DepthMealCamera.isAvailable {
                    DepthMealCamera(onPicked: { photographed($0, scale: $1) }, onCancel: { isShowingCamera = false })
                } else {
                    CameraPicker(
                        onPicked: { photographed($0, scale: nil) },
                        onCancel: { isShowingCamera = false },
                        cameraDevice: .rear,
                        allowsEditing: false
                    )
                }
            }
            .ignoresSafeArea()
        }
        .alert(item: $cameraDeniedAlert) { reason in
            switch reason {
            case .denied:
                Alert(
                    title: Text("Camera access off"),
                    message: Text("Turn on Camera access for Winday in Settings to scan meals with your camera. You can still pick a photo from your library."),
                    primaryButton: .default(Text("Open Settings")) {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    },
                    secondaryButton: .cancel(Text("Use library")) { isShowingLibrary = true }
                )
            case .restricted:
                Alert(
                    title: Text("Camera unavailable"),
                    message: Text("The camera is restricted on this device — likely by Screen Time or a profile policy. Pick a photo from your library to continue."),
                    dismissButton: .default(Text("Use library")) { isShowingLibrary = true }
                )
            }
        }
    }

    /// Every photo this flow picks goes to Anthropic, so the one-time
    /// consent is asked before the camera or library opens rather than
    /// after the user has already framed a shot. The weekly free-scan
    /// allowance is checked first: a user who is out of scans should not
    /// be asked to consent to a send that will not happen.
    private func openImageSource(_ source: ImageSource) {
        guard recovery == nil, draftError == nil else { return }
        refreshScansRemaining()
        guard scansRemaining != 0 else {
            showScanLimitPaywall = true
            return
        }
        guard AIDataConsent.isGranted else {
            pendingSource = source
            showConsent = true
            return
        }
        switch source {
        case .camera:  Task { await tapTakePhoto() }
        case .library: isShowingLibrary = true
        case .words:   isDescribing = true
        }
    }

    /// Once per sheet, and never over an unfinished scan the user should
    /// see first.
    private func openWordsIfAsked() {
        guard startsWithWords, !openedWords, phase == .pickImage, recovery == nil, draftError == nil else { return }
        openedWords = true
        openImageSource(.words)
    }

    /// The proxy is the authority on free scans: its count survives a
    /// reinstall that emptied the local one. Agree with it, then offer Pro
    /// the same way the local gate does.
    private func allowanceSpentOnServer() {
        MealScanQuota.recordAllowanceExhausted()
        refreshScansRemaining()
        errorText = MealScannerService.ScanError.scanAllowanceSpent.localizedDescription
        phase = .error
        showScanLimitPaywall = !storeService.isProUser
    }

    private func refreshScansRemaining() {
        scansRemaining = MealScanQuota.remainingThisWeek(isPro: storeService.isProUser)
    }

    private func resumeAfterConsent() {
        let source = pendingSource
        pendingSource = nil
        guard AIDataConsent.isGranted, let source else { return }
        openImageSource(source)
    }

    /// Resolves camera authorization before presenting `CameraPicker`.
    /// Without this gate, `.denied` and `.restricted` users get a
    /// black `fullScreenCover` with no system prompt and no clear
    /// dismiss path.
    private func tapTakePhoto() async {
        switch await CameraAuthorization.resolve() {
        case .granted:
            isShowingCamera = true
        case .denied:
            cameraDeniedAlert = .denied
        case .restricted:
            cameraDeniedAlert = .restricted
        }
    }

    // MARK: - Phases

    private var picker: some View {
        ScrollView {
        VStack(spacing: Spacing.lg) {
            if let recovery {
                GlassCard {
                    VStack(alignment: .leading, spacing: Spacing.sm) {
                        Text("Unfinished meal scan").font(AppFont.headline)
                        Text("^[\(recovery.items.count) food](inflect: true) · \(recovery.date.formatted(date: .abbreviated, time: .shortened))")
                            .font(AppFont.callout)
                        Button("Resume review") { resumeDraft(recovery) }.minimumHitArea()
                        Button("Discard draft", role: .destructive) { discardIsRetake = false; discardConfirmation = true }.minimumHitArea()
                    }
                }
            }
            if let draftError {
                Text(draftError).font(AppFont.callout)
                Button("Retry draft recovery") { checkedDraft = false; loadDraft() }.minimumHitArea()
                Button("Discard unreadable draft", role: .destructive) { discardIsRetake = false; discardConfirmation = true }.minimumHitArea()
            }
            previewBox
            Text("Snap a photo of your meal or describe it — Winday separates each food so you can fine-tune the portions before logging.")
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, Spacing.lg)

            VStack(spacing: Spacing.sm) {
                if UIImagePickerController.SourceType.cameraIsAvailable {
                    GlassButton(title: "Take photo", icon: "camera.fill", style: .primary, isFullWidth: true) {
                        openImageSource(.camera)
                    }
                    .accessibilityHint("Opens the camera to capture a meal photo.")
                    .disabled(recovery != nil || draftError != nil)
                }

                GlassButton(title: "Choose from library", icon: "photo.on.rectangle", style: .secondary, isFullWidth: true) {
                    openImageSource(.library)
                }
                .accessibilityHint("Picks an existing photo from your library.")
                .disabled(recovery != nil || draftError != nil)

                GlassButton(title: "Type or dictate", icon: "text.bubble", style: .secondary, isFullWidth: true) {
                    openImageSource(.words)
                }
                .accessibilityHint("Describe what you ate in your own words.")
                .disabled(recovery != nil || draftError != nil)
            }
            .padding(.horizontal, Spacing.lg)

            if let scansRemaining {
                scanAllowanceCaption(remaining: scansRemaining)
            }
        }
        }
    }

    /// Free-tier allowance, stated plainly: what is left, that Pro lifts
    /// it, and that barcodes never count.
    private func scanAllowanceCaption(remaining: Int) -> some View {
        VStack(spacing: Spacing.xxs) {
            Text("\(remaining) of \(MealScanQuota.freeScansPerWeek) free AI scans left this week · Unlimited with Pro")
            Text("Barcode scans are always free")
        }
        .font(AppFont.caption2)
        .foregroundStyle(AppColor.textTertiary)
        .multilineTextAlignment(.center)
        .padding(.horizontal, Spacing.lg)
        .accessibilityElement(children: .combine)
    }

    /// The photo, sized once and clipped at that size.
    ///
    /// This was a fixed 220pt box that the review screen re-framed to 130pt.
    /// The clip ran at the *inner* size, so ninety points of photograph drew
    /// straight over "Detected items" and the first result card — the heading,
    /// the instructions and the first row were all painted on top of a
    /// photograph, and none of the three could be read.
    private func photoCard<Overlay: View>(
        height: CGFloat,
        @ViewBuilder overlay: () -> Overlay
    ) -> some View {
        RoundedRectangle(cornerRadius: Spacing.cardCornerRadius, style: .continuous)
            .fill(AppColor.surfaceSecondary)
            .frame(height: height)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .accessibilityIgnoresInvertColors()
                        .scaledToFill()
                        .accessibilityHidden(true)
                } else {
                    VStack(spacing: Spacing.sm) {
                        Image(systemName: "camera.viewfinder")
                            .font(AppFont.scaled(56, weight: .light, relativeTo: .largeTitle))
                            .foregroundStyle(AppColor.accentLight)
                        Text("No photo selected")
                            .font(AppFont.caption2)
                            .foregroundStyle(AppColor.textSecondary)
                    }
                }
            }
            .overlay(alignment: .bottom) { overlay() }
            // Clip *after* the frame and the overlays, so nothing can escape
            // the card's real bounds again.
            .clipShape(RoundedRectangle(cornerRadius: Spacing.cardCornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Spacing.cardCornerRadius, style: .continuous)
                    .strokeBorder(AppColor.glassBorder, lineWidth: 0.5)
            }
    }

    /// A typed meal has no photo to retake, so its reset is worded as
    /// discarding the meal.
    private var discardDialogTitle: LocalizedStringKey {
        guard discardIsRetake else { return "Discard this scan?" }
        return image == nil ? "Discard this meal?" : "Retake photo?"
    }

    private var discardDialogAction: LocalizedStringKey {
        guard discardIsRetake else { return "Discard scan" }
        return image == nil ? "Discard meal" : "Retake photo"
    }

    private var previewBox: some View {
        photoCard(height: 220) { EmptyView() }
    }

    // MARK: - Analyzing

    /// A bare `ProgressView` over the photo, with its caption in grey on top
    /// of the picture, is what this was. Neither could be read and neither
    /// said what was happening.
    ///
    /// Now: the photo keeps its card, the bar sweeps underneath it, and three
    /// skeleton rows stand where the results will land so the wait shows the
    /// shape of what is coming rather than a spinner.
    private var analyzing: some View {
        VStack(spacing: Spacing.lg) {
            // A typed meal has no photo; its caption stands on its own.
            if image != nil {
                photoCard(height: 200) {
                    analyzingCaption.padding(.bottom, Spacing.md)
                }
            } else {
                analyzingCaption
            }

            ScanProgressBar()

            VStack(spacing: Spacing.sm) {
                ForEach(0..<3, id: \.self) { _ in skeletonRow }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Analyzing your meal")
    }

    private var analyzingCaption: some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: "sparkles")
                .font(AppFont.scaled(13, weight: .bold))
            Text("Analyzing your meal")
                .font(AppFont.scaled(13, weight: .semibold))
        }
        .foregroundStyle(AppColor.textPrimary)
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, Spacing.sm)
        .glassSurfaceCapsule()
    }

    private var skeletonRow: some View {
        HStack(spacing: Spacing.md) {
            Circle()
                .fill(AppColor.surfaceSecondary)
                .frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                RoundedRectangle(cornerRadius: Spacing.iconCornerRadius, style: .continuous)
                    .fill(AppColor.surfaceSecondary)
                    .frame(height: 12)
                RoundedRectangle(cornerRadius: Spacing.iconCornerRadius, style: .continuous)
                    .fill(AppColor.surfaceSecondary)
                    .frame(width: 120, height: 8)
            }
            RoundedRectangle(cornerRadius: Spacing.iconCornerRadius, style: .continuous)
                .fill(AppColor.surfaceSecondary)
                .frame(width: 44, height: 20)
        }
        .padding(Spacing.md)
        .background {
            RoundedRectangle(cornerRadius: Spacing.cardCornerRadius, style: .continuous)
                .fill(AppColor.surfaceSecondary.opacity(0.4))
        }
        .shimmer()
        .accessibilityHidden(true)
    }

    // MARK: - Review

    private var includedItems: [EditableFoodItem] { items.filter(\.include) }
    private var totalCalories: Int { includedItems.reduce(0) { $0 + $1.calories } }
    private var totalProtein: Int { includedItems.reduce(0) { $0 + $1.proteinG } }
    private var totalCarbs: Int { includedItems.reduce(0) { $0 + $1.carbsG } }
    private var totalFat: Int { includedItems.reduce(0) { $0 + $1.fatG } }
    /// Only a price for the whole meal: an item without one (a replaced
    /// food, or one the scanner didn't price) would make it read low.
    private var totalPrice: FoodPriceEstimate? {
        let prices = includedItems.compactMap(\.price)
        guard prices.count == includedItems.count else { return nil }
        return FoodPriceEstimate.total(prices)
    }

    /// True when the model was unsure about most of what it saw.
    ///
    /// One shaky row among four is a normal scan and the per-row marker
    /// handles it. Three shaky rows out of four is not an item problem —
    /// it's the photo, and no amount of renaming fixes that.
    private var isMostlyUncertain: Bool {
        guard !items.isEmpty else { return false }
        return items.filter(\.isUncertain).count * 2 > items.count
    }

    /// Offered instead of the usual how-to line when the whole plate came
    /// back shaky. Points at the fix that actually works — a better
    /// photo — rather than leaving the user to correct every row by hand.
    private var retakeSuggestion: some View {
        HStack(alignment: .top, spacing: Spacing.xs) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(AppFont.scaled(11))
                .foregroundStyle(AppColor.warning)
            Text("Most of these are guesses. A photo taken straight on, in better light, usually sorts it — or rename the rows yourself.")
                .font(AppFont.caption2)
                .foregroundStyle(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var reviewCard: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                if image != nil {
                    photoCard(height: 200) {
                        reviewHeaderRow.padding(Spacing.md)
                    }
                } else {
                    reviewHeaderRow
                }

                // Also when it isn't the day the user was browsing: a fresh
                // photo of today goes to today even from a past day.
                if !Calendar.current.isDateInToday(logDate)
                    || !Calendar.current.isDate(logDate, inSameDayAs: logDay) {
                    Label("Logs to \(MealDaySwitcher.inlineTitle(for: logDate))", systemImage: "calendar")
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.warning)
                }

                if let insight {
                    ScanInsightCard(insight: insight, totalPrice: totalPrice)
                }

                HStack(alignment: .firstTextBaseline) {
                    Text("Detected items")
                        .font(AppFont.headline)
                        .foregroundStyle(AppColor.textPrimary)
                    Spacer()
                    Text("\(includedItems.count) selected")
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textSecondary)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                }

                if isMostlyUncertain {
                    retakeSuggestion
                } else {
                    Text("Tap a row to adjust the portion, untick anything that isn't yours, or save an item to your food library for next time.")
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                ForEach($items) { $item in
                    FoodItemEditCard(
                        item: $item,
                        waterUnit: dataStore.profile.bodyMetrics.unit,
                        onSave: { saveToLibrary(item.id) },
                        onScanPackage: {
                            packageTarget = item.id
                            isScanningPackages = true
                        }
                    )
                }

                packageScanRow
                addWordsRow

                MealScanTotalsCard(
                    calories: totalCalories,
                    proteinG: totalProtein,
                    carbsG: totalCarbs,
                    fatG: totalFat
                )

                if suggestedMealName != nil && includedItems.count > 1 {
                    combineControl
                }

                MealCategoryPicker(selection: Binding(
                    get: { category }, set: { category = $0; categoryPickedByHand = true }
                ))
                DatePicker("Log meal on", selection: Binding(
                    get: { logDate }, set: { moveLogDate(to: $0) }
                ), in: ...Date(), displayedComponents: [.date, .hourAndMinute])
                Text("Photo estimates can miss ingredients and portions. Review each item’s calories and amounts before logging.")
                    .font(AppFont.caption2).foregroundStyle(AppColor.textSecondary)
            }
            .appAnimation(AppAnimation.springSnappy, value: includedItems.count)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        // The CTA reserves its own space rather than floating, so the last
        // card always scrolls clear of it.
        .pinnedFooter {
            VStack(spacing: Spacing.sm) {
            if let draftError {
                Text(draftError).font(AppFont.caption2)
                Button("Retry saving draft") { _ = persistDraft() }.minimumHitArea()
            } else if dataStore.isEphemeral {
                // A working draft is the expected state; only say so
                // when it is not being kept, so the CTA stands alone.
                Text("Preview mode · Draft not saved").font(AppFont.caption2)
                    .foregroundStyle(AppColor.textSecondary)
            }
            GlassButton(title: addButtonTitle, style: .primary, isFullWidth: true) {
                confirm()
            }
            .disabled(includedItems.isEmpty || hasLogged || isReadingAddition)
            .accessibilityIdentifier("meal-scan-log")
            .padding(.top, Spacing.lg)
            .padding(.bottom, Spacing.sm)
            }
        }
    }

    /// What the photo or the first description missed, said or typed:
    /// "and a Coke". Read the same way and added under the found items.
    private var addWordsRow: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Button {
                Haptics.impact(.soft)
                additionError = nil
                refreshScansRemaining()
                guard scansRemaining != 0 else {
                    showScanLimitPaywall = !storeService.isProUser
                    return
                }
                addText = ""
                isAddingWords = true
            } label: {
                reviewActionLabel(icon: "mic.fill", busy: isReadingAddition,
                                  title: isReadingAddition ? "Reading…" : "Type or dictate more food")
            }
            .buttonStyle(.plain)
            .disabled(isReadingAddition || hasLogged)
            .accessibilityIdentifier("meal-scan-add-words")
            if let additionError {
                Text(additionError)
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Barcodes of the packages used: exact label values per food, the
    /// amount still the scan's. Free, like every barcode scan.
    private var packageScanRow: some View {
        Button {
            Haptics.impact(.soft)
            packageTarget = nil
            isScanningPackages = true
        } label: {
            reviewActionLabel(icon: "barcode.viewfinder", busy: false, title: "Scan package barcodes")
        }
        .buttonStyle(.plain)
        .disabled(hasLogged)
        .accessibilityHint("Exact values from each package; the amounts stay from the photo.")
        .accessibilityIdentifier("meal-scan-packages")
    }

    private func reviewActionLabel(icon: String, busy: Bool, title: LocalizedStringKey) -> some View {
        HStack(spacing: Spacing.sm) {
            if busy {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: icon)
                    .accessibilityHidden(true)
            }
            Text(title)
            Spacer(minLength: 0)
        }
        .font(AppFont.subheadline.weight(.semibold))
        .foregroundStyle(AppColor.accentPrimary)
        .padding(.horizontal, Spacing.lg)
        .frame(minHeight: Spacing.minimumHitTarget)
        .glassSurface(cornerRadius: Spacing.controlCornerRadius)
        // A quiet accent edge so it reads as a control on the light
        // page, not a footer.
        .overlay {
            RoundedRectangle(cornerRadius: Spacing.controlCornerRadius, style: .continuous)
                .strokeBorder(AppColor.accentPrimary.opacity(0.4), lineWidth: 1)
        }
        .contentShape(Rectangle())
    }

    /// Reads the added words like a described meal and appends what it
    /// found, grounded the same way, without touching the items already
    /// reviewed.
    private func addDescribed(_ text: String) async {
        isReadingAddition = true
        additionError = nil
        defer { isReadingAddition = false }
        do {
            let result = try await MealScannerService.shared.describeMeal(
                text, corrections: ScanCorrectionMemory.shared.recent, metered: true)
            if !storeService.isProUser {
                MealScanQuota.recordSuccessfulScan()
                refreshScansRemaining()
            }
            try Task.checkCancellation()
            let myFoods = dataStore.profile.customFoods
            let grounded = await FoodGrounding.ground(result.items, myFoods: myFoods)
            let drinkFlags = result.items.map {
                result.insight.kind == .drink || FoodGrounding.match($0, in: myFoods)?.isDrink == true
            }
            try Task.checkCancellation()
            items.append(contentsOf: PackageMemory.shared.applied(
                to: zip(grounded, drinkFlags).map { EditableFoodItem(from: $0).markedAsDrink($1) }))
            Haptics.success()
            _ = persistDraft()
        } catch MealScannerService.ScanError.scanAllowanceSpent {
            MealScanQuota.recordAllowanceExhausted()
            refreshScansRemaining()
            additionError = MealScannerService.ScanError.scanAllowanceSpent.localizedDescription
            showScanLimitPaywall = !storeService.isProUser
        } catch {
            guard !Task.isCancelled, !(error is CancellationError) else { return }
            additionError = (error as? MealScannerService.ScanError)?.describedMealDescription
                ?? (error as? LocalizedError)?.errorDescription
                ?? String(localized: "Couldn't read that. Check your connection and try again.")
            Haptics.error()
        }
    }

    /// Offered only when the model recognised the plate as one dish.
    ///
    /// Spaghetti, a bolognese sauce and a basil garnish are three rows worth
    /// re-portioning separately, and one thing the user ate. The diary wants
    /// the second reading; the portion controls want the first. So both exist
    /// and this picks which one gets written — defaulting to the single line,
    /// because "Spaghetti Bolognese" is the honest answer to "what did you
    /// eat" and three rows is bookkeeping nobody asked for.
    private var combineControl: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Toggle(isOn: $logAsOneMeal) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Log as one meal")
                        .font(AppFont.subheadline)
                        .fontWeight(.semibold)
                        .foregroundStyle(AppColor.textPrimary)
                    Text(logAsOneMeal
                         ? "One diary entry with the combined macros."
                         : "\(includedItems.count) separate entries, one per item.")
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textSecondary)
                }
            }
            .tint(AppColor.accentPrimary)

            if logAsOneMeal {
                GlassTextField(placeholder: "Meal name", text: $mealName, icon: "fork.knife")
                    .textInputAutocapitalization(.words)
                    .accessibilityLabel("Meal name")
            }
        }
        .padding(Spacing.lg)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        .appAnimation(AppAnimation.springSnappy, value: logAsOneMeal)
    }

    private var reviewHeaderRow: some View {
        HStack(alignment: .bottom) {
            detectedBadge
            Spacer(minLength: Spacing.sm)
            retakeButton
        }
    }

    /// Sits on the photo, where the count belongs — it describes the picture.
    private var detectedBadge: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: Spacing.xs) {
                Image(systemName: "checkmark.circle.fill")
                    .font(AppFont.scaled(13, weight: .bold))
                    .foregroundStyle(AppColor.success)
                Text("^[\(items.count) item](inflect: true) detected")
                    .font(AppFont.scaled(13, weight: .semibold))
                    .foregroundStyle(AppColor.textPrimary)
            }
            Text("\(totalCalories) kcal")
                .font(AppFont.scaled(20, weight: .medium))
                .foregroundStyle(AppColor.textPrimary)
                .monospacedDigit()
                .contentTransition(.numericText())
        }
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, Spacing.sm)
        .glassSurface(cornerRadius: Spacing.smallCornerRadius)
        .accessibilityElement(children: .combine)
    }

    private var retakeButton: some View {
        Button {
            Haptics.impact(.soft)
            discardIsRetake = true
            discardConfirmation = true
        } label: {
            HStack(spacing: Spacing.xs) {
                Image(systemName: "arrow.counterclockwise")
                Text(image == nil ? "Start over" : "Retake")
            }
            .font(AppFont.scaled(13, weight: .semibold))
            .foregroundStyle(AppColor.textPrimary)
            .padding(.horizontal, Spacing.md)
            .padding(.vertical, Spacing.sm)
            .glassSurfaceCapsule()
        }
        .buttonStyle(.plain)
        .minimumHitArea()
        .accessibilityLabel(image == nil ? "Start over" : "Retake photo")
    }

    private var combinesItems: Bool {
        Self.combinesIntoOneEntry(logAsOneMeal: logAsOneMeal, includedCount: includedItems.count)
    }

    /// One ticked item is logged under its own name: combining it would
    /// file a lone side salad as "Spaghetti Bolognese".
    nonisolated static func combinesIntoOneEntry(logAsOneMeal: Bool, includedCount: Int) -> Bool {
        logAsOneMeal && includedCount > 1
    }

    /// `LocalizedStringKey`, not `String`: GlassButton takes a key, and
    /// interpolating the count produces the same "Add %lld items" key the
    /// manual `String(format:)` was looking up — so this is the identical
    /// lookup expressed in the type the button actually wants.
    private var addButtonTitle: LocalizedStringKey {
        if combinesItems { return "Log meal · \(totalCalories) kcal" }
        return includedItems.count <= 1
            ? "Log meal · \(totalCalories) kcal"
            : "Log \(includedItems.count) items · \(totalCalories) kcal"
    }

    private var errorCard: some View {
        EmptyStateView(
            icon: "exclamationmark.triangle.fill",
            title: "Couldn't read this meal",
            message: LocalizedStringKey(errorText ?? String(localized: "Something went wrong. Check your connection and retry.")),
            action: canRetry ? retryAction : newPhotoAction,
            secondary: canRetry && image != nil ? newPhotoAction : nil
        )
    }

    private var canRetry: Bool { (image != nil || describedMeal != nil) && !errorNeedsNewPhoto }

    private var retryAction: EmptyStateView.Action {
        .init(title: "Retry", icon: "arrow.clockwise") { retryAnalysis() }
    }

    private var newPhotoAction: EmptyStateView.Action {
        if describedMeal != nil {
            return .init(title: "Edit description", icon: "pencil") { editDescription() }
        }
        return .init(title: image == nil ? "Try again" : "Choose another photo", icon: "photo.on.rectangle") { chooseAnotherPhoto() }
    }

    /// Reopens the description sheet; `mealText` still holds what was typed.
    private func editDescription() {
        chooseAnotherPhoto()
        isDescribing = true
    }

    /// Re-runs analysis on the photo already loaded, or the meal already
    /// described — no need to re-pick or re-type after a transient failure.
    private func retryAnalysis() {
        let image = image, describedMeal = describedMeal
        guard image != nil || describedMeal != nil else { return chooseAnotherPhoto() }
        errorText = nil
        phase = .analyzing
        inFlightTask?.cancel()
        inFlightTask = Task {
            if let image {
                await runAnalysis(on: image)
            } else if let describedMeal {
                await runAnalysis(describing: describedMeal)
            }
        }
    }

    private func chooseAnotherPhoto() {
        errorText = nil
        errorNeedsNewPhoto = false
        image = nil
        describedMeal = nil
        photoScale = nil
        selectedItem = nil
        phase = .pickImage
    }

    private var draftSnapshot: MealScanDraft {
        MealScanDraft(items: items, photo: draftPhoto, date: logDate, category: category,
                      suggestedName: suggestedMealName, name: mealName, combine: logAsOneMeal,
                      pendingEntries: pendingEntries, undoRequested: undoRequested, insight: insight,
                      categoryPickedByHand: categoryPickedByHand, recordedCorrections: recordedCorrections)
    }

    private func loadDraft() {
        guard draftGeneration == MealScanDraftStore.shared.generation else { onClose(); return }
        guard !checkedDraft else { return }
        checkedDraft = true
        #if DEBUG
        if dataStore.isEphemeral && ProcessInfo.processInfo.arguments.contains("--food-review-fixture") {
            recovery = MealScanDraft.reviewFixture()
            return
        }
        #endif
        guard !dataStore.isEphemeral else { return }
        do {
            recovery = try MealScanDraftStore.shared.load()
            draftError = nil
        } catch { draftError = String(localized: "Couldn't read your saved scan. Retry or explicitly discard it to start again.") }
    }

    @discardableResult private func persistDraft() -> Bool {
        guard draftGeneration == MealScanDraftStore.shared.generation else {
            draftError = String(localized: "The account changed. Close this scan and reopen it.")
            return false
        }
        guard !dataStore.isEphemeral else { return true }
        do {
            try MealScanDraftStore.shared.save(draftSnapshot)
            draftError = nil
            return true
        } catch {
            draftError = String(localized: "Couldn't save the latest draft edits. Keep this review open and retry.")
            return false
        }
    }

    private func resumeDraft(_ draft: MealScanDraft) {
        items = draft.items
        draftPhoto = draft.photo
        image = draft.photo.flatMap(UIImage.init(data:))
        photoScale = nil
        chosenLogDate = draft.date
        category = draft.category
        categoryPickedByHand = draft.categoryPickedByHand ?? (draft.category != MealCategory.auto(for: draft.date))
        suggestedMealName = draft.suggestedName
        insight = draft.insight
        mealName = draft.name
        logAsOneMeal = draft.combine
        pendingEntries = draft.pendingEntries
        undoRequested = draft.undoRequested
        recordedCorrections = draft.recordedCorrections ?? []
        recovery = nil
        let savedIDs = Set(dataStore.profile.mealHistory.map(\.id))
        if !pendingEntries.isEmpty {
            if undoRequested { phase = .saveError }
            else if pendingEntries.allSatisfy({ savedIDs.contains($0.id) }) {
                hasLogged = true
                phase = .logged
            } else { phase = .saveError }
        } else { phase = .review }
    }

    private func discardDraft() {
        guard draftGeneration == MealScanDraftStore.shared.generation else { onClose(); return }
        do {
            if !dataStore.isEphemeral { try MealScanDraftStore.shared.discard() }
            phase = .pickImage
            recovery = nil
            draftError = nil
            items = []
            insight = nil
            image = nil
            photoScale = nil
            draftPhoto = nil
            selectedItem = nil
            pendingEntries = []
            undoRequested = false
            hasLogged = false
        } catch { draftError = String(localized: "Couldn't discard the draft. Please retry.") }
    }

    // MARK: - Actions

    private func loadImage(from item: PhotosPickerItem?) async {
        guard let item else { return }
        do {
            guard
                let data = try await item.loadTransferable(type: Data.self),
                let ui = UIImage(data: data)
            else {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    errorText = String(localized: "Couldn't load that photo. Try a different one.")
                    errorNeedsNewPhoto = true
                    phase = .error
                }
                return
            }
            // Capture EXIF date so a meal picked from a yesterday-
            // dinner photo logs into yesterday's bucket, not today's
            // (audit Meals HIGH 2). Read from the file itself, which
            // needs no Photos permission; falls back to now only when
            // the image carries no capture date.
            let capturedAt = PhotoCaptureDate.captureDate(fromImageData: data) ?? Date()
            try Task.checkCancellation()
            await MainActor.run {
                image = ui
                describedMeal = nil
                photoScale = nil
                capturedAtDate = capturedAt
                chosenLogDate = nil
                phase = .analyzing
            }
            await runAnalysis(on: ui)
        } catch {
            guard !Task.isCancelled else { return }
            await MainActor.run {
                // Never surface raw PHPhotosErrorDomain strings to
                // the user — those read "The operation couldn't be
                // completed. (PHPhotosErrorDomain error 3304.)"
                // which is unactionable (audit Meals HIGH 3). Log
                // the underlying string at .private privacy for
                // diagnostic purposes.
                AppLog.persistence.error("PhotosPicker loadImage failed: \(error.localizedDescription, privacy: .private)")
                errorText = String(localized: "Couldn't load that photo. Try another one.")
                errorNeedsNewPhoto = true
                phase = .error
            }
        }
    }

    /// A camera photo, with the LiDAR scale when the phone measured one.
    private func photographed(_ captured: UIImage, scale: PhotoScale?) {
        isShowingCamera = false
        image = captured
        describedMeal = nil
        photoScale = scale
        capturedAtDate = Date()
        chosenLogDate = nil
        phase = .analyzing
        inFlightTask?.cancel()
        inFlightTask = Task { await runAnalysis(on: captured) }
    }

    private func runAnalysis(on image: UIImage) async {
        await analyse(photo: image) {
            try await MealScannerService.shared.smartScan(
                image: image, hint: photoScale?.hint, corrections: ScanCorrectionMemory.shared.recent, metered: true)
        }
    }

    private func runAnalysis(describing text: String) async {
        await analyse(photo: nil) {
            try await MealScannerService.shared.describeMeal(
                text, corrections: ScanCorrectionMemory.shared.recent, metered: true)
        }
    }

    /// Shared tail of a photo or a described meal: ground the items,
    /// fill the review and save the draft.
    private func analyse(photo image: UIImage?, scan: () async throws -> MealScannerService.SmartScan) async {
        do {
            let result = try await scan()
            guard !result.items.isEmpty else { throw MealScannerService.ScanError.noFoodDetected }
            // The proxy has already run the paid scan, so it counts even
            // if the sheet closes while the items are being grounded.
            if !storeService.isProUser {
                await MainActor.run {
                    MealScanQuota.recordSuccessfulScan()
                    refreshScansRemaining()
                }
            }
            try Task.checkCancellation()
            let myFoods = dataStore.profile.customFoods
            // One packaged product starts at its label serving, not the
            // whole pack the photo shows.
            let scanned = result.items.count == 1
                ? result.items.map { SmartFoodLogic.servingItem($0, package: result.package) }
                : result.items
            let grounded = await FoodGrounding.ground(scanned, myFoods: myFoods)
            // The scan's kind covers the whole photo or text, so a drink
            // scan marks every item; in a mixed meal, an item matched to a
            // My Food the user saved as a drink is one too.
            let drinkFlags = scanned.map {
                result.insight.kind == .drink || FoodGrounding.match($0, in: myFoods)?.isDrink == true
            }
            try Task.checkCancellation()
            // A single item is already its own name; only a multi-item
            // meal gets the "log as one meal" reading.
            let dishName = result.insight.kind == .meal && result.items.count > 1
                ? result.insight.title.nilIfEmpty : nil
            await MainActor.run {
                draftPhoto = image.flatMap { ($0.resizedTo(maxEdge: 1200) ?? $0).jpegData(compressionQuality: 0.75) }
                // A drink earns water like a barcode drink.
                items = PackageMemory.shared.applied(
                    to: zip(grounded, drinkFlags).map { EditableFoodItem(from: $0).markedAsDrink($1) })
                insight = result.insight
                suggestedMealName = dishName
                mealName = dishName ?? ""
                // Default to one line in the diary when the plate is clearly
                // one dish. "Spaghetti Bolognese" is what the user ate; three
                // rows is bookkeeping they did not ask for.
                logAsOneMeal = dishName != nil
                // Auto-categorise from the PHOTO's capture time, not
                // the analyze-finished time. Otherwise a yesterday-
                // dinner photo picked at 10am gets bucketed as snack
                // (audit Meals M1).
                if let initialCategory, Calendar.current.isDateInToday(logDate) {
                    category = initialCategory
                    categoryPickedByHand = true
                } else {
                    category = MealCategory.auto(for: logDate)
                    categoryPickedByHand = false
                }
                chosenLogDate = logDate
                phase = .review
                _ = persistDraft()
                Haptics.success()
            }
        } catch MealScannerService.ScanError.scanAllowanceSpent {
            guard !Task.isCancelled else { return }
            await MainActor.run { allowanceSpentOnServer() }
        } catch {
            guard !Task.isCancelled else { return }
            await MainActor.run {
                if image == nil, let described = (error as? MealScannerService.ScanError)?.describedMealDescription {
                    errorText = described
                } else if let described = (error as? LocalizedError)?.errorDescription {
                    errorText = described
                } else {
                    AppLog.diagnostics.error("Meal scan failed: \(error.localizedDescription, privacy: .public)")
                    errorText = String(localized: "Couldn't analyze this meal. Check your connection and try again.")
                }
                errorNeedsNewPhoto = (error as? MealScannerService.ScanError)?.needsDifferentPhoto ?? false
                phase = .error
                Haptics.error()
            }
        }
    }

    /// Logs one `MealEntry` per ticked item. Each carries the same
    /// capture date + category, so a single photo of a sandwich and a
    /// soda lands as two editable rows in the day's log. Uses the
    /// photo's capture time so a yesterday-dinner photo picked at 10am
    /// today logs into yesterday's bucket.
    private func confirm() {
        let toLog = includedItems
        guard !toLog.isEmpty, !hasLogged else { return }
        if combinesItems {
            let name = mealName.trimmingCharacters(in: .whitespacesAndNewlines)
            pendingEntries = [MealEntry(date: logDate, category: category,
                name: name.isEmpty ? (suggestedMealName ?? String(localized: "Meal")) : name,
                calories: totalCalories, proteinG: totalProtein, carbsG: totalCarbs, fatG: totalFat,
                source: .photo, components: toLog.map(\.component),
                waterMillilitres: EditableFoodItem.waterMillilitres(of: toLog))]
        } else {
            pendingEntries = toLog.map { item in
                MealEntry(id: item.id, date: logDate, category: category, name: item.loggedName,
                          calories: item.calories, proteinG: item.proteinG, carbsG: item.carbsG,
                          fatG: item.fatG, source: .photo, components: [item.component],
                          waterMillilitres: item.waterMillilitres)
            }
        }
        savePending()
    }

    /// One logged entry from a photo keeps that photo as its picture.
    /// Several entries from one photo would each show the whole plate, so
    /// they keep their artwork instead.
    private func keepPhoto(for entries: [MealEntry]) {
        guard let image, entries.count == 1, let entry = entries.first else { return }
        Task { await MealPhotoStore.shared.keep(image, for: entry.id) }
    }

    private func savePending() {
        guard !pendingEntries.isEmpty, persistDraft() else { return }
        phase = .saving
        Task { @MainActor in
            await Task.yield()
            guard draftGeneration == MealScanDraftStore.shared.generation else {
                phase = .saveError
                return
            }
            do {
                let draftCleared = try MealScanDraftStore.shared.commit(pendingEntries, undo: undoRequested, to: dataStore)
                if undoRequested {
                    ScanCorrectionMemory.shared.revert(recordedCorrections)
                    recordedCorrections = []
                    pendingEntries = []
                    undoRequested = false
                    hasLogged = false
                    // Fresh IDs allow the reviewed meal to be logged again after Undo.
                    items = items.map { $0.withFreshIdentity() }
                    phase = .review
                    _ = persistDraft()
                } else {
                    hasLogged = true
                    phase = .logged
                    rememberCorrections()
                    PackageMemory.shared.remember(includedItems)
                    keepPhoto(for: pendingEntries)
                    if !draftCleared {
                        // The leftover draft keeps what the log taught the
                        // scanner, so an Undo resumed from it reverts that too.
                        _ = persistDraft()
                        draftError = String(localized: "The meal is saved, but draft cleanup failed. Retry Done.")
                    }
                    Haptics.success()
                }
            } catch {
                phase = .saveError
            }
        }
    }

    /// Teaches the scanner the renames and portion fixes in what was just
    /// logged, so the next scan of the same food starts from them.
    /// Undo takes them back through `recordedCorrections`.
    private func rememberCorrections() {
        recordedCorrections = includedItems.compactMap { item in
            guard let seen = item.aiName else { return nil }
            return ScanCorrectionMemory.shared.record(seen: seen, seenGrams: item.aiGrams, loggedAs: item.loggedName,
                                                      grams: item.grams, brand: item.brand)
        }
    }

    private var loggedCalories: Int { pendingEntries.reduce(0) { $0 + $1.calories } }

    /// One logged row is named as logged; separate rows are counted.
    private var loggedTitle: String {
        guard pendingEntries.count > 1 else { return pendingEntries.first?.name ?? String(localized: "Meal") }
        return String(localized: "\(pendingEntries.count) items")
    }

    /// Moving the meal to another time of day re-files it under the meal
    /// that time belongs to, unless the user already picked one by hand.
    private func moveLogDate(to date: Date) {
        if !categoryPickedByHand {
            category = MealCategory.auto(for: date)
        }
        chosenLogDate = date
    }

    private func announcement(for phase: Phase) -> String? {
        switch phase {
        case .review:
            return String(localized: "Results ready. Review before logging.")
        case .error:
            return errorText ?? String(localized: "Something went wrong. Check your connection and retry.")
        case .logged:
            return MealDaySwitcher.addedTitle(for: logDate)
        case .saveError:
            return String(localized: "Meal save needs attention")
        case .pickImage, .analyzing, .saving:
            return nil
        }
    }

    private var addedTitle: String { MealDaySwitcher.addedTitle(for: logDate) }

    private var loggedCard: some View {
        VStack(spacing: Spacing.lg) {
            MilestoneArtwork(size: 64)
            // Same title as the barcode and library success screens, so
            // the three ways of logging end on the same words.
            Text(addedTitle)
                .font(AppFont.title2)
                .foregroundStyle(AppColor.textPrimary)
            LoggedCaloriePanel(
                productName: loggedTitle,
                deltaCalories: loggedCalories,
                totalCalories: dataStore.liveConsumption(on: logDate).caloriesKcal,
                targetCalories: dataStore.nutritionTargets(on: logDate)?.calories ?? 0,
                date: logDate
            )
            if dataStore.isEphemeral {
                Text("Preview mode · No meal saved to storage.")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textSecondary)
            }
            if let draftError {
                Text(draftError)
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.warning)
            }
            VStack(spacing: Spacing.sm) {
                GlassButton(title: "Done", style: .primary, isFullWidth: true) { finishLogged() }
                GlassButton(title: "Undo meal log", icon: "arrow.uturn.backward", style: .ghost) {
                    undoRequested = true
                    savePending()
                }
            }
        }
        .accessibilityIdentifier("meal-scan-logged")
    }

    private var saveErrorCard: some View {
        VStack(spacing: Spacing.lg) {
            Image(systemName: "exclamationmark.triangle")
                .font(AppFont.scaled(34, relativeTo: .largeTitle))
                .foregroundStyle(AppColor.warning)
            Text(undoRequested ? "Couldn't undo the meal" : "Meal save needs attention").font(AppFont.title2)
            Text("Nothing was logged twice. Retry to finish.")
                .font(AppFont.callout).multilineTextAlignment(.center)
            if let draftError { Text(draftError).font(AppFont.caption2) }
            GlassButton(title: "Retry", isFullWidth: true) { savePending() }
            if !undoRequested && !pendingEntries.contains(where: { meal in dataStore.profile.mealHistory.contains { $0.id == meal.id } }) {
                Button("Return to review") {
                    pendingEntries = []
                    phase = .review
                    _ = persistDraft()
                }.minimumHitArea()
            }
        }
    }

    private func finishLogged() {
        guard draftGeneration == MealScanDraftStore.shared.generation else { onClose(); return }
        do {
            if !dataStore.isEphemeral { try MealScanDraftStore.shared.discard() }
            phase = .pickImage
            onClose()
        } catch { draftError = String(localized: "The meal is saved, but draft cleanup failed. Retry Done.") }
    }

    /// Saves the item to the user's food library as a `CustomFood` so it
    /// can be re-logged later from search without re-scanning. Macros are
    /// stored per-100g (derived on the item) and the model's depicted
    /// portion is recorded as the canonical one-serving size.
    ///
    /// Re-saving the same scanned item reuses the existing same-name
    /// food's id so `saveCustomFood` updates it in place instead of
    /// cluttering "My Foods" with duplicates.
    private func saveToLibrary(_ id: UUID) {
        // Read the live item so an inline rename / portion edit made just
        // before tapping Save is reflected, rather than a stale copy
        // captured when the row was built.
        guard let item = items.first(where: { $0.id == id }) else { return }

        let normalizedName = item.loggedName.lowercased()
        let existing = dataStore.profile.customFoods.first { candidate in
            candidate.brand == item.brand
                && candidate.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased() == normalizedName
        }

        // A matching My Food keeps what a scan can't know (its barcode,
        // packshot, micros, drink flag), so the next barcode scan still
        // opens the user's version.
        var food = existing ?? CustomFood(name: item.loggedName, brand: item.brand, per100g: item.per100g)
        food.name = item.loggedName
        var per100g = item.per100g
        if per100g.micros == nil { per100g.micros = existing?.per100g.micros }
        food.per100g = per100g
        // One serving = the depicted portion (or the replacement food's
        // serving), not whatever the user dialed the portion to before
        // saving, so the library's "Serving" mode stays accurate on re-log.
        if let servingGrams = item.servingGrams, servingGrams > 0 {
            food.servingGrams = servingGrams
            food.servingLabel = item.servingLabel
        } else if existing == nil {
            food.servingLabel = item.servingLabel
        }
        food.pricePer100g = item.pricePer100g ?? existing?.pricePer100g
        food.isDrink = item.isDrink ?? existing?.isDrink
        dataStore.saveCustomFood(food)
        Haptics.success()
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            items[index].savedToLibrary = true
        }
    }
}

// MARK: - Editable scanned item

/// One scanned food the user can tune before logging. Macros are held on
/// a per-100g basis (derived from the model's portion estimate) so the
/// grams stepper rescales calories/protein/carbs/fat live, matching the
/// portion math the rest of the food flow already uses.
struct EditableFoodItem: Identifiable, Hashable, Codable {
    var id: UUID
    var name: String
    var per100g: ScannedProduct.Nutriments
    let originalPer100g: ScannedProduct.Nutriments
    var nutritionEdited = false
    var replacementSourceID: String?
    /// Set when the values came from a package the person scanned after
    /// the photo, so the row says so. The amount is still the scan's.
    var packageBarcode: String?
    /// The package was remembered from an earlier meal, not scanned now.
    var packageFromMemory: Bool?
    var replacementServingGrams: Double?
    var replacementServingLabel: String?
    var replacedName: String?
    var replacedQuantityLabel: String?
    var replacedBrand: String?
    var grams: Double
    /// The model's original portion estimate, offered as a one-tap
    /// "Serving" preset so the user can snap back to it.
    let aiGrams: Double
    var quantityLabel: String
    var include: Bool
    var savedToLibrary: Bool
    /// The model's own probability that it named this food correctly.
    ///
    /// It has always come back on the wire and was always thrown away,
    /// which is why a shaky guess looked exactly like a certain one —
    /// "Tomato slices" on a plate of melon read as settled fact. Keeping
    /// it lets the row say so.
    let confidence: Double
    /// Whether the portion controls step in whole servings or raw grams.
    /// Defaults to servings — most people think "1 sandwich", not "180 g".
    var portionMode: PortionMode = .serving
    var brand: String?
    /// Amounts the scanner suggested for this particular food, shown as
    /// the first quick-pick chips.
    var portionOptions: [FoodPortionOption]?
    /// Typical price of the scanner's depicted amount (`aiGrams`).
    var aiPrice: FoodPriceEstimate?
    /// What the scanner called it, before any rename or replacement.
    var aiName: String?
    /// A detail the photo couldn't show, and which answer the user picked
    /// (nil: the first, which the scan's values already assume).
    var question: ScanQuestion?
    var answerIndex: Int?
    var verifiedBy: VerifiedFoodSource?
    /// The scan read the whole photo or text as a drink.
    var scanIsDrink: Bool?
    /// A replacement product's own drink flag.
    var replacementIsDrink: Bool?
    /// The scanner saw several identical pieces; one serving is one piece.
    var pieces: ScanPieces?

    var isDrink: Bool? { replacementSourceID == nil ? scanIsDrink : replacementIsDrink }

    /// Water a hydrating drink adds when logged, the same rule a barcode
    /// drink follows. Nil for food and for drinks with real calories.
    var waterMillilitres: Double? {
        guard isDrink == true, per100g.calories <= ScannedProduct.hydratingCaloriesPer100ml,
              grams.isFinite, grams > 0 else { return nil }
        return grams
    }

    /// The water a combined entry of `items` adds, or nil when none count.
    static func waterMillilitres(of items: [EditableFoodItem]) -> Double? {
        let water = items.compactMap(\.waterMillilitres)
        return water.isEmpty ? nil : water.reduce(0, +)
    }

    func markedAsDrink(_ isDrink: Bool) -> EditableFoodItem {
        var copy = self
        copy.scanIsDrink = isDrink ? true : nil
        return copy
    }

    /// Below this the row asks the user to confirm the name.
    ///
    /// 0.6 rather than 0.5: the cost of a false alarm is one glance at a
    /// name the user was going to read anyway, and the cost of a miss is
    /// a wrong food silently entering their day. The asymmetry says flag
    /// early.
    static let uncertaintyThreshold: Double = 0.6

    var isUncertain: Bool { replacementSourceID == nil && confidence < Self.uncertaintyThreshold }

    enum PortionMode: String, CaseIterable, Identifiable, Codable {
        case serving, grams
        var id: Self { self }
        var label: LocalizedStringKey { self == .serving ? "Servings" : "Grams" }
    }

    /// Clamps a portion to the range the scanner itself accepts.
    static func clampedGrams(_ value: Double) -> Double {
        let range = MealScannerService.itemGramRange
        return min(max(value, range.lowerBound), range.upperBound)
    }

    /// Moves the portion by `delta` grams, never against the tap — a
    /// portion already past either end stays where it is.
    mutating func stepGrams(by delta: Double) {
        let target = Self.clampedGrams(grams + delta)
        grams = delta > 0 ? max(grams, target) : min(grams, target)
    }

    /// Current portion expressed in servings of `oneServingGrams`.
    var servings: Double { oneServingGrams > 0 ? grams / oneServingGrams : 1 }

    /// One serving for the portion controls: the replacement food's own
    /// serving once swapped, else the scanner's depicted portion. A
    /// replacement that states no serving uses 100 g — the scanner's
    /// portion described a different food.
    var oneServingGrams: Double {
        if let servingGrams, servingGrams > 0 { return servingGrams }
        return replacementSourceID == nil ? aiServingGrams : Self.unstatedReplacementServingGrams
    }

    private static let unstatedReplacementServingGrams: Double = 100

    /// The scanner's suggested amounts describe the food it saw, so a
    /// replacement food drops them.
    var activePortionOptions: [FoodPortionOption] {
        replacementSourceID == nil ? portionOptions ?? [] : []
    }

    /// The name to log: the edited one, or the scanner's when the field
    /// was cleared, so the diary never gets a blank row.
    var loggedName: String { name.nilIfEmpty ?? aiName?.nilIfEmpty ?? String(localized: "Food") }

    /// One serving: the scanner's depicted portion, or the replacement
    /// food's own serving once the user has swapped the food.
    var servingGrams: Double? { replacementSourceID == nil ? aiServingGrams : replacementServingGrams }
    var servingLabel: String? {
        guard replacementSourceID == nil else { return replacementServingLabel }
        // "3 sausages" names all the pieces, not one serving of them.
        if let pieces { return pieces.label ?? String(localized: "1 pc", comment: "One piece of a scanned food when the scan named no piece, e.g. one of three sausages") }
        return quantityLabel.nilIfEmpty
    }

    /// One serving of the scanned food: a piece when the scanner counted
    /// pieces, else everything it saw.
    private var aiServingGrams: Double { aiGrams / Double(pieces?.count ?? 1) }

    var component: MealFoodComponent {
        MealFoodComponent(id: id.uuidString, name: loggedName, grams: grams,
                          servingGrams: servingGrams, servingLabel: servingLabel,
                          per100g: per100g, sourceID: replacementSourceID, isDrink: isDrink)
    }

    init(from item: MealScannerService.ScannedFoodItem) {
        id = item.id
        name = item.name.prefix(1).uppercased() + item.name.dropFirst()
        // A zero/missing weight estimate falls back to a 100 g basis so
        // the per-100g math stays finite; the user can correct the
        // portion in the review card.
        let basis = item.grams > 0 ? item.grams : 100
        aiGrams = basis
        grams = basis
        quantityLabel = item.quantityLabel
        include = true
        savedToLibrary = false
        confidence = item.confidence
        brand = item.brand
        portionOptions = item.portionOptions
        aiPrice = item.price
        aiName = item.name
        question = item.question
        verifiedBy = item.verifiedBy
        pieces = item.pieces
        per100g = SmartFoodLogic.per100g(of: item)
        originalPer100g = per100g
    }

    /// The scanner priced its own guess, so a replacement food has none.
    private var scanPrice: FoodPriceEstimate? { replacementSourceID == nil ? aiPrice : nil }
    /// The estimate rescaled to the amount currently dialled in.
    var price: FoodPriceEstimate? { scanPrice?.scaled(by: grams / aiGrams) }
    var pricePer100g: FoodPriceEstimate? { scanPrice?.scaled(by: 100 / aiGrams) }

    func withFreshIdentity() -> EditableFoodItem {
        var copy = self
        copy.id = UUID()
        return copy
    }

    mutating func correctNutrition(_ meal: LoggableMeal) {
        guard grams.isFinite, grams > 0,
              [meal.calories, meal.proteinG, meal.carbsG, meal.fatG].allSatisfy({ (0...100_000).contains($0) }) else { return }
        per100g = .init(calories: Double(meal.calories) / grams * 100,
                       proteinG: Double(meal.proteinG) / grams * 100,
                       carbsG: Double(meal.carbsG) / grams * 100,
                       fatG: Double(meal.fatG) / grams * 100,
                       // The edit covers energy and the three macros only;
                       // the scan's fibre, sugar and micronutrients still
                       // describe the food.
                       fiberG: per100g.fiberG, sugarsG: per100g.sugarsG, micros: per100g.micros)
        nutritionEdited = true
        savedToLibrary = false
    }

    /// Offered only while the values are still the scan's own; a manual
    /// edit or a replacement food makes the question moot.
    var openQuestion: ScanQuestion? {
        guard !nutritionEdited, replacementSourceID == nil else { return nil }
        return question
    }

    var selectedAnswer: Int { answerIndex ?? 0 }

    /// The database check still describes the values shown.
    var activeVerification: VerifiedFoodSource? {
        guard !nutritionEdited, replacementSourceID == nil else { return nil }
        return verifiedBy
    }

    /// Swaps in the answer's values. The portion keeps any change the
    /// user already made, scaled by how the answer changes the weight
    /// (frying adds the oil's grams).
    mutating func answer(_ index: Int) {
        guard let question = openQuestion, question.answers.indices.contains(index) else { return }
        let from = question.answers[selectedAnswer]
        let to = question.answers[index]
        per100g = to.per100g
        grams = Self.clampedGrams((grams * to.grams / from.grams).rounded())
        answerIndex = index
        savedToLibrary = false
    }

    mutating func resetNutrition() {
        per100g = originalPer100g
        answerIndex = nil
        replacementSourceID = nil
        packageBarcode = nil
        packageFromMemory = nil
        replacementServingGrams = nil
        replacementServingLabel = nil
        replacementIsDrink = nil
        if let replacedName {
            name = replacedName
            brand = replacedBrand
        }
        if let replacedQuantityLabel { quantityLabel = replacedQuantityLabel }
        replacedName = nil
        replacedQuantityLabel = nil
        replacedBrand = nil
        nutritionEdited = false
        savedToLibrary = false
        portionMode = .serving
    }

    mutating func replace(with product: ScannedProduct) {
        if replacedName == nil { replacedName = name; replacedQuantityLabel = quantityLabel; replacedBrand = brand }
        name = product.name
        brand = product.brand
        per100g = product.per100g
        replacementSourceID = product.barcode
        packageBarcode = nil
        packageFromMemory = nil
        replacementServingGrams = product.servingGrams
        replacementServingLabel = product.servingSizeText
        replacementIsDrink = product.isDrink
        quantityLabel = ""
        portionMode = .grams
        nutritionEdited = true
        savedToLibrary = false
    }

    private func scaled(_ per100: Double) -> Int { Int((per100 * grams / 100).rounded()) }
    var calories: Int { scaled(per100g.calories) }
    var proteinG: Int { scaled(per100g.proteinG) }
    var carbsG: Int { scaled(per100g.carbsG) }
    var fatG: Int { scaled(per100g.fatG) }
}

// MARK: - Per-item review card

/// Editable row for one detected food: rename, include/exclude, adjust
/// the portion (stepper + Lifesum-style quick-pick chips), see macros
/// rescale live, and save the item to the food library for re-logging
/// without the camera.
private struct FoodItemEditCard: View {
    @Binding var item: EditableFoodItem
    let waterUnit: MeasurementUnit
    let onSave: () -> Void
    let onScanPackage: () -> Void
    /// Drives the sliding selection pill on the Servings/Grams control.
    /// Lets the low-confidence hint put the cursor in the name field —
    /// telling the user the name might be wrong is only half a feature
    /// if fixing it is a separate hunt for the tap target.
    @FocusState private var nameFocused: Bool
    @State private var editingNutrition = false
    @State private var editingPortion = false
    @State private var replacingFood = false

    /// Quick-pick portion presets for each mode.
    private static let gramPresets: [Double] = [50, 100, 150, 200, 300]
    private static let servingPresets: [Double] = [0.5, 1, 1.5, 2, 3]

    /// A drink's amount reads in millilitres; the value stays grams-equal.
    private var isDrink: Bool { item.isDrink == true }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            header
            if item.include {
                if let question = item.openQuestion {
                    questionRow(question)
                }
                Divider().overlay(AppColor.glassBorder)
                modePicker
                portionStepper
                presetChips
                WaterCreditNote(millilitres: item.waterMillilitres, unit: waterUnit)
                // Macros on the left, save affordance on the right —
                // one balanced row instead of two stacked ones.
                HStack(spacing: Spacing.sm) {
                    VStack(alignment: .leading, spacing: 2) {
                        macroSummary
                        if let price = item.price {
                            Text(price.formatted)
                                .font(AppFont.caption2)
                                .foregroundStyle(AppColor.textTertiary)
                                .monospacedDigit()
                                .accessibilityLabel("Estimated cost \(price.formatted)")
                        }
                    }
                    Spacer(minLength: Spacing.sm)
                    saveButton
                    moreMenu
                }
            }
        }
        .padding(Spacing.md)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        .overlay {
            RoundedRectangle(cornerRadius: Spacing.cardCornerRadius, style: .continuous)
                .strokeBorder(borderColor, lineWidth: item.include ? 1 : 0.5)
        }
        .opacity(item.include ? 1 : 0.55)
        // Only the include state animates. Binding this to the whole card
        // would re-animate every portion tap and every macro recount.
        .appAnimation(AppAnimation.springSnappy, value: item.include)
        .sheet(isPresented: $editingNutrition) {
            EditNutritionSheet(productName: item.name,
                               initial: LoggableMeal(calories: item.calories, proteinG: item.proteinG,
                                                     carbsG: item.carbsG, fatG: item.fatG),
                               onSave: { meal in item.correctNutrition(meal); editingNutrition = false },
                               onCancel: { editingNutrition = false },
                               explanation: "Enter values for the current portion. Later portion changes scale these corrected values. Reset estimate restores the scan’s original nutrition.")
        }
        .sheet(isPresented: $editingPortion) {
            FoodPortionEditor(item: item) { grams in
                item.grams = grams
                item.portionMode = .grams
            }
        }
        .sheet(isPresented: $replacingFood) {
            ReplaceScannedFoodSheet(grams: item.grams, isDrink: item.isDrink == true) { item.replace(with: $0) }
        }
    }

    /// Amber edge on a row the scanner wasn't sure of, so an uncertain
    /// item is findable while scrolling a long plate rather than only
    /// once you read its caption.
    private var borderColor: Color {
        guard item.include else { return AppColor.glassBorder }
        return item.isUncertain
            ? AppColor.warning.opacity(0.45)
            : AppColor.accentPrimary.opacity(0.30)
    }

    private var header: some View {
        HStack(spacing: Spacing.sm) {
            Button {
                Haptics.selection()
                AppAnimation.with(AppAnimation.springSnappy) { item.include.toggle() }
            } label: {
                Image(systemName: item.include ? "checkmark.circle.fill" : "circle")
                    .font(AppFont.scaled(20))
                    .foregroundStyle(item.include ? AppColor.accentPrimary : AppColor.textTertiary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .minimumHitArea()
            .accessibilityLabel(item.include ? "Exclude item" : "Include item")

            VStack(alignment: .leading, spacing: 2) {
                TextField("Item name", text: $item.name)
                    .font(AppFont.headline)
                    .foregroundStyle(AppColor.textPrimary)
                    .textInputAutocapitalization(.words)
                    .focused($nameFocused)
                if !item.quantityLabel.isEmpty {
                    Text(item.quantityLabel)
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textTertiary)
                        .lineLimit(2)
                }
                if item.packageBarcode != nil {
                    Label {
                        item.packageFromMemory == true ? Text("Your package from last time") : Text("From the package")
                    } icon: {
                        Image(systemName: "barcode.viewfinder")
                    }
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.success)
                    .lineLimit(1)
                } else if let verified = item.activeVerification {
                    Label(verified.displayName, systemImage: "checkmark.circle.fill")
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.success)
                        .lineLimit(1)
                } else if item.isUncertain {
                    uncertaintyHint
                }
            }

            Spacer(minLength: Spacing.sm)

            VStack(alignment: .trailing, spacing: 0) {
                Text("\(item.calories)")
                    .font(AppFont.scaled(20, weight: .medium))
                    .foregroundStyle(AppColor.textPrimary)
                    .monospacedDigit()
                    .fixedSize()
                    // Rolls rather than cuts when the portion changes, so the
                    // stepper visibly drives this number.
                    .contentTransition(.numericText())
                Text("kcal")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textSecondary)
            }
            .accessibilityElement(children: .combine)
        }
    }

    /// Shown when the model wasn't sure what it was looking at.
    ///
    /// The scanner cannot be made reliably right about a melon that
    /// looks like a tomato — but it already knows when it's guessing,
    /// and saying so turns a wrong number the user never questions into
    /// one they glance at and correct. Amber, not red: this is "worth a
    /// look", not "something failed".
    private var uncertaintyHint: some View {
        Button {
            nameFocused = true
        } label: {
            HStack(spacing: Spacing.xs) {
                Image(systemName: "questionmark.circle.fill")
                    .font(AppFont.scaled(11))
                Text("Not certain — check this food")
                    .font(AppFont.caption2)
            }
            .foregroundStyle(AppColor.warning)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Check this food. Tap to edit its name. Use Edit calories and macros to correct its nutrition.")
    }

    /// The scanner's follow-up about something the photo can't show.
    /// Tapping an answer swaps in its values; the calories roll.
    private func questionRow(_ question: ScanQuestion) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Label(question.question, systemImage: "sparkles")
                .font(AppFont.caption2)
                .foregroundStyle(AppColor.textSecondary)
            // Answers stay one-line capsules; they stack when a longer
            // translation would not fit side by side.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.xs) { answerChips(question) }
                VStack(alignment: .leading, spacing: Spacing.xs) { answerChips(question) }
            }
        }
    }

    private func answerChips(_ question: ScanQuestion) -> some View {
        ForEach(Array(question.answers.enumerated()), id: \.offset) { index, answer in
            let isActive = index == item.selectedAnswer
            Button {
                Haptics.selection()
                AppAnimation.with(AppAnimation.springSnappy) { item.answer(index) }
            } label: {
                Text(answer.label)
                    .font(AppFont.scaled(11, weight: .semibold))
                    .foregroundStyle(isActive ? AppColor.onAccent : AppColor.textSecondary)
                    .padding(.horizontal, Spacing.sm)
                    .padding(.vertical, Spacing.xs)
                    .background {
                        Capsule().fill(isActive ? AppColor.accentFill : AppColor.surfaceElevated)
                    }
            }
            .buttonStyle(.plain)
            .minimumHitArea()
            .accessibilityAddTraits(isActive ? .isSelected : [])
        }
    }

    private var modePicker: some View {
        GlassSegmentedControl(
            options: EditableFoodItem.PortionMode.allCases,
            selected: $item.portionMode,
            label: { $0 == .grams && isDrink ? "mL" : $0.label }
        )
    }

    private var portionStepper: some View {
        Group {
            switch item.portionMode {
            case .serving: servingStepper
            case .grams:   gramStepper
            }
        }
        .appAnimation(AppAnimation.quick, value: item.grams)
        .appSensoryFeedback(.selection, trigger: item.grams)
    }

    private var servingStepper: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack {
                Text("Amount")
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textSecondary)
                Spacer()
                stepperButton(icon: "minus.circle.fill", label: String(localized: "Fewer servings")) {
                    setServings(item.servings - 0.5)
                }
                VStack(spacing: 0) {
                    Text(servingsLabel)
                        .font(AppFont.headline)
                        .foregroundStyle(AppColor.textPrimary)
                        .monospacedDigit()
                        .contentTransition(.numericText(value: item.servings))
                        .accessibilityLabel(spokenServings(item.servings))
                    Text(isDrink ? "≈ \(Int(item.grams.rounded())) mL" : "≈ \(Int(item.grams.rounded())) g")
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textTertiary)
                }
                .frame(minWidth: 80)
                stepperButton(icon: "plus.circle.fill", label: String(localized: "More servings")) {
                    setServings(item.servings + 0.5)
                }
            }

            // Name what one serving actually is, when the scan gave a label.
            if let servingLabel = item.servingLabel {
                Text("1 serving = \(servingLabel)")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textTertiary)
                    .lineLimit(2)
            }
        }
    }

    private var gramStepper: some View {
        HStack {
            Text("Amount")
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textSecondary)
            Spacer()
            stepperButton(
                icon: "minus.circle.fill",
                label: isDrink ? String(localized: "Decrease milliliters") : String(localized: "Decrease grams")
            ) {
                item.stepGrams(by: -10)
            }
            Text(isDrink ? "\(amountText) mL" : "\(amountText) g")
                .font(AppFont.headline)
                .foregroundStyle(AppColor.textPrimary)
                .monospacedDigit()
                .fixedSize()
                .contentTransition(.numericText(value: item.grams))
                .frame(minWidth: 64)
            stepperButton(
                icon: "plus.circle.fill",
                label: isDrink ? String(localized: "Increase milliliters") : String(localized: "Increase grams")
            ) {
                item.stepGrams(by: 10)
            }
        }
    }

    private var amountText: String {
        item.grams.formatted(.number.precision(.fractionLength(0...1)))
    }

    private func stepperButton(icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(AppFont.scaled(24))
                .foregroundStyle(AppColor.accentLight)
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .accessibilityLabel(label)
        .minimumHitArea()
    }

    /// Snaps to the nearest half-serving and writes it back as grams,
    /// keeping `grams` the single source of truth for macro scaling.
    private func setServings(_ value: Double) {
        let snapped = max(0.5, (value * 2).rounded() / 2)
        item.grams = EditableFoodItem.clampedGrams((snapped * item.oneServingGrams).rounded())
    }

    private var servingsLabel: String { "\(formatCount(item.servings))×" }

    private func formatCount(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)))
    }

    /// VoiceOver reads "1.5×" as "1.5 multiplication sign".
    private func spokenServings(_ count: Double) -> String {
        count == 1 ? String(localized: "1 serving") : String(localized: "\(formatCount(count)) servings")
    }

    private var presetChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.chipSpacing) {
                ForEach(item.activePortionOptions) { option in
                    chip(label: option.label, grams: option.grams)
                }
                switch item.portionMode {
                case .serving:
                    ForEach(Self.servingPresets, id: \.self) { count in
                        chip(label: "\(formatCount(count))×", spoken: spokenServings(count), grams: count * item.oneServingGrams)
                    }
                case .grams:
                    chip(label: String(localized: "1 serving"), grams: item.oneServingGrams)
                    ForEach(Self.gramPresets, id: \.self) { grams in
                        chip(label: isDrink ? String(localized: "\(Int(grams)) mL") : "\(Int(grams)) g", grams: grams)
                    }
                }
            }
        }
    }

    private func chip(label: String, spoken: String? = nil, grams: Double) -> some View {
        let isActive = abs(item.grams - grams.rounded()) < 0.0001
        return Button {
            AppAnimation.with(AppAnimation.quick) {
                item.grams = EditableFoodItem.clampedGrams(grams.rounded())
            }
        } label: {
            Text(label)
                .font(AppFont.scaled(11, weight: .semibold))
                .foregroundStyle(isActive ? AppColor.onAccent : AppColor.textSecondary)
                .padding(.horizontal, Spacing.sm)
                .padding(.vertical, Spacing.xs)
                .background {
                    Capsule().fill(isActive ? AppColor.accentFill : AppColor.surfaceElevated)
                }
                .minimumHitArea()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spoken ?? label)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private var macroSummary: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Spacing.xs) { macroChips }
            VStack(alignment: .leading, spacing: Spacing.xs) { macroChips }
        }
    }

    @ViewBuilder
    private var macroChips: some View {
        MacroChip.protein(item.proteinG)
        MacroChip.carbs(item.carbsG)
        MacroChip.fat(item.fatG)
    }

    /// The less common corrections live behind one menu so the card keeps
    /// the stepper and presets as its only inline controls.
    private var moreMenu: some View {
        Menu {
            Button(isDrink ? "Enter exact milliliters" : "Enter exact grams", systemImage: "scalemass") { editingPortion = true }
            Button("Scan the package", systemImage: "barcode.viewfinder") { onScanPackage() }
            Button("Replace with another food", systemImage: "arrow.left.arrow.right") { replacingFood = true }
            Button("Edit calories & macros", systemImage: "pencil") { editingNutrition = true }
            if item.nutritionEdited {
                Button("Reset estimate", systemImage: "arrow.uturn.backward") { item.resetNutrition() }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(AppFont.scaled(20))
                .foregroundStyle(AppColor.accentLight)
                .minimumHitArea()
        }
        .accessibilityLabel("More options for \(item.name)")
    }

    private var saveButton: some View {
        Button(action: onSave) {
            HStack(spacing: Spacing.xs) {
                Image(systemName: item.savedToLibrary ? "checkmark" : "bookmark")
                    .font(AppFont.scaled(11, weight: .bold))
                    .contentTransition(.symbolEffect(.replace))
                    .symbolEffect(.bounce, value: item.savedToLibrary)
                Text(item.savedToLibrary ? "Saved to library" : "Save to library")
                    .font(AppFont.scaled(13, weight: .semibold))
            }
            .foregroundStyle(item.savedToLibrary ? AppColor.accentPrimary : AppColor.accentLight)
            .minimumHitArea()
        }
        .buttonStyle(.plain)
        .disabled(item.savedToLibrary)
    }
}

/// Reads when a photo was taken from its own EXIF metadata. Needs no
/// Photos permission — unlike a PhotoKit asset lookup, which silently
/// returns nothing without read access.
enum PhotoCaptureDate {

    /// EXIF `DateTimeOriginal`, interpreted in `OffsetTimeOriginal`
    /// when the camera wrote one, otherwise in `fallbackTimeZone`
    /// (EXIF's own convention: a bare timestamp is local time).
    /// Never later than `now`: a camera with a wrong clock, or a bare
    /// timestamp read in the wrong zone, would otherwise log the meal
    /// in the future.
    static func captureDate(fromImageData data: Data, fallbackTimeZone: TimeZone = .current, now: Date = Date()) -> Date? {
        guard
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
            let dateTime = exif[kCGImagePropertyExifDateTimeOriginal] as? String
        else { return nil }
        return date(
            fromExifDateTime: dateTime,
            offset: exif[kCGImagePropertyExifOffsetTimeOriginal] as? String,
            fallbackTimeZone: fallbackTimeZone
        ).map { min($0, now) }
    }

    /// Parses EXIF's `yyyy:MM:dd HH:mm:ss`. Rejects the all-zero
    /// placeholder some cameras write and any malformed string.
    static func date(fromExifDateTime dateTime: String, offset: String?, fallbackTimeZone: TimeZone) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        formatter.isLenient = false
        formatter.timeZone = offset.flatMap(timeZone(fromExifOffset:)) ?? fallbackTimeZone
        return formatter.date(from: dateTime.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)))
    }

    /// Parses EXIF's `±HH:MM` offset.
    static func timeZone(fromExifOffset offset: String) -> TimeZone? {
        let trimmed = offset.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        guard let sign = trimmed.first, sign == "+" || sign == "-" else { return nil }
        let parts = trimmed.dropFirst().split(separator: ":")
        guard
            parts.count == 2,
            parts.allSatisfy({ $0.count == 2 }),
            let hours = Int(parts[0]), let minutes = Int(parts[1]),
            hours <= 14, minutes < 60
        else { return nil }
        let seconds = (hours * 3600 + minutes * 60) * (sign == "-" ? -1 : 1)
        return TimeZone(secondsFromGMT: seconds)
    }
}
