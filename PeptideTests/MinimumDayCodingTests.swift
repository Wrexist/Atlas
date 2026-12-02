import XCTest
@testable import Peptide

final class MinimumDayCodingTests: XCTestCase {

    func test_decode_partFromANewerBuild_keepsTheKnownParts() throws {
        let json = Data(#"{"parts":["logFood","sleep"],"metDayKeys":["20261201"]}"#.utf8)

        let decoded = try JSONDecoder().decode(MinimumDay.self, from: json)

        XCTAssertEqual(decoded.parts, [.logFood])
        XCTAssertEqual(decoded.metDayKeys, ["20261201"])
    }

    func test_encodeThenDecode_roundTripsTheMinimum() throws {
        let minimum = MinimumDay(parts: [.walk, .checkIn], metDayKeys: ["20261130", "20261201"])

        let decoded = try JSONDecoder().decode(MinimumDay.self, from: JSONEncoder().encode(minimum))

        XCTAssertEqual(decoded, minimum)
    }
}
