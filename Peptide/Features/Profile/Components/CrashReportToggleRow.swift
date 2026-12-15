import SwiftUI

/// Settings switch for sending crash reports. On by default; read by
/// `CrashReportUploader` whenever MetricKit delivers a diagnostic.
struct CrashReportToggleRow: View {
    @AppStorage(CrashReportUploader.enabledKey) private var isEnabled = true

    var body: some View {
        SettingsToggleRow(
            icon: "ladybug.fill",
            title: "Share crash reports",
            subtitle: "Crash details only — never health data",
            isOn: $isEnabled
        )
    }
}
