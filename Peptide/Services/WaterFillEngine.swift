import Foundation

/// Geometry and timing for `WaterBodyFigure`: where the water's surface
/// sits on the Atlas body artwork for a day's progress, and how far the
/// surface sloshes while it settles after a log.
enum WaterFillEngine {
    /// The figure's crown and soles on `atlas_body_front` (1024 × 1536),
    /// as fractions of the image height from the top. Filling the canvas
    /// instead would leave the first and last few percent invisible.
    static let crownY = 16.0 / 1536.0
    static let solesY = 1478.0 / 1536.0

    /// How long a slosh lasts before the surface lies flat again.
    static let sloshDuration: TimeInterval = 2.2
    /// Peak wave height as a fraction of the figure's height.
    static let peakAmplitude = 0.018
    /// Wave crests travelling across the body each second.
    static let sloshFrequency = 0.9

    /// The surface's height from the top of the image, 0…1, for a share
    /// of the day's goal. Past the goal the body stays full; nothing or
    /// a negative share leaves it empty.
    static func surfaceY(progress: Double) -> Double {
        let filled = min(1, max(0, progress.isFinite ? progress : 0))
        return solesY - filled * (solesY - crownY)
    }

    /// Wave height `elapsed` seconds into a slosh: strongest at the log,
    /// easing to flat (quadratic decay) by `sloshDuration`.
    static func sloshAmplitude(elapsed: TimeInterval) -> Double {
        guard elapsed >= 0, elapsed < sloshDuration else { return 0 }
        let remaining = 1 - elapsed / sloshDuration
        return peakAmplitude * remaining * remaining
    }

    /// Wave phase in radians `elapsed` seconds into a slosh.
    static func sloshPhase(elapsed: TimeInterval) -> Double {
        max(0, elapsed) * sloshFrequency * 2 * .pi
    }
}
