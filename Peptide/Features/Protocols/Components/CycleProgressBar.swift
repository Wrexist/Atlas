import SwiftUI

struct CycleProgressBar: View {
    let protocol_: PeptideProtocol

    var body: some View {
        VStack(spacing: Spacing.xs) {
            GlassProgressBar(progress: protocol_.cycleProgress)

            HStack {
                Text(protocol_.currentCycleStartDay.formatted(.dateTime.month(.abbreviated).day()))
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textTertiary)

                Spacer()

                Text("\(Int(protocol_.cycleProgress * 100))%")
                    .font(AppFont.caption2)
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(AppColor.accentPrimary)

                Spacer()

                Text(protocol_.currentCycleLastDay.formatted(.dateTime.month(.abbreviated).day()))
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textTertiary)
            }
        }
        .appAnimation(AppAnimation.springSnappy, value: protocol_.cycleProgress)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Cycle progress")
        .accessibilityValue(accessibilityValue)
    }

    private var accessibilityValue: String {
        let start = protocol_.currentCycleStartDay.formatted(.dateTime.month(.wide).day())
        let end = protocol_.currentCycleLastDay.formatted(.dateTime.month(.wide).day())
        return String(localized: "\(Int(protocol_.cycleProgress * 100)) percent, \(start) to \(end)")
    }
}
