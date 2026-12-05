import SwiftUI
import PhotosUI

/// 2×2 grid of the most-recent progress photos. Photos are stored
/// strictly on-device under `Documents/ProgressPhotos/` and are never
/// uploaded anywhere — privacy guarantee surfaced in the card copy.
///
/// Each populated tile renders the photo with a heavy blur by default;
/// a tap toggles the blur off so the user can review without the photo
/// being immediately visible from across the room. Long-press surfaces
/// a delete action.
struct ProgressPhotosCard: View {
    @Environment(DataStore.self) private var dataStore

    @State private var pickerItem: PhotosPickerItem?
    /// Photos decoded at tile size, off the main actor. Read from `body`
    /// so a render is a dictionary lookup — the previous code hit the
    /// disk and decoded a full-resolution `UIImage` per slot, per pass.
    @State private var photos: [String: UIImage] = [:]
    @State private var revealedFilename: String?
    @State private var pendingDelete: String?
    @State private var errorText: String?
    /// Photo currently presented in the full-screen viewer. Non-nil
    /// while the sheet is up; nil otherwise. Drives `.sheet(item:)`.
    @State private var viewerSelection: PhotoSelection?
    /// Photo currently anchored in the side-by-side compare sheet.
    @State private var compareSelection: PhotoSelection?

    /// Identifiable wrapper for the sheet bindings. Plain String
    /// would need `String: Identifiable`, which we avoid module-
    /// wide because the same trick would unify two unrelated uses.
    private struct PhotoSelection: Identifiable, Equatable {
        let filename: String
        var id: String { filename }
    }

    private static let slotCount = 4

    /// Photos with a file on this device, oldest first. The synced profile
    /// can name photos taken on another device, whose files never arrive.
    private var localFilenames: [String] {
        ProgressPhotoMetadata.onDevice(dataStore.profile.progressPhotoFilenames, exists: ProgressPhotoStorage.exists)
    }

    /// The training period's day-1 photo, the one compares open against.
    private var startPhoto: String? {
        dataStore.profile.program.flatMap {
            ProgramDayEngine.startPhoto(localFilenames, plan: $0, calendar: .current)
        }
    }

