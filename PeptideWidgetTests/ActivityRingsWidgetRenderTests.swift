import XCTest
import SwiftUI
import WidgetKit

/// Renders the Activity rings widget's layouts to images so they can be
/// reviewed without a device: rings part way, closed and past their goal,
/// a fresh day, Move in minutes, and before the app has read Health. The
/// images are kept on success; the screenshots workflow exports them.
@MainActor
final class ActivityRingsWidgetRenderTests: XCTestCase {
    private static let mediumSize = CGSize(width: 338, height: 158)
    private static let smallSize = CGSize(width: 158, height: 158)
    private static let circularSize = CGSize(width: 76, height: 76)
    private static let rectangularSize = CGSize(width: 172, height: 76)

    func test_homeScreenWidgets_renderEveryCase() throws {
        for (name, entry) in Self.cases {
            for scheme in [ColorScheme.dark, .light] {
                let suffix = "\(name)-\(scheme == .dark ? "dark" : "light")"
                let medium = try render(MediumActivityRingsView(entry: entry), size: Self.mediumSize, scheme: scheme)
                attach(medium, name: "rings-medium-\(suffix)")
                let small = try render(SmallActivityRingsView(entry: entry), size: Self.smallSize, scheme: scheme)
                attach(small, name: "rings-small-\(suffix)")
            }
        }
    }

    func test_lockScreenWidgets_renderEveryCase() throws {
        for (name, entry) in Self.cases {
            let circular = try renderAccessory(CircularActivityRingsView(entry: entry), size: Self.circularSize)
            attach(circular, name: "rings-circular-\(name)")
            let rectangular = try renderAccessory(RectangularActivityRingsView(entry: entry), size: Self.rectangularSize)
            attach(rectangular, name: "rings-rectangular-\(name)")
        }
    }

    func test_mediumWidget_atLargestCappedTextSize_stillRenders() throws {
        let image = try render(
            MediumActivityRingsView(entry: Self.cases[0].1)
                .environment(\.dynamicTypeSize, .accessibility5),
            size: Self.mediumSize,
            scheme: .dark
        )
        attach(image, name: "rings-medium-ax5-dark")
    }

    // MARK: - Cases

    private static let cases: [(String, ActivityRingsEntry)] = [
        ("midday", entry(move: (412, 600), exercise: (24, 30), stand: (8, 12))),
        ("closed", entry(move: (640, 600), exercise: (30, 30), stand: (12, 12))),
        ("past-goal", entry(move: (1385, 600), exercise: (95, 30), stand: (14, 12))),
        ("fresh-day", entry(move: (0, 600), exercise: (0, 30), stand: (0, 12))),
        ("move-minutes", entry(move: (45, 60), exercise: (12, 30), stand: (5, 12), unit: .minutes)),
        ("huge-figures", entry(move: (12450, 9999), exercise: (480, 120), stand: (24, 24))),
        ("no-data", ActivityRingsEntry(date: .now, rings: nil)),
    ]

    private static func entry(
        move: (Double, Double),
        exercise: (Double, Double),
        stand: (Double, Double),
        unit: ActivityRingsSnapshot.MoveUnit = .kilocalories
    ) -> ActivityRingsEntry {
        ActivityRingsEntry(date: .now, rings: ActivityRingsSnapshot(
            day: Calendar.current.startOfDay(for: .now),
            move: .init(value: move.0, goal: move.1),
            moveUnit: unit,
            exercise: .init(value: exercise.0, goal: exercise.1),
            stand: .init(value: stand.0, goal: stand.1)
        ))
    }

    // MARK: - Rendering

    /// WidgetKit isn't running, so its frame, 16pt content margins and
    /// container background are drawn here by hand.
    private func render<V: View>(_ view: V, size: CGSize, scheme: ColorScheme) throws -> UIImage {
        let widget = view
            .padding(16)
            .frame(width: size.width, height: size.height)
            .background(WidgetBackdrop(tint: WidgetPalette.move))
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .padding(12)
            .background(scheme == .dark ? Color(white: 0.25) : Color(white: 0.85))
            .environment(\.colorScheme, scheme)
        return try image(of: widget)
    }

    /// Lock-screen families on a dark wallpaper, in full colour: the
    /// layout and sizing are what this checks, not the system's tint.
    private func renderAccessory<V: View>(_ view: V, size: CGSize) throws -> UIImage {
        let widget = view
            .frame(width: size.width, height: size.height)
            .padding(12)
            .background(Color(white: 0.12))
            .environment(\.colorScheme, .dark)
        return try image(of: widget)
    }

    private func image<V: View>(of view: V) throws -> UIImage {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 3
        return try XCTUnwrap(renderer.uiImage, "the widget rendered nothing")
    }

    private func attach(_ image: UIImage, name: String) {
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
