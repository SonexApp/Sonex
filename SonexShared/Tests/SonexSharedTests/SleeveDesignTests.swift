import XCTest
@testable import SonexShared

/// SNX-100: generated sleeves are deterministic.
final class SleeveDesignTests: XCTestCase {
    func testFNV1aMatchesReferenceValues() {
        XCTAssertEqual(SleeveDesign.fnv1a64(""), 0xcbf2_9ce4_8422_2325)
        XCTAssertEqual(SleeveDesign.fnv1a64("a"), 0xaf63_dc4c_8601_ec8c)
        XCTAssertEqual(SleeveDesign.fnv1a64("foobar"), 0x8594_4171_f739_67e8)
    }

    func testSameRecordGetsSameDesign() {
        let a = SleeveDesign(title: "Blue Lines", artist: "Massive Attack", recordId: "abc-123")
        let b = SleeveDesign(title: " blue lines ", artist: "MASSIVE ATTACK", recordId: "ABC-123")
        XCTAssertEqual(a, b)
        XCTAssertEqual(a.unit(7), b.unit(7))
        XCTAssertEqual(a.pick(6, salt: 1), b.pick(6, salt: 1))
    }

    func testDifferentRecordsDiffer() {
        let a = SleeveDesign(title: "Blue Lines", artist: "Massive Attack", recordId: "1")
        let b = SleeveDesign(title: "Blue Lines", artist: "Massive Attack", recordId: "2")
        XCTAssertNotEqual(a.seed, b.seed)
        // Separator keeps field boundaries apart.
        XCTAssertNotEqual(SleeveDesign.seed(title: "ab", artist: "c", recordId: ""),
                          SleeveDesign.seed(title: "a", artist: "bc", recordId: ""))
    }

    func testValuesStayInRange() {
        let design = SleeveDesign(seed: 42)
        for salt in 0..<500 {
            let u = design.unit(UInt64(salt))
            XCTAssertGreaterThanOrEqual(u, 0)
            XCTAssertLessThan(u, 1)
            XCTAssertTrue((0..<5).contains(design.pick(5, salt: UInt64(salt))))
        }
        XCTAssertEqual(design.pick(0, salt: 1), 0)
    }

    func testEveryStyleIsReachable() {
        let styles = Set((0..<400).map { SleeveDesign(title: "t\($0)", artist: "a", recordId: "r").style })
        XCTAssertEqual(styles, Set(SleeveDesign.Style.allCases))
    }
}
