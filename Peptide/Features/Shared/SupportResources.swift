import SwiftUI

/// Where to turn when mood has been low: 1177 for advice, Mind's line to
/// talk, and 112 when it's acute. The same three on Today's card and in
/// Profile's "Need support?" sheet.
struct SupportResources: View {
    @Environment(\.openURL) private var openURL

    private static let healthAdvice = URL(string: "tel:1177")
    private static let mindLine = URL(string: "tel:90101")
    private static let emergency = URL(string: "tel:112")

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            GlassButton(title: "Call 1177", icon: "phone.fill", style: .secondary, isFullWidth: true) {
                call(Self.healthAdvice)
            }
            GlassButton(title: "Mind Självmordslinjen 90101", icon: "phone.fill", style: .secondary, isFullWidth: true) {
                call(Self.mindLine)
            }
            Text("If it's acute, call 112.")
                .font(AppFont.footnote)
                .foregroundStyle(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            GlassButton(title: "Call 112", icon: "phone.fill", style: .secondary, isFullWidth: true) {
                call(Self.emergency)
            }
        }
    }

    private func call(_ url: URL?) {
        guard let url else { return }
        openURL(url)
    }
}

/// Profile's "Need support?": the same resources, always one tap away.
struct SupportResourcesSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    Text("It helps to talk to someone: 1177 or someone you trust.")
                        .font(AppFont.body)
                        .foregroundStyle(AppColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    SupportResources()
                }
                .padding(Spacing.screenPadding)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("support-resources")
            }
            .background(AppColor.background)
            .navigationTitle("Need support?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
