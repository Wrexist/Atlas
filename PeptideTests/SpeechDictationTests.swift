import XCTest
@testable import Peptide

final class SpeechDictationTests: XCTestCase {
    func test_dictation_addsWhatWasSaid_afterWhatWasTyped() {
        XCTAssertEqual(SpeechDictation.joined("Two eggs,", " and a coffee "), "Two eggs, and a coffee")
        XCTAssertEqual(SpeechDictation.joined("", "Dubbel cheeseburgare"), "Dubbel cheeseburgare")
        XCTAssertEqual(SpeechDictation.joined("Fanta", ""), "Fanta")
    }
}
