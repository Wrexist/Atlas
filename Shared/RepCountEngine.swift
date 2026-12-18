import Foundation

/// Counts the reps in a stretch of wrist motion. The workout already says
/// which exercise it is, so this only finds the rhythm: the axis the wrist
/// moves along most, the part of the window where it moves, the length of
/// one rep, then one peak per rep.
///
/// Untuned: the thresholds are first guesses until recorded sets with a
/// known answer exist. Nil means "no clear rhythm", which is shown as no
/// count rather than a wrong one.
enum RepCountEngine {
    /// Raw acceleration in g, gravity included: a curl turns the forearm
    /// against gravity, a press moves it along it, and both show up here.
    struct Sample: Sendable {
        let t: Double
        let x: Double
        let y: Double
        let z: Double
    }

    /// Exercises where the hand travels with every rep, so the wrist sees
    /// them clearly. Only these get a count on screen; the rest are still
    /// counted into the recording so their accuracy can be measured.
    static let countedOnScreen: Set<String> = [
        "Standing_Military_Press",
        "Dumbbell_Shoulder_Press",
        "Seated_Dumbbell_Press",
        "Wide-Grip_Lat_Pulldown",
        "Bent_Over_Barbell_Row",
        "Seated_Cable_Rows",
        "Dumbbell_Bicep_Curl",
        "Barbell_Curl",
        "Hammer_Curls",
        "Side_Lateral_Raise",
    ]

    static let minPeriod: Double = 0.8
    static let maxPeriod: Double = 6
    static let maxReps = 50

    static func count(_ samples: [Sample]) -> Int? {
        analyse(samples)?.reps
    }

    /// The count once the set looks finished: the wrist has been still
    /// for `settle` seconds after the last rep. Nil mid-set, so a partial
    /// count never shows while the reps are still coming.
    static func countAfterSet(_ samples: [Sample], settle: Double = 1.5) -> Int? {
        guard let result = analyse(samples), result.stillSeconds >= settle else { return nil }
        return result.reps
    }

    private static func analyse(_ samples: [Sample]) -> (reps: Int, stillSeconds: Double)? {
        guard samples.count >= 20, let first = samples.first, let last = samples.last else { return nil }
        let duration = last.t - first.t
        guard duration >= 2 * minPeriod else { return nil }
        let rate = Double(samples.count - 1) / duration

        let signal = smooth(project(samples), window: max(1, Int((0.2 * rate).rounded())))
        guard let active = activeRange(signal, rate: rate) else { return nil }
        let segment = Array(signal[active])
        guard let seconds = period(segment, rate: rate) else { return nil }

        let minGap = max(1, Int((0.6 * seconds * rate).rounded()))
        // A rep is one full cycle: one top and one bottom. An unrack or a
        // re-grip at either end adds half a cycle, so one of the two counts
        // runs over and the smaller is the reps.
        let reps = min(peaks(segment, minGap: minGap), peaks(segment.map { -$0 }, minGap: minGap))
        guard (1...maxReps).contains(reps) else { return nil }
        return (reps, Double(signal.count - active.upperBound) / rate)
    }

    // MARK: - Steps

    /// The samples along their direction of greatest variance (first
    /// principal component), centred on zero.
    static func project(_ samples: [Sample]) -> [Double] {
        let n = Double(samples.count)
        let mx = samples.reduce(0) { $0 + $1.x } / n
        let my = samples.reduce(0) { $0 + $1.y } / n
        let mz = samples.reduce(0) { $0 + $1.z } / n
        var xx = 0.0, xy = 0.0, xz = 0.0, yy = 0.0, yz = 0.0, zz = 0.0
        for s in samples {
            let dx = s.x - mx, dy = s.y - my, dz = s.z - mz
            xx += dx * dx; xy += dx * dy; xz += dx * dz
            yy += dy * dy; yz += dy * dz; zz += dz * dz
        }
        // Power iteration: a 3×3 covariance converges in a few dozen steps.
        var v = (1.0, 1.0, 1.0)
        for _ in 0..<50 {
            let w = (
                xx * v.0 + xy * v.1 + xz * v.2,
                xy * v.0 + yy * v.1 + yz * v.2,
                xz * v.0 + yz * v.1 + zz * v.2
            )
            let norm = sqrt(w.0 * w.0 + w.1 * w.1 + w.2 * w.2)
            guard norm > 1e-12 else { return samples.map { _ in 0 } }
            v = (w.0 / norm, w.1 / norm, w.2 / norm)
        }
        return samples.map { ($0.x - mx) * v.0 + ($0.y - my) * v.1 + ($0.z - mz) * v.2 }
    }