    /// Newest-first slice of the most recent four filenames so the grid
    /// fills top-left → bottom-right with the latest photos.
    private var recentFilenames: [String] {
        Array(localFilenames.suffix(Self.slotCount).reversed())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            header

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: Spacing.sm),
                    GridItem(.flexible(), spacing: Spacing.sm),
                ],
                spacing: Spacing.sm
            ) {
                ForEach(0..<Self.slotCount, id: \.self) { index in
                    photoSlot(filename: recentFilenames.safe(index))
                }
            }
        }
        .task(id: recentFilenames) {
            photos = await ProgressPhotoCache.shared.images(for: recentFilenames, size: .card)
        }
        .padding(Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        .onChange(of: pickerItem) { _, newValue in
            Task { await loadAndPersist(item: newValue) }
        }
        .alert(
            "Delete this photo?",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            presenting: pendingDelete
        ) { filename in
            Button("Delete", role: .destructive) { delete(filename: filename) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Removed from this device. Progress photos are not synced anywhere.")
        }
        .alert(
            "Couldn't save photo",
            isPresented: Binding(
                get: { errorText != nil },
                set: { if !$0 { errorText = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
        .fullScreenCover(item: $viewerSelection) { selection in
            ProgressPhotoViewer(
                filenames: localFilenames,
                initialFilename: selection.filename,
                onCompare: { picked in
                    viewerSelection = nil
                    // Brief delay so the dismiss animation settles
                    // before the compare sheet presents.
                    Task { @MainActor in
                        try? await Task.sleep(for: AppAnimation.sheetDismissDelay)
                        compareSelection = PhotoSelection(filename: picked)
                    }
                },
                onDelete: { filename in
                    viewerSelection = nil
                    // The alert lives on this card, which can't present
                    // it while the viewer cover is still dismissing.
                    Task { @MainActor in
                        try? await Task.sleep(for: AppAnimation.sheetDismissDelay)
                        pendingDelete = filename
                    }
                },
                onClose: { viewerSelection = nil }
            )
        }
        .fullScreenCover(item: $compareSelection) { selection in
            ProgressPhotoCompareView(
                allFilenames: localFilenames,
                primary: selection.filename,
                startPhoto: startPhoto,
                onClose: { compareSelection = nil }
            )
        }
    }

    private var header: some View {
        HStack(spacing: Spacing.sm) {
            Label {
                Text("Progress photos")
                    .font(AppFont.headline)
                    .foregroundStyle(AppColor.textPrimary)
            } icon: {
                Image(systemName: "camera.fill")
                    .foregroundStyle(AppColor.accentPrimary)
            }

            Spacer(minLength: 0)

            if localFilenames.count >= 2 {
                Button {
                    // Default to comparing the newest photo first —
                    // most users open compare to "see my progress
                    // against the earliest photo".
                    if let newest = localFilenames.last {
                        compareSelection = PhotoSelection(filename: newest)
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "rectangle.split.2x1")
                            .font(AppFont.scaled(11, weight: .bold))
                        Text("Compare")
                            .font(AppFont.scaled(11, weight: .semibold))
                    }
                    .foregroundStyle(AppColor.accentInkOnWash)
                    .padding(.horizontal, Spacing.md)
                    .padding(.vertical, 6)
                    .background {
                        Capsule(style: .continuous)
                            .fill(AppColor.accentPrimary.opacity(0.18))
                            .overlay {
                                Capsule(style: .continuous)
                                    .strokeBorder(AppColor.glassBorderActive, lineWidth: 0.5)
                            }
                    }
                    .minimumHitArea()
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Compare progress photos")
            }

            PhotosPicker(
                selection: $pickerItem,
                matching: .images,
                photoLibrary: .shared()
            ) {
                HStack(spacing: 4) {
                    Image(systemName: "plus")
                        .font(AppFont.scaled(11, weight: .bold))
                    Text("Add photo")
                        .font(AppFont.scaled(11, weight: .semibold))
                }
                .foregroundStyle(AppColor.accentInkOnWash)
                .padding(.horizontal, Spacing.md)
                .padding(.vertical, 6)
                .background {
                    Capsule(style: .continuous)
                        .fill(AppColor.accentPrimary.opacity(0.18))
                        .overlay {
                            Capsule(style: .continuous)
                                .strokeBorder(AppColor.glassBorderActive, lineWidth: 0.5)
                        }
                }
                // `.liquidGlass(.capsule)` is intentionally omitted here:
                // PhotosPicker's `label:` closure isn't @MainActor-isolated
                // under Swift 6 strict concurrency, and the MainActor-bound
                // `liquidGlass` modifier can't be applied inside it. The
                // capsule's fill + stroke still read as glass. Same reason
                // the 44pt target is spelled out instead of `minimumHitArea()`.
                .frame(minWidth: Spacing.minimumHitTarget, minHeight: Spacing.minimumHitTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private func photoSlot(filename: String?) -> some View {
        if let filename, let image = photos[filename] {
            populatedSlot(filename: filename, image: image)
        } else {
            emptySlot
        }
    }

    private func populatedSlot(filename: String, image: UIImage) -> some View {
        let isRevealed = revealedFilename == filename
        return Button {
            // Two-phase tap: first tap unblurs (privacy-by-default),
            // second tap on an unblurred photo opens the full-screen
            // viewer. Long-press still surfaces delete + "open in viewer"
            // via the context menu.
            if isRevealed {
                viewerSelection = PhotoSelection(filename: filename)
            } else {
                AppAnimation.with(AppAnimation.springSnappy) {
                    revealedFilename = filename
                }
            }
            Haptics.impact(.light)
        } label: {
            Image(uiImage: image)
                .resizable()
                .accessibilityIgnoresInvertColors()
                .scaledToFill()
                .blur(radius: isRevealed ? 0 : 18)
                .overlay(alignment: .topTrailing) {
                    if !isRevealed {
                        Image(systemName: "eye.slash.fill")
                            .font(AppFont.scaled(11, weight: .bold))
                            .foregroundStyle(AppColor.onAccent.opacity(0.7))
                            .padding(6)
                    }
                }
                .frame(maxWidth: .infinity)
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: Spacing.smallCornerRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Spacing.smallCornerRadius, style: .continuous)
                        .strokeBorder(AppColor.glassBorder, lineWidth: 0.5)
                }
                .contentShape(Rectangle())
        }
        // A real Button, so Full Keyboard Access and Switch Control can
        // reach it and it presses like every other tile. The label changes
        // between the two phases so a screen-reader user knows whether
        // they're about to reveal or open.
        .buttonStyle(ScalePressStyle())
        .accessibilityLabel(isRevealed
            ? Text("Open progress photo from \(ProgressPhotoMetadata.displayDate(forFilename: filename))")
            : Text("Show progress photo from \(ProgressPhotoMetadata.displayDate(forFilename: filename))"))
        .contextMenu {
            Button {
                viewerSelection = PhotoSelection(filename: filename)
            } label: {
                Label("Open viewer", systemImage: "rectangle.expand.vertical")
            }
            if localFilenames.count >= 2 {
                Button {
                    compareSelection = PhotoSelection(filename: filename)
                } label: {
                    Label("Compare", systemImage: "rectangle.split.2x1")
                }
            }
            Button(role: .destructive) {
                pendingDelete = filename
            } label: {
                Label("Delete photo", systemImage: "trash")
            }
        }
    }

    private var emptySlot: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Spacing.smallCornerRadius, style: .continuous)
                .fill(AppColor.surfaceElevated)
                .overlay {
                    RoundedRectangle(cornerRadius: Spacing.smallCornerRadius, style: .continuous)
                        .strokeBorder(AppColor.glassBorder, lineWidth: 0.5)
                }

            Image(systemName: "photo")
                .font(AppFont.scaled(20, weight: .light))
                .foregroundStyle(AppColor.textTertiary.opacity(0.6))
        }
        .aspectRatio(1, contentMode: .fit)
    }

    // MARK: - Picker → disk

    @MainActor
    private func loadAndPersist(item: PhotosPickerItem?) async {
        defer { pickerItem = nil }
        guard let item else { return }
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                errorText = String(localized: "Couldn't read that photo. Try a different one.")
                return
            }
            // Decode, downscale and encode happen off the main actor —
            // a 48 MP pick used to do all three here, mid-gesture.
            // Dated by the photo's own capture time, so a shot imported
            // weeks later still lands on the day it was taken.
            let takenAt = PhotoCaptureDate.captureDate(fromImageData: data) ?? Date()
            let filename = try await ProgressPhotoStorage.save(imageData: data, takenAt: takenAt)
            dataStore.addProgressPhotoFilename(filename)
            Haptics.success()
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription
                ?? String(localized: "Couldn't save the photo. Try again.")
            Haptics.error()
        }
    }

    private func delete(filename: String) {
        ProgressPhotoStorage.delete(filename: filename)
        dataStore.removeProgressPhotoFilename(filename)
        if revealedFilename == filename { revealedFilename = nil }
        Haptics.impact(.medium)
    }
}

private extension Array where Element == String {
    func safe(_ index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
