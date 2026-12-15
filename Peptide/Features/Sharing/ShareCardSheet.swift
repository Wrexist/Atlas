import SwiftUI
import UIKit

/// Hosts a scaled-down preview of the rendered cycle card, lets the user
/// flip the "include health data" toggle (off by default per the spec's
/// privacy guarantees), and pushes the final PNG through the iOS share
/// sheet. Reuses the `ShareSheet` representable already defined in
/// `Peptide/Features/Profile/Components/ExportSection.swift`.
struct ShareCardSheet: View {
    enum Subject {
        /// Per-protocol share — invoked from the Protocols tab card row
        /// and the protocol detail screen.
        case singleProtocol(PeptideProtocol)
        /// Stack-wide share — invoked from the Profile tab "Share my
        /// cycle card" button. Builds the model from every active
        /// protocol in the data store.
        case fullStack
    }

    let subject: Subject

    @Environment(\.dismiss) private var dismiss
    @Environment(DataStore.self) private var dataStore
    @Environment(\.displayScale) private var displayScale

    @State private var includeHealth = false
    /// When true, the rendered card uses "Compound A / B / C…" in
    /// place of real peptide names and abbreviations. Default false
    /// — the user opts INTO masking. Adds a real-privacy lever the
    /// audit (Sharing P1.8) flagged as missing.
    @State private var maskCompoundNames = false
    @State private var healthSummary: CycleCardModel.HealthSummary?
    @State private var isLoadingHealth = false
    @State private var renderedURL: URL?
    @State private var showShareSheet = false
    @State private var isRendering = false
    @State private var errorMessage: String?
    @State private var previewImage: UIImage?
    @State private var previewToken: UUID = UUID()
    @State private var previewRenderFailed = false
    /// Opens on the format the user last shared in.
    @State private var format: ShareFormat = ShareFormatMemory.load(
        ShareFormatMemory.cycleCardKey,
        default: .story
    )

    /// The preview fits each format inside the same box: a story is as
    /// tall as it always was, square and landscape use the width instead.
    /// `ImageRenderer` handles the actual pixel size.
    private static let previewBox = CGSize(width: 320, height: 426)

    private var previewSize: CGSize {
        let aspect = format.pixelSize.width / format.pixelSize.height
        let width = min(Self.previewBox.width, Self.previewBox.height * aspect)
        return CGSize(width: width, height: width / aspect)
    }

    @MainActor
    private var baseModel: CycleCardModel {
        switch subject {
        case .singleProtocol(let proto):
            return CycleCardModel.forProtocol(proto, in: dataStore)
        case .fullStack:
            return CycleCardModel.forStack(in: dataStore)
        }
    }

