import XCTest
@testable import SonexShared

/// SNX-85: tag links (current + legacy) and SNX-83c profile-code links.
final class LinkTests: XCTestCase {
    let id = "Q2x8d4fK0aV7nP3sR1tY9w"

    func testCurrentTagLinkRoundTrips() {
        let parsed = SpinTagLink.parse(SpinTagLink.url(for: id))
        XCTAssertEqual(parsed?.id, id)
        XCTAssertEqual(parsed?.format, .current)
        XCTAssertTrue(SpinTagLink.isCurrentId(id))
        XCTAssertEqual(SpinTagLink.parse("https://www.sonex-app.com/tag/\(id)")?.id, id)
    }

    func testLegacyTagLinksStillRead() {
        XCTAssertEqual(SpinTagLink.parse("sonex://album/spin_abc-123-def")?.format, .legacy)
        XCTAssertEqual(SpinTagLink.parse("sonex://tag/ndef_0a1b2c3d")?.id, "ndef_0a1b2c3d")
    }

    func testForeignLinksAreRejected() {
        XCTAssertNil(SpinTagLink.parse("https://evil.example/tag/\(id)"))
        XCTAssertNil(SpinTagLink.parse("https://sonex-app.com/u/\(id)"))
        XCTAssertNil(SpinTagLink.parse("http://sonex-app.com.evil.example/tag/\(id)"))
        XCTAssertNil(SpinTagLink.parse("https://sonex-app.com/tag/short"))
        XCTAssertNil(SpinTagLink.parse("https://sonex-app.com/tag/\(id)/extra"))
        XCTAssertNil(SpinTagLink.parse("sonex://album/"))
    }

    func testReceiveCodeLinks() {
        XCTAssertEqual(ReceiveCodeLink.token(from: ReceiveCodeLink.url(for: id)), id)
        XCTAssertNil(ReceiveCodeLink.token(from: "https://sonex-app.com/tag/\(id)"))
        XCTAssertNil(ReceiveCodeLink.token(from: "https://sonex-app.com/u/not-a-token"))
        XCTAssertNil(ReceiveCodeLink.token(from: "https://other.example/u/\(id)"))
        XCTAssertNil(ReceiveCodeLink.token(from: "some random QR text"))
    }
}

final class SonexAccountsTests: XCTestCase {
    func testTeamAccount() {
        XCTAssertTrue(SonexAccounts.isTeam(username: "admin"))
        XCTAssertTrue(SonexAccounts.isTeam(username: "Admin"))
        XCTAssertFalse(SonexAccounts.isTeam(username: "rpyrs"))
        XCTAssertFalse(SonexAccounts.isTeam(username: nil))
    }
}
