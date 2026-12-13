import PhotosUI
import SwiftUI

/// Scan a supplement: the barcode finds the product, a photo of the label
/// reads what each serving holds. Either way the user checks the result
/// before it joins the list.
struct SupplementScanSheet: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(DataStore.self) private var dataStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    private enum Phase: Equatable {
        case choose
        case barcode
        case working
        case review(Supplement)
        case failed(String)
    }

    @State private var phase: Phase = .choose
    /// The barcode read first, kept when the label photo follows it.
    @State private var barcode: String?
    @State private var isShowingCamera = false
    @State private var isShowingLibrary = false
    @State private var libraryItem: PhotosPickerItem?
    @State private var cameraDenied = false
    @State private var detent: PresentationDetent = .medium

    var body: some View {
        NavigationStack {
            content
            .background(AppColor.background.ignoresSafeArea())
            .navigationTitle("Scan a supplement")
            .navigationBarTitleDisplayMode(.inline)
            .presentationDetents([.medium, .large], selection: $detent)
            .onChange(of: phase) { _, newPhase in
                if newPhase != .choose { detent = .large }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .accessibilityIdentifier("supplementScanCancel")
                }
            }
            .photosPicker(isPresented: $isShowingLibrary, selection: $libraryItem, matching: .images, photoLibrary: .shared())
            .onChange(of: libraryItem) { _, item in
                guard let item else { return }
                libraryItem = nil
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                        await read(image)
                    }
                }
            }
            .fullScreenCover(isPresented: $isShowingCamera) {
                CameraPicker(
                    onPicked: { image in
                        isShowingCamera = false
                        Task { await read(image) }
                    },
                    onCancel: { isShowingCamera = false },
                    cameraDevice: .rear,
                    allowsEditing: false
                )
                .ignoresSafeArea()
            }
            .alert("Camera access off", isPresented: $cameraDenied) {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Turn on Camera access for Atlas in Settings to photograph a label. You can still pick a photo.")
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if phase == .barcode {
            FridgeBarcodeSheet(onCode: lookUp, onClose: { phase = .choose })
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    switch phase {
                    case .choose:
                        chooser
                    case .barcode:
                        EmptyView()
                    case .working:
                        working
                    case .review(let supplement):
                        review(supplement)
                    case .failed(let message):
                        failed(message)
                    }
                }
                .padding(.horizontal, Spacing.screenPadding)
                .padding(.top, Spacing.lg)
                .padding(.bottom, Spacing.xxxl)
                .readableContentWidth()
            }
        }
    }

    // MARK: - Phases

    private var chooser: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            Text("Scan the barcode to find the product, or photograph the label: Atlas reads the amount of each ingredient, and you check it before saving.")
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            GlassButton(title: "Scan barcode", icon: "barcode.viewfinder", style: .secondary, isFullWidth: true) {
                phase = .barcode
            }
            photoButtons
        }
    }

    private var photoButtons: some View {
        VStack(spacing: Spacing.sm) {
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                GlassButton(title: "Photograph the label", icon: "camera.fill", style: .primary, isFullWidth: true) {
                    Task { await openCamera() }
                }
            }
            GlassButton(title: "Choose a photo", icon: "photo.on.rectangle", style: .ghost, isFullWidth: true) {
                isShowingLibrary = true
            }
        }
    }

    private var working: some View {
        VStack(spacing: Spacing.md) {
            ProgressView()
            Text("Reading the label")
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textSecondary)
        }
        .frame(maxWidth: .infinity, minHeight: 240)
    }

    private func failed(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(AppColor.warning)
                    .accessibilityHidden(true)
                Text(message)
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            photoButtons
        }
    }

    private func review(_ supplement: Supplement) -> some View {
        let entry = SupplementCatalog.entry(for: supplement)
        let existing = dataStore.profile.supplements.first { $0.barcode != nil && $0.barcode == supplement.barcode }
        return VStack(alignment: .leading, spacing: Spacing.lg) {
            HStack(spacing: Spacing.md) {
                Image(systemName: supplement.symbol)
                    .font(AppFont.scaled(20, weight: .semibold, in: min(dynamicTypeSize, .xxxLarge)))
                    .foregroundStyle(AppColor.accentLight)
                    .frame(width: 56, height: 56)
                    .background(Circle().fill(AppColor.accentPrimary.opacity(0.15)))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(supplement.name)
                        .font(AppFont.headline)
                        .foregroundStyle(AppColor.textPrimary)
                    if !supplement.dose.isEmpty {
                        Text(supplement.dose)
                            .font(AppFont.subheadline)
                            .foregroundStyle(AppColor.textSecondary)
                    }
                    if let entry {
                        Label(entry.timing.title, systemImage: entry.timing.symbol)
                            .font(AppFont.caption2)
                            .foregroundStyle(AppColor.textSecondary)
                    }
                }
            }

            if let ingredients = supplement.ingredients, !ingredients.isEmpty {
                ingredientList(ingredients)
            } else {
                Text("The barcode doesn't say the dose. Photograph the label to read it, or add it and type the dose yourself.")
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                photoButtons
            }

            if existing != nil {
                Text("This product is already on your list.")
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textSecondary)
            } else {
                PrimaryCTAButton(title: "Add to my supplements", icon: "plus") {
                    Haptics.success()
                    dataStore.saveSupplement(supplement)
                    dismiss()
                }
            }
        }
    }

    private func ingredientList(_ ingredients: [SupplementIngredient]) -> some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Text("Per serving")
                .font(AppFont.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(AppColor.textSecondary)
            ForEach(Array(ingredients.enumerated()), id: \.offset) { _, ingredient in
                HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
                    Text(ingredient.catalogID.flatMap(SupplementCatalog.entry(id:))?.name.text(locale) ?? ingredient.name)
                        .font(AppFont.subheadline)
                        .foregroundStyle(AppColor.textPrimary)
                    Spacer(minLength: Spacing.sm)
                    if let amount = ingredient.amount {
                        Text("\(amount.formatted(.number.precision(.fractionLength(0...1)))) \(ingredient.unit ?? "")")
                            .font(AppFont.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(AppColor.textSecondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: Spacing.controlCornerRadius)
    }

    // MARK: - Actions

    private func openCamera() async {
        switch await CameraAuthorization.resolve() {
        case .granted: isShowingCamera = true
        case .denied, .restricted: cameraDenied = true
        }
    }

    /// A barcode already on the list opens it for review; otherwise the
    /// product name from Open Food Facts says which supplement it is.
    private func lookUp(_ code: String) {
        barcode = code
        if let known = dataStore.profile.supplements.first(where: { $0.barcode == code }) {
            phase = .review(known)
            return
        }
        phase = .working
        Task {
            let product = try? await OpenFoodFactsService.shared.fetch(barcode: code)
            if let product,
               let supplement = SupplementLabelEngine.supplement(
                   productName: product.name, brand: product.brand, barcode: code, locale: locale
               ) {
                phase = .review(supplement)
            } else {
                phase = .failed(String(localized: "Couldn't tell which supplement that barcode is. Photograph the label instead."))
            }
        }
    }

    private func read(_ image: UIImage) async {
        phase = .working
        do {
            let label = try await SupplementScanService.shared.scan(label: image)
            phase = .review(SupplementLabelEngine.supplement(from: label, barcode: barcode, locale: locale))
        } catch {
            phase = .failed(SupplementScanService.message(for: error))
        }
    }
}
