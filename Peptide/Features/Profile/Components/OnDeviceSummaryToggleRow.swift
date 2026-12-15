import SwiftUI

/// Settings switch for on-device AI summaries. Only rendered when this
/// device can run Apple's on-device model — elsewhere there is nothing to
/// turn on, and the deterministic copy is all anyone sees. Carries its
/// own divider above, so an unsupported device leaves no stray rule.
struct OnDeviceSummaryToggleRow: View {
    @State private var service = OnDeviceSummaryService.shared

    var body: some View {
        if service.isSupported {
            Divider().overlay(AppColor.glassBorder)
            SettingsToggleRow(
                icon: "sparkles",
                title: "On-device AI summaries",
                subtitle: "Written on this device — nothing is sent",
                isOn: Binding(get: { service.isEnabled }, set: { service.setEnabled($0) })
            )
        }
    }
}