    static func smooth(_ values: [Double], window: Int) -> [Double] {
        guard window > 1, values.count > window else { return values }
        var out = [Double](repeating: 0, count: values.count)
        var sum = 0.0
        for i in values.indices {
            sum += values[i]
            if i >= window { sum -= values[i - window] }
            out[i] = sum / Double(min(i + 1, window))
        }
        // Shift back by half the window so peaks stay where they happened.
        let shift = window / 2
        return Array(out[shift...]) + Array(repeating: out.last ?? 0, count: shift)
    }

    /// The longest stretch where the signal moves, with pauses under 2.5 s
    /// (a breath at lockout) bridged. Stillness before and after a set —
    /// standing under the bar, walking to the rack — is cut off.
    static func activeRange(_ signal: [Double], rate: Double) -> Range<Int>? {
        let window = max(2, Int(rate.rounded()))
        guard signal.count > window else { return nil }
        var spread = [Double](repeating: 0, count: signal.count)
        for i in signal.indices {
            let lo = max(0, i - window / 2), hi = min(signal.count, i + window / 2)
            let slice = signal[lo..<hi]
            let mean = slice.reduce(0, +) / Double(slice.count)
            spread[i] = sqrt(slice.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(slice.count))
        }
        guard let peak = spread.max(), peak > 0.02 else { return nil }
        let threshold = max(0.02, 0.25 * peak)
        let bridge = Int(2.5 * rate)

        var best: Range<Int>?
        var start: Int?
        var lastActive = -1
        for i in spread.indices {
            if spread[i] >= threshold {
                if start == nil || i - lastActive > bridge {
                    if let s = start, lastActive >= s { best = longer(best, s..<(lastActive + 1)) }
                    start = i
                }
                lastActive = i
            }
        }
        if let s = start, lastActive >= s { best = longer(best, s..<(lastActive + 1)) }
        guard let range = best, Double(range.count) / rate >= 2 * minPeriod else { return nil }
        return range
    }

    /// Seconds per rep: the lag where the segment best matches itself.
    /// Nil when nothing repeats clearly enough to count.
    static func period(_ segment: [Double], rate: Double) -> Double? {
        let mean = segment.reduce(0, +) / Double(segment.count)
        let x = segment.map { $0 - mean }
        let energy = x.reduce(0) { $0 + $1 * $1 }
        guard energy > 0 else { return nil }
        let minLag = Int(minPeriod * rate)
        let maxLag = min(Int(maxPeriod * rate), x.count * 2 / 3)
        guard maxLag > minLag else { return nil }
        var bestLag = 0
        var best = -Double.infinity
        var previous = Double.infinity
        var trough = Double.infinity
        var rising = false
        for lag in minLag...maxLag {
            var sum = 0.0
            for i in 0..<(x.count - lag) { sum += x[i] * x[i + lag] }
            let r = sum / energy * Double(x.count) / Double(x.count - lag)
            // The first clear local maximum is the period; later ones are
            // its multiples, which would halve the count. "Clear" means it
            // climbs out of a trough, so noise on the initial decay of a
            // slow rep isn't taken for it.
            trough = min(trough, r)
            if r > trough + 0.1 { rising = true }
            if rising, r < previous, previous > 0.3 {
                bestLag = lag - 1
                best = previous
                break
            }
            if r > best { best = r; bestLag = lag }
            previous = r
        }
        guard best > 0.3, bestLag > 0 else { return nil }
        return Double(bestLag) / rate
    }

    /// Local maxima at least `minGap` samples apart and above the
    /// segment's midline by a third of its spread, keeping only those at
    /// least half as high as the typical one, so a small bump between reps
    /// isn't a rep.
    static func peaks(_ values: [Double], minGap: Int) -> Int {
        guard values.count > 2 else { return 0 }
        let mean = values.reduce(0, +) / Double(values.count)
        let sd = sqrt(values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count))
        let floor = mean + sd / 3
        var heights: [Double] = []
        var lastPeak = -minGap
        for i in 1..<(values.count - 1)
        where values[i] > floor && values[i] >= values[i - 1] && values[i] > values[i + 1] {
            let height = values[i] - mean
            if i - lastPeak >= minGap {
                heights.append(height)
                lastPeak = i
            } else if let last = heights.last, height > last {
                // Two tops within one rep: keep the higher.
                heights[heights.count - 1] = height
                lastPeak = i
            }
        }
        guard !heights.isEmpty else { return 0 }
        let typical = heights.sorted()[heights.count / 2]
        return heights.filter { $0 >= 0.5 * typical }.count
    }

    private static func longer(_ a: Range<Int>?, _ b: Range<Int>) -> Range<Int> {
        guard let a else { return b }
        return b.count > a.count ? b : a
    }
}
