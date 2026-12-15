import SwiftUI

struct AboutSection: View {
    @State private var showDisclaimer = false

    /// Read the marketing version + build straight from the bundle so
    /// the About card never drifts from what TestFlight / the App
    /// Store actually shipped. These were hardcoded to "1.0.0" / "1",
    /// which would silently lie the moment the build number bumped.
    private static var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
    }

    private static var buildNumber: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—"
    }

    private static let privacyURL = URL.staticHTTPS("https://wrexist.github.io/Atlas/privacy.html")
    private static let logoSize: CGFloat = 56

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.md) {
                // Rows carry their own 44pt height; tighter spacing keeps
                // the card's density.
                VStack(spacing: Spacing.xs) {
                    AboutRow(title: "Version", value: "\(Self.appVersion) (\(Self.buildNumber))")
                    Divider().overlay(AppColor.glassBorder)
                    NavigationLink {
                        PrivacySummaryView()
                    } label: {
                        HStack {
                            Text("Privacy at a glance")
                                .font(AppFont.subheadline)
                                .foregroundStyle(AppColor.textPrimary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(AppFont.scaled(11, weight: .semibold))
                                .foregroundStyle(AppColor.textTertiary)
                                .accessibilityHidden(true)
                        }
                        .aboutRowHitTarget()
                    }
                    .buttonStyle(.plain)
                    Divider().overlay(AppColor.glassBorder)
                    Button { showDisclaimer = true } label: {
                        HStack {
                            Text("Medical disclaimer")
                                .font(AppFont.subheadline)
                                .foregroundStyle(AppColor.textPrimary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(AppFont.scaled(11, weight: .semibold))
                                .foregroundStyle(AppColor.textTertiary)
                                .accessibilityHidden(true)
                        }
                        .aboutRowHitTarget()
                    }
                    .buttonStyle(.plain)
                    Divider().overlay(AppColor.glassBorder)
                    AboutLinkRow(title: "Privacy Policy", destination: Self.privacyURL)
                    // Developer surfaces stay out of customer builds, and
                    // out of debug ones until there's a report to open.
                    #if DEBUG
                    if !DiagnosticsService.shared.records.isEmpty {
                        Divider().overlay(AppColor.glassBorder)
                        DiagnosticsRow()
                    }
                    #endif
                }

                HStack {
                    Spacer()
                    VStack(spacing: Spacing.xs) {
                        // The app icon itself, the way iOS shows it: inside
                        // a small emblem its dark glass mark all but vanished
                        // on a dark card. The rim keeps the dark square's
                        // edge visible in dark mode.
                        Image("AtlasLogo")
                            .resizable()
                            .scaledToFill()
                            .frame(width: Self.logoSize, height: Self.logoSize)
                            .clipShape(RoundedRectangle(cornerRadius: Spacing.smallCornerRadius, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: Spacing.smallCornerRadius, style: .continuous)
                                    .strokeBorder(AppColor.glassBorder, lineWidth: 0.5)
                            }
                            .accessibilityHidden(true)

                        Text("Winday")
                            .font(AppFont.footnote)
                            .fontWeight(.semibold)
                            .foregroundStyle(AppColor.textSecondary)
                    }
                    Spacer()
                }
                .padding(.top, Spacing.sm)
            }
        }
        .sheet(isPresented: $showDisclaimer) {
            MedicalDisclaimerSheet()
                .liquidGlassPresentation()
        }
    }
}

struct MedicalDisclaimerSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    Image(systemName: "stethoscope")
                        .font(AppFont.scaled(40, relativeTo: .largeTitle))
                        .foregroundStyle(AppColor.accentPrimary)
                        .frame(maxWidth: .infinity, alignment: .center)

                    Text(PeptideDatabase.disclaimer)
                        .font(AppFont.body)
                        .foregroundStyle(AppColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)

                    Text("Winday is a tracking and educational tool. It is not a medical device, and it does not provide medical advice, diagnosis, or treatment.")
                        .font(AppFont.subheadline)
                        .foregroundStyle(AppColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(Spacing.screenPadding)
            }
            .background(AppColor.background)
            .navigationTitle("Medical disclaimer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

private struct AboutLinkRow: View {
    let title: LocalizedStringKey
    let destination: URL

    var body: some View {
        Link(destination: destination) {
            HStack {
                Text(title)
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textPrimary)
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(AppFont.scaled(11, weight: .semibold))
                    .foregroundStyle(AppColor.textTertiary)
                    .accessibilityHidden(true)
            }
            .aboutRowHitTarget()
        }
        .buttonStyle(.plain)
    }
}

private struct AboutRow: View {
    let title: LocalizedStringKey
    let value: String

    var body: some View {
        HStack {
            Text(title)
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textPrimary)
            Spacer()
            Text(value)
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textSecondary)
        }
        .frame(minHeight: Spacing.minimumHitTarget)
    }
}

private extension View {
    /// A full-width 44pt tap target: the bare text line was about 20pt
    /// and only the glyphs themselves were hittable.
    func aboutRowHitTarget() -> some View {
        frame(minHeight: Spacing.minimumHitTarget).contentShape(Rectangle())
    }
}

#Preview {
    ZStack {
        AppColor.background.ignoresSafeArea()
        AboutSection()
            .padding(Spacing.screenPadding)
    }
    .preferredColorScheme(.dark)
}
