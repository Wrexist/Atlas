import XCTest
@testable import Peptide

/// Synthetic sets: stillness, an unrack bump, reps with uneven tempo and
/// pauses, a re-rack bump, stillness. Real recordings replace these once
/// the Watch has collected them; until then they pin down the shape of
/// the algorithm, not its accuracy on a wrist.
final class RepCountEngineTests: XCTestCase {
    private struct Rng {
        var state: UInt64
        mutating func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(1 << 53)
        }
        mutating func uniform(_ range: ClosedRange<Double>) -> Double {
            range.lowerBound + next() * (range.upperBound - range.lowerBound)
        }
        /// Box–Muller.
        mutating func gaussian(_ sd: Double) -> Double {
            sd * sqrt(-2 * log(max(next(), 1e-12))) * cos(2 * .pi * next())
        }
    }

    private func set(reps: Int, seed: UInt64, noise: Double = 0.03, rate: Double = 50) -> [RepCountEngine.Sample] {
        var rng = Rng(state: seed)
        var samples: [RepCountEngine.Sample] = []
        var t = 0.0
        func add(_ seconds: Double, _ value: (Double) -> Double) {
            let n = Int(seconds * rate)
            for k in 0..<n {
                let v = value(Double(k) / Double(max(n, 1)))
                samples.append(.init(
                    t: t,
                    x: 0.1 + v * 0.8 + rng.gaussian(noise),
                    y: -0.9 + v * 0.5 + rng.gaussian(noise),
                    z: 0.3 + v * 0.2 + rng.gaussian(noise)
                ))
                t += 1 / rate
            }
        }
        add(3) { _ in 0 }
        add(0.8) { 0.15 * sin($0 * .pi) }
        add(0.5) { _ in 0 }
        for _ in 0..<reps {
            let up = rng.uniform(0.8...1.3), top = rng.uniform(0...0.6)
            let down = rng.uniform(1.5...2.5), bottom = rng.uniform(0...0.4)
            add(up) { 0.35 * (1 - cos($0 * .pi)) / 2 }
            add(top) { _ in 0.35 }
            add(down) { 0.35 * (1 + cos($0 * .pi)) / 2 }
            add(bottom) { _ in 0 }
        }
        add(0.8) { 0.15 * sin($0 * .pi) }
        add(4) { _ in 0 }
        return samples
    }

    func test_count_findsTheRepsBetweenUnrackAndRerack() {
        for reps in [3, 5, 8, 10, 12] {
            for seed in 1...4 {
                XCTAssertEqual(
                    RepCountEngine.count(set(reps: reps, seed: UInt64(reps * 100 + seed))), reps,
                    "\(reps) reps, seed \(seed)"
                )
            }
        }
    }

    func test_countAfterSet_waitsUntilTheWristSettles() {
        let full = set(reps: 8, seed: 801)
        XCTAssertNil(RepCountEngine.countAfterSet(Array(full.dropLast(300))), "a count mid-set")
        XCTAssertEqual(RepCountEngine.countAfterSet(full), 8)
    }

    func test_count_stillWrist_isNil() {
        let still = (0..<500).map { RepCountEngine.Sample(t: Double($0) / 50, x: 0, y: -1, z: 0) }
        XCTAssertNil(RepCountEngine.count(still))
    }

    func test_count_noiseWithoutRhythm_isNil() {
        var rng = Rng(state: 7)
        let noise = (0..<500).map { RepCountEngine.Sample(t: Double($0) / 50, x: rng.gaussian(0.02), y: rng.gaussian(0.02), z: rng.gaussian(0.02)) }
        XCTAssertNil(RepCountEngine.count(noise))
    }

    func test_count_tooShortAWindow_isNil() {
        XCTAssertNil(RepCountEngine.count(Array(set(reps: 5, seed: 1).prefix(40))))
    }

    @MainActor
    func test_countedOnScreen_namesOnlyBundledExercises() async {
        await ExerciseLibrary.shared.load()
        for id in RepCountEngine.countedOnScreen {
            XCTAssertNotNil(ExerciseLibrary.shared.lookup(id: id), id)
        }
    }
}
