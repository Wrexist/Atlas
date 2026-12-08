import SwiftUI

/// A fridge row that swipes like Mail: right to mark it used, left to
/// throw it out. Past the threshold the action's colour fills in with a
/// tick of haptics, and letting go does it; short of it the row springs
/// back. Only mostly-horizontal drags count, so the page still scrolls.
/// VoiceOver and Switch Control get the same two as named actions.
struct FridgeSwipeRow<Content: View, Accessory: View>: View {
    let useTitle: LocalizedStringKey
    let onTap: () -> Void
    let onUse: () -> Void
    let onThrowOut: () -> Void
    /// The row's body; tapping it opens the item.
    @ViewBuilder let content: () -> Content
    /// A button at the row's end, kept out of the body's button so the two
    /// taps never nest.
    @ViewBuilder let accessory: () -> Accessory

    @State private var offset: CGFloat = 0
    /// A drag ends with a touch-up the row's button also sees; a tap that
    /// close behind a swipe is the swipe's, not an open.
    @State private var lastSwipeAt = Date.distantPast

    static var threshold: CGFloat { 84 }
    private static var limit: CGFloat { 132 }

    var body: some View {
        ZStack {
            reveal(edge: .leading)
            reveal(edge: .trailing)
            HStack(spacing: Spacing.md) {
                Button {
                    guard Date().timeIntervalSince(lastSwipeAt) > 0.35 else { return }
                    onTap()
                } label: {
                    content().contentShape(Rectangle())
                }
                .buttonStyle(ScalePressStyle(pressedScale: 0.98))
                accessory()
            }
            .offset(x: offset)
        }
        .simultaneousGesture(swipe)
        .accessibilityActions {
            Button(action: onUse) { Text(useTitle) }
            Button(action: onThrowOut) { Text("Throw out") }
        }
    }

    /// The action behind the row, as wide as the row has moved.
    @ViewBuilder
    private func reveal(edge: HorizontalEdge) -> some View {
        let width = edge == .leading ? max(0, offset) : max(0, -offset)
        let armed = width >= Self.threshold
        let tint = edge == .leading ? AppColor.accentFill : AppColor.destructive
        HStack {
            if edge == .trailing { Spacer(minLength: 0) }
            ZStack {
                RoundedRectangle(cornerRadius: Spacing.smallCornerRadius, style: .continuous)
                    .fill(armed ? tint : tint.opacity(0.18))
                Image(systemName: edge == .leading ? "fork.knife" : "trash.fill")
                    .font(AppFont.scaled(16, weight: .semibold))
                    .foregroundStyle(armed ? AppColor.onAccent : tint)
                    .scaleEffect(armed ? 1.1 : 0.9)
            }
            .frame(width: width)
            .padding(.vertical, Spacing.xs)
            if edge == .leading { Spacer(minLength: 0) }
        }
        .opacity(width > 0 ? 1 : 0)
        .appAnimation(AppAnimation.quick, value: armed)
        .accessibilityHidden(true)
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 20)
            .onChanged { value in
                let dx = value.translation.width
                guard offset != 0 || abs(dx) > abs(value.translation.height) * 1.5 else { return }
                let resisted = abs(dx) > Self.limit ? (Self.limit + (abs(dx) - Self.limit) * 0.2) * (dx < 0 ? -1 : 1) : dx
                if abs(offset) < Self.threshold, abs(resisted) >= Self.threshold { Haptics.selection() }
                offset = resisted
                lastSwipeAt = Date()
            }
            .onEnded { _ in
                guard offset != 0 else { return }
                lastSwipeAt = Date()
                let committed = offset
                AppAnimation.with(AppAnimation.springSnappy) { offset = 0 }
                if committed >= Self.threshold {
                    onUse()
                } else if committed <= -Self.threshold {
                    onThrowOut()
                }
            }
    }
}
