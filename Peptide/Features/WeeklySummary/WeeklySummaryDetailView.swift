import SwiftUI

/// Full-screen detail for a single weekly summary. Pushed from
/// the Today hero card and the Insights archive. Shows the
/// complete AI text (or offline fallback), every stat the engine
/// computed, and a refresh affordance so the user can retry if
/// the network was down when the original ran.
///
/// Pure of mutation — reads the summary the caller passed in.
/// Refresh hands the request back to `WeeklySummaryService` via
/// the `onRefresh` closure, which performs the mutation against
/// `dataStore.profile` and re-routes the new summary back into
/// the view's `summary` binding, returning the regenerated summary's
/// kind (nil when the week no longer has enough to build one, since an
/// unreachable proxy still returns the offline kind). Nil hides refresh — the service
/// only regenerates the current week, so an older recap can't be
/// refreshed in place.
struct WeeklySummaryDetailView: View {
    @Binding var summary: WeeklySummary
    let onRefresh: (() async -> WeeklySummary.Kind?)?
    /// This week's check-in, under the recap. Nil for an older week.
    var checkIn: WeeklyCheckIn?
    var unit: MeasurementUnit = .metric
    /// Without AI data sharing the recap is built on device by design, so
    /// there is nothing to retry and no connection to blame.
    var aiSharingEnabled = AIDataConsent.isGranted
    @State private var isRefreshing = false
    @State private var refreshNotice: RefreshNotice?
    /// The week's biggest energy drains, read once from on-device history.
    @State private var energyFact: WeeklyBodyEngine.Fact?

    /// What a refresh that didn't bring an AI recap says, under the title.
    private enum RefreshNotice {
        case offline
        case notEnoughData
    }

