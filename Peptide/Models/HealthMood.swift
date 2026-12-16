import Foundation

/// One State of Mind the user logged in Apple Health — with the
/// Mindfulness app on Apple Watch, say. Read-only: Atlas never writes it
/// back, and never turns it into a journal entry of its own.
struct HealthMood: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// How the whole day felt.
        case daily
        /// A feeling at one moment.
        case momentary
    }

    let date: Date
    let kind: Kind
    /// Apple's scale: −1 very unpleasant … 1 very pleasant.
    let valence: Double
    /// Feeling names in the user's language ("Calm", "Stressed").
    let labels: [String]
    /// A stressed, anxious, worried or overwhelmed feeling was picked.
    var feelsStressed = false
}
