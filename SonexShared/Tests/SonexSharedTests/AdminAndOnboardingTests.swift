import XCTest
@testable import SonexShared

/// SNX-106: the admin username search matches `%` and `_` literally.
final class UsernameSearchTests: XCTestCase {
    func testTrimsAndWraps() {
        XCTAssertEqual(UsernameSearch.likePattern(for: "  vinyl  "), "%vinyl%")
        XCTAssertEqual(UsernameSearch.likePattern(for: "@dj"), "%dj%")
    }

    func testEscapesWildcards() {
        XCTAssertEqual(UsernameSearch.likePattern(for: "a_b"), "%a\\_b%")
        XCTAssertEqual(UsernameSearch.likePattern(for: "100%"), "%100\\%%")
        XCTAssertEqual(UsernameSearch.likePattern(for: "back\\slash"), "%back\\\\slash%")
        XCTAssertEqual(UsernameSearch.likePattern(for: "a*b"), "%ab%")
    }

    func testEmptyInputIsNil() {
        XCTAssertNil(UsernameSearch.likePattern(for: "   "))
        XCTAssertNil(UsernameSearch.likePattern(for: "*"))
        XCTAssertNil(UsernameSearch.likePattern(for: "@"))
    }
}

/// SNX-96: tour seen-state round-trips and ignores junk.
final class OnboardingSeenTabsTests: XCTestCase {
    func testRoundTrip() {
        var seen = OnboardingSeenTabs(stored: "")
        XCTAssertFalse(seen.hasSeen(.discover))
        seen.markSeen(.profile)
        seen.markSeen(.discover)
        seen.markSeen(.discover)
        XCTAssertEqual(seen.stored, "discover,profile")
        XCTAssertEqual(OnboardingSeenTabs(stored: seen.stored), seen)
    }

    func testIgnoresUnknownValues() {
        let seen = OnboardingSeenTabs(stored: "scan,,bogus,collection")
        XCTAssertTrue(seen.hasSeen(.scan))
        XCTAssertTrue(seen.hasSeen(.collection))
        XCTAssertEqual(seen.stored, "collection,scan")
    }
}
