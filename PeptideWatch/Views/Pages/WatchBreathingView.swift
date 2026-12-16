import SwiftUI
import WatchKit

/// Slow breathing on the wrist, where it works best eyes closed: four
/// seconds in, six out, with a rising tap at each inhale and a falling
/// one at each exhale. The same rhythm as the phone's session.
struct WatchBreathingView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var store: WatchStore

    @State private var minutes: Int?
    @State private var inhaling = true
    @State private var expanded = false
    @State private var finished = false

    private static let inhaleSeconds = 4
    private static let exhaleSeconds = 6

    var body: some View {
        Group {
            if finished {
                done
            } else if let minutes {
                breathing(minutes: minutes)
            } else {
                choosing
            }
        }
        .navigationTitle("Breathe")
    }

    private var choosing: some View {
        VStack(spacing: 8) {
            Text("In for 4, out for 6")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            ForEach([1, 3], id: \.self) { choice in
                Button(String(localized: "\(choice) min")) { minutes = choice }
                    .tint(WatchPalette.heart)
            }
        }
    }

    private func breathing(minutes: Int) -> some View {
        VStack(spacing: 6) {
            Circle()
                .fill(WatchPalette.heart.opacity(0.3))
                .overlay { Circle().strokeBorder(WatchPalette.heart.opacity(0.6), lineWidth: 1.5) }
                .scaleEffect(reduceMotion ? 0.8 : (expanded ? 1 : 0.5))
                .frame(width: 100, height: 100)
                .accessibilityHidden(true)
            Text(inhaling ? "Breathe in" : "Breathe out")
                .font(.system(.headline, design: .rounded))
                .contentTransition(.opacity)
        }
        .task { await run(minutes: minutes) }
    }

    private var done: some View {
        VStack(spacing: 8) {
            Image(systemName: "checkmark")
                .font(.title2)
                .foregroundStyle(WatchPalette.heart)
                .accessibilityHidden(true)
            Text("Done. Your phone shows your heart rate before and after.")
                .font(.footnote)
                .multilineTextAlignment(.center)
            Button("Close") { dismiss() }
        }
    }

    private func run(minutes: Int) async {
        let start = Date()
        let breaths = minutes * 60 / (Self.inhaleSeconds + Self.exhaleSeconds)
        for _ in 0..<breaths {
            inhaling = true
            WKInterfaceDevice.current().play(.directionUp)
            withAnimation(.easeInOut(duration: Double(Self.inhaleSeconds))) { expanded = true }
            guard (try? await Task.sleep(for: .seconds(Self.inhaleSeconds))) != nil else { return }
            inhaling = false
            WKInterfaceDevice.current().play(.directionDown)
            withAnimation(.easeInOut(duration: Double(Self.exhaleSeconds))) { expanded = false }
            guard (try? await Task.sleep(for: .seconds(Self.exhaleSeconds))) != nil else { return }
        }
        WKInterfaceDevice.current().play(.success)
        store.logBreathing(DateInterval(start: start, end: Date()))
        finished = true
    }
}
