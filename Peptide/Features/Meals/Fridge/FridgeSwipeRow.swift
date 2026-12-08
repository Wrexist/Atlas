import SwiftUI

/// A fridge row that swipes like Mail: right to mark it used, left to
/// throw it out. Past the threshold the action's colour fills in with a
/// tick of haptics, and letting go does it; short of it the row springs
/// back. A drag counts as a swipe only when its first movement is mostly
/// sideways, so the page still scrolls. VoiceOver and Switch Control get
/// the same two as named actions.
struct FridgeSwipeRow<Content: View, Accessory: View>: View {
    let useTitle: LocalizedStringKey
    let onTap: () -> Void
    let onUse: () -> Void
    let onThrowOut: () -> Void
    /// Told when a swipe (not a tap or an assistive action) did one of them.
    var onSwipe: () -> Void = {}
    /// The row's body; tapping it opens the item.
    @ViewBuilder let content: () -> Content
    /// A button at the row's end, kept out of the body's tap so the two
    /// never nest.
    @ViewBuilder let accessory: () -> Accessory

    private enum Axis { case horizontal, vertical }

    @State private var offset: CGFloat = 0
    /// Decided once per drag, on its first movement.
    @State private var axis: Axis?
    /// Resets on its own when the scroll view or a long-press takes the
    /// touch, where `onEnded` never runs.
    @GestureState private var isDragging = false

    private static var threshold: CGFloat { 84 }
    private static var limit: CGFloat { 132 }

    var body: some View {
        ZStack {
            reveal(edge: .leading)
            reveal(edge: .trailing)
            HStack(spacing: Spacing.md) {
                // A tap gesture rather than a Button: a drag fails a tap,
                // so a swipe can never also open the item.
                content()
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onTap)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction(.default, onTap)
                    .accessibilityActions {
                        Button(action: onUse) { Text(useTitle) }
                        Button(action: onThrowOut) { Text("Throw out") }
                    }
                accessory()
            }
            .offset(x: offset)
        }
        .simultaneousGesture(swipe)
        .onChange(of: isDragging) { _, dragging in
            guard !dragging else { return }
            axis = nil
            if offset != 0 { AppAnimation.with(AppAnimation.springSnappy) { offset = 0 } }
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

    /// Past `limit` the row keeps moving at a fifth of the finger's speed.
    private static func resisted(_ dx: CGFloat) -> CGFloat {
        let distance = abs(dx)
        guard distance > limit else { return dx }
        let sign: CGFloat = dx < 0 ? -1 : 1
        let over = (distance - limit) * 0.2
        return sign * (limit + over)
    }

    /// How far a finger moves before a drag starts; taken off the offset
    /// so the row doesn't jump that far on the first frame.
    private static var start: CGFloat { 20 }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: Self.start)
            .updating($isDragging) { _, state, _ in state = true }
            .onChanged { value in
                if axis == nil {
                    let sideways = abs(value.translation.width) > abs(value.translation.height) * 1.5
                    axis = sideways ? .horizontal : .vertical
                }
                guard axis == .horizontal else { return }
                let dx = value.translation.width
                let moved = Self.resisted(dx > 0 ? max(0, dx - Self.start) : min(0, dx + Self.start))
                if abs(offset) < Self.threshold, abs(moved) >= Self.threshold { Haptics.selection() }
                offset = moved
            }
            .onEnded { _ in
                let committed = offset
                axis = nil
                guard committed != 0 else { return }
                AppAnimation.with(AppAnimation.springSnappy) { offset = 0 }
                if committed >= Self.threshold {
                    onSwipe()
                    onUse()
                } else if committed <= -Self.threshold {
                    onSwipe()
                    onThrowOut()
                }
            }
    }
}