    private var accent: Color {
        AppColor.recap
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                hero
                if let refreshNotice {
                    notice(refreshNotice)
                }
                statsGrid
                bodyText
                let bodyFacts = (summary.bodyFacts ?? []) + [energyFact].compactMap { $0 }
                if !bodyFacts.isEmpty {
                    WeeklyBodySection(facts: bodyFacts)
                }
                metadataRow
                if let checkIn {
                    WeeklyCheckInCard(checkIn: checkIn, unit: unit)
                }
            }
            .padding(Spacing.screenPadding)
            .padding(.bottom, Spacing.xxxxl)
        }
        .background(AppColor.background)
        .navigationTitle("Weekly recap")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: summary.weekStart) {
            energyFact = WeeklyBodySection.energyFact(weekStart: summary.weekStart)
        }
        .appAnimation(AppAnimation.springSnappy, value: refreshNotice)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: shareText) {
                    Image(systemName: "square.and.arrow.up")
                        .font(AppFont.scaled(16, weight: .semibold))
                }
                .accessibilityLabel("Share recap")
            }
            if let onRefresh, aiSharingEnabled {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { @MainActor in
                            isRefreshing = true
                            let kind = await onRefresh()
                            isRefreshing = false
                            switch kind {
                            case .ai:
                                refreshNotice = nil
                                Haptics.success()
                            case .offline:
                                refreshNotice = .offline
                                Haptics.warning()
                            case nil:
                                refreshNotice = .notEnoughData
                                Haptics.warning()
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(AppFont.scaled(16, weight: .semibold))
                            .symbolEffect(.rotate, options: .repeating, isActive: isRefreshing)
                    }
                    .disabled(isRefreshing)
                    .accessibilityLabel(isRefreshing ? "Refreshing summary" : "Refresh summary")
                }
            }
        }
    }

    // MARK: - Hero

    private var hero: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack(spacing: Spacing.md) {
                ZStack {
                    Circle()
                        .fill(accent)
                        .frame(width: 64, height: 64)
                    Image(systemName: "chart.bar.doc.horizontal.fill")
                        .font(AppFont.scaled(26, weight: .medium, in: .large))
                        .foregroundStyle(AppColor.onAccent)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Weekly recap")
                        .font(AppFont.scaled(11, weight: .semibold))
                        .tracking(1.2)
                        .textCase(.uppercase)
                        .foregroundStyle(accent)
                    Text(weekTitle(for: summary.weekStart))
                        .font(AppFont.scaled(24, weight: .medium, relativeTo: .title2))
                        .foregroundStyle(AppColor.textPrimary)
                }
                Spacer(minLength: 0)
            }
        }
    }

    /// Right under the title, where the eye is after tapping refresh —
    /// not only in the footer at the bottom of the page.
    private func notice(_ notice: RefreshNotice) -> some View {
        Group {
            switch notice {
            case .offline:
                Label("Couldn't reach Winday — showing the offline summary", systemImage: "wifi.slash")
            case .notEnoughData:
                Label("Not enough logged this week to refresh the recap", systemImage: "info.circle")
            }
        }
        .font(AppFont.caption2.weight(.semibold))
        .foregroundStyle(AppColor.warning)
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    /// The week's title and the recap itself, for the share sheet.
    private var shareText: String {
        "\(weekTitle(for: summary.weekStart))\n\n\(summary.text)"
    }

    // MARK: - Stats grid

    private var statsGrid: some View {
        LazyVGrid(
            columns: [
                GridItem(.flexible(), spacing: Spacing.sm),
                GridItem(.flexible(), spacing: Spacing.sm),
            ],
            spacing: Spacing.sm
        ) {
            // A week with no scheduled doses has nothing to adhere to, and
            // no dose streak — "0 days" would read as failure. Figures stay
            // in neutral ink; only the HRV delta's sign earns a colour.
            if summary.keyStats.dosesTotal > 0 {
                StatTile(
                    label: "Adherence",
                    value: summary.keyStats.compliancePct.formatted(.percent.precision(.fractionLength(0))),
                    footnote: String(localized: "\(summary.keyStats.dosesCompleted) of \(summary.keyStats.dosesTotal) doses"),
                    size: .large
                )
            }
            if summary.keyStats.dosesTotal > 0, summary.keyStats.currentStreak > 0 {
                StatTile(
                    label: "Dose streak",
                    value: "\(summary.keyStats.currentStreak)",
                    footnote: summary.keyStats.currentStreak == 1 ? String(localized: "day") : String(localized: "days"),
                    size: .large
                )
            }
            if let composite = summary.keyStats.avgCheckInScore {
                StatTile(
                    label: "Check-in",
                    value: composite.formatted(.number.precision(.fractionLength(1))),
                    footnote: String(localized: "of 5.0"),
                    size: .large
                )
            }
            if let calories = summary.keyStats.avgCalories {
                StatTile(
                    label: "Avg kcal",
                    value: calories.formatted(),
                    footnote: String(localized: "per day"),
                    size: .large
                )
            }
            if let delta = summary.keyStats.hrvDelta {
                let prefix = delta > 0 ? "+" : ""
                StatTile(
                    label: "HRV change",
                    value: "\(prefix)\(delta)",
                    tint: delta >= 0
                        ? AppColor.positive
                        : AppColor.negative,
                    footnote: String(localized: "ms vs prior week"),
                    size: .large,
                    accessibilityLabel: WeeklySummary.hrvChangeAccessibilityLabel(delta)
                )
            }
        }
    }

    // MARK: - Body

    private var bodyText: some View {
        GlassCard {
            Text(summary.text)
                .font(AppFont.scaled(16))
                .foregroundStyle(AppColor.textPrimary)
                .lineSpacing(5)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Metadata footer

    private var metadataRow: some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: metadataSymbol)
                .font(AppFont.scaled(11, weight: .semibold))
                .foregroundStyle(AppColor.textTertiary)
            Text(metadataText)
                .font(AppFont.scaled(11))
                .foregroundStyle(AppColor.textTertiary)
            Spacer(minLength: 0)
        }
    }

    private var metadataSymbol: String {
        if summary.kind == .ai { return "sparkles" }
        return aiSharingEnabled ? "wifi.slash" : "iphone"
    }

    private var metadataText: String {
        let generated = summary.generatedAt.formatted(date: .abbreviated, time: .shortened)
        return "\(kindLabel) · \(generated)"
    }

    private var kindLabel: String {
        if summary.kind == .ai {
            return String(localized: "Personalized by AI")
        }
        if !aiSharingEnabled {
            return String(localized: "On-device summary (AI data sharing is off)")
        }
        // The notice under the title already says the refresh failed.
        return onRefresh == nil || refreshNotice != nil
            ? String(localized: "Offline summary")
            : String(localized: "Offline summary — try refreshing")
    }

    // MARK: - Date helper

    private func weekTitle(for isoWeekStart: String) -> String {
        WeeklySummary.weekTitle(for: isoWeekStart) ?? String(localized: "Weekly recap")
    }
}