    @MainActor
    private var modelForRender: CycleCardModel {
        var m = baseModel
        // An empty summary would draw a bare "Health signals" heading.
        if includeHealth, let healthSummary, !healthSummary.isEmpty {
            m.healthSummary = healthSummary
        }
        return m
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Spacing.xl) {
                    // The format's description sits with the picker it
                    // describes, not below the privacy switches.
                    VStack(spacing: Spacing.sm) {
                        ShareFormatPicker(options: ShareFormat.allCases, selection: $format)
                            .disabled(isRendering)
                            .padding(.horizontal, Spacing.screenPadding)
                        pitch
                    }
                    preview
                    privacyToggle
                }
                .padding(.vertical, Spacing.xl)
            }
            // The one action this sheet exists for stays in reach under the
            // thumb instead of below a 426pt preview and the toggles.
            .pinnedFooter {
                GlassButton(
                    title: isRendering ? "Preparing…" : "Share card",
                    icon: "square.and.arrow.up",
                    style: .primary,
                    isFullWidth: true
                ) {
                    renderAndShare()
                }
                // Until HealthKit answers, a render would drop the
                // health row the toggle says is included.
                .disabled(isRendering || isLoadingHealth)
                .padding(.horizontal, Spacing.screenPadding)
                .padding(.top, Spacing.lg)
                .padding(.bottom, Spacing.sm)
            }
            .background(AppColor.background)
            .navigationTitle("Share")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .sheet(isPresented: $showShareSheet) {
                if let renderedURL {
                    // Neutral caption: "peptide protocol" contradicted the
                    // "Hide compound names" choice the image itself honours.
                    ShareSheet(activityItems: [
                        renderedURL,
                        String(localized: "Tracking my progress with Winday"),
                    ])
                }
            }
            .alert("Couldn't share", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK") { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
            .onChange(of: includeHealth) { _, newValue in
                if newValue && healthSummary == nil {
                    Task { await loadHealthSummary() }
                }
                refreshPreview()
            }
            .onChange(of: maskCompoundNames) { _, _ in refreshPreview() }
            .onChange(of: format) { _, newValue in
                ShareFormatMemory.save(newValue, ShareFormatMemory.cycleCardKey)
                refreshPreview()
            }
            .onChange(of: healthSummary) { _, _ in refreshPreview() }
            .task { refreshPreview() }
        }
    }

    // MARK: - Preview

    private var preview: some View {
        ZStack {
            if let previewImage {
                // Re-identified per render so an option toggle cross-fades
                // to the new card instead of hard-swapping the pixels.
                Image(uiImage: previewImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .id(previewImage)
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
                    // The pixels carry none of the card's text; read what
                    // it says so the mask and health toggles can be checked.
                    .accessibilityLabel(Text(modelForRender.spokenSummary(maskCompoundNames: maskCompoundNames)))
            } else if previewRenderFailed {
                AppColor.surfaceSecondary
                VStack(spacing: Spacing.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(AppColor.textTertiary)
                        .accessibilityHidden(true)
                    Text("Couldn't render the card. Adjust an option to retry.")
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textTertiary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, Spacing.md)
                }
            } else {
                // The skeleton is the card's own silhouette, so the wait
                // reads as "your card is coming", not a stalled spinner.
                RoundedRectangle(cornerRadius: Spacing.cardCornerRadius, style: .continuous)
                    .fill(AppColor.surfaceSecondary)
                    .shimmer()
                    .accessibilityLabel("Rendering share card")
            }
        }
        .appAnimation(AppAnimation.fadeIn, value: previewImage)
        .frame(width: previewSize.width, height: previewSize.height)
        .appAnimation(AppAnimation.springSnappy, value: format)
        .clipShape(RoundedRectangle(cornerRadius: Spacing.cardCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Spacing.cardCornerRadius, style: .continuous)
                .strokeBorder(AppColor.glassBorder, lineWidth: 0.5)
        )
        .appShadow(AppShadow.glassDeep)
    }

    /// Re-renders the preview off the main runloop tick. Coalesces rapid
    /// toggles (privacy switch + async health summary arrival) by tagging
    /// each request with a fresh token and discarding stale results.
    private func refreshPreview() {
        let token = UUID()
        previewToken = token
        Task { @MainActor in
            // Yield so the SwiftUI state change driving this refresh has
            // flushed before the (synchronous) ImageRenderer captures.
            await Task.yield()
            guard previewToken == token else { return }
            do {
                // Render only the pixels the preview frame shows, not the
                // full-size export, so each toggle stays cheap.
                let image = try ShareCardRenderer.renderImage(
                    for: modelForRender,
                    format: format,
                    maskCompoundNames: maskCompoundNames,
                    scale: previewSize.width * displayScale / format.pixelSize.width
                )
                guard previewToken == token else { return }
                previewImage = image
                previewRenderFailed = false
            } catch {
                // Surface the failure instead of an infinite "Rendering…"
                // spinner — a stuck spinner reads as a hang.
                AppLog.export.error("Share card render failed: \(error.localizedDescription, privacy: .public)")
                guard previewToken == token else { return }
                previewImage = nil
                previewRenderFailed = true
            }
        }
    }

    // MARK: - Privacy toggle

    private var privacyToggle: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Toggle(isOn: $includeHealth) {
                HStack(spacing: Spacing.sm) {
                    Image(systemName: "heart.text.square.fill")
                        .foregroundStyle(AppColor.accentLight)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Include health signals")
                            .font(AppFont.headline)
                            .foregroundStyle(AppColor.textPrimary)
                        // When HealthKit isn't connected only the weight
                        // delta lands on the card; sleep + HRV require
                        // HealthKit. Call that out inline so the toggle
                        // copy doesn't promise data we can't render.
                        Text(dataStore.profile.healthConnected
                             ? "Adds weight delta, sleep, and HRV to the card."
                             : "Adds weight delta only. Connect Apple Health to include sleep + HRV.")
                            .font(AppFont.caption2)
                            .foregroundStyle(AppColor.textSecondary)
                    }
                }
            }
            .toggleStyle(.switch)
            .tint(AppColor.accentPrimary)

            if isLoadingHealth {
                HStack(spacing: Spacing.xs) {
                    ProgressView().controlSize(.mini)
                    Text("Loading health data…")
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textTertiary)
                }
            } else if includeHealth, healthSummary?.isEmpty == true {
                Text("No health data to add yet")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textTertiary)
            }

            Divider().overlay(AppColor.glassBorder)

            Toggle(isOn: $maskCompoundNames) {
                HStack(spacing: Spacing.sm) {
                    Image(systemName: "eye.slash.fill")
                        .foregroundStyle(AppColor.accentLight)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Hide compound names")
                            .font(AppFont.headline)
                            .foregroundStyle(AppColor.textPrimary)
                        Text("Renders the protocol as Compound A · B · C.")
                            .font(AppFont.caption2)
                            .foregroundStyle(AppColor.textSecondary)
                    }
                }
            }
            .toggleStyle(.switch)
            .tint(AppColor.accentPrimary)

            HStack(spacing: Spacing.xs) {
                Image(systemName: "lock.fill")
                    .font(AppFont.scaled(11, weight: .semibold))
                Text("Both off by default. Injection sites are never shared.")
                    .font(AppFont.caption2)
            }
            .foregroundStyle(AppColor.textTertiary)

        }
        .padding(Spacing.md)
        .background {
            RoundedRectangle(cornerRadius: Spacing.cardCornerRadius, style: .continuous)
                .fill(AppColor.surfaceSecondary.opacity(0.6))
                .overlay {
                    RoundedRectangle(cornerRadius: Spacing.cardCornerRadius, style: .continuous)
                        .strokeBorder(AppColor.glassBorder, lineWidth: 0.5)
                }
        }
        .padding(.horizontal, Spacing.screenPadding)
    }

    private var pitch: some View {
        VStack(spacing: Spacing.xs) {
            Text(format.detail)
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textSecondary)
            Text("Brand watermark and QR are baked into the image.")
                .font(AppFont.caption2)
                .foregroundStyle(AppColor.textTertiary)
        }
    }

    // MARK: - Health data

    /// Pulls the spec'd metrics from `HealthKitService` plus the local
    /// weight history. Only runs when the user has flipped the toggle on,
    /// which itself implies they granted Apple Health permission earlier
    /// in onboarding (or via Profile). Failures degrade gracefully —
    /// missing fields render as nil and the corresponding card is hidden.
    @MainActor
    private func loadHealthSummary() async {
        guard dataStore.profile.healthConnected else {
            healthSummary = CycleCardModel.HealthSummary(
                weightDeltaKg: weightDeltaSinceCycleStart(),
                avgSleepHours: nil,
                hrvTrendDescription: nil,
                weightUnit: dataStore.profile.bodyMetrics.unit
            )
            return
        }
        isLoadingHealth = true
        defer { isLoadingHealth = false }

        async let sleep = HealthKitService.shared.averageSleepHours(days: 7)
        async let hrv = HealthKitService.shared.averageHRV(days: 7)

        let sleepHours = await sleep
        let hrvAvg = await hrv

        healthSummary = CycleCardModel.HealthSummary(
            weightDeltaKg: weightDeltaSinceCycleStart(),
            avgSleepHours: sleepHours,
            hrvTrendDescription: hrvAvg.map { String(localized: "\(Int($0.rounded())) ms avg") },
            weightUnit: dataStore.profile.bodyMetrics.unit
        )
    }

    /// Difference between the most recent weight entry and the entry
    /// closest to the cycle's start date. Returns nil when the user has
    /// fewer than two entries — a single point is a "no trend" signal.
    private func weightDeltaSinceCycleStart() -> Double? {
        // Use the deduped history so a CloudKit-synced double-log on
        // the same calendar day doesn't skew the cycle delta.
        let history = dataStore.dedupedWeightHistory
        guard let last = history.last else { return nil }
        let cycleStart = baseModel.activeSinceDate
        let baseline = history
            .filter { $0.date <= cycleStart }
            .last
            ?? history.first
        guard let baseline, baseline.id != last.id else { return nil }
        return last.kg - baseline.kg
    }

    // MARK: - Render + share

    private func renderAndShare() {
        guard !isRendering else { return }
        isRendering = true
        // Render on the next runloop tick so the spinner state actually flushes
        // before the (synchronous) ImageRenderer pass kicks in.
        Task { @MainActor in
            await Task.yield()
            defer { isRendering = false }
            do {
                let url = try ShareCardRenderer.renderPNG(
                    for: modelForRender,
                    format: format,
                    maskCompoundNames: maskCompoundNames
                )
                renderedURL = url
                Haptics.impact(.medium)
                showShareSheet = true
            } catch {
                Haptics.error()
                errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }
}
