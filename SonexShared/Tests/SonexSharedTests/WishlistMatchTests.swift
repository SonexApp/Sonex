import XCTest
@testable import SonexShared

/// SNX-98a / SNX-99: matching follows the server's `create_seller_offer` rule.
final class WishlistMatchTests: XCTestCase {
    private func record(_ title: String, _ artist: String, release: String? = nil) -> VinylEntry {
        VinylEntry(ownerId: "u", musicBrainzReleaseId: release, title: title, artist: artist)
    }

    func testSameReleaseMatchesEvenWithDifferentText() {
        XCTAssertTrue(WishlistMatch.isSameRecord(record("Blue", "Joni", release: "r1"),
                                                 record("Blue (Remaster)", "Joni Mitchell", release: "r1")))
    }

    func testTitleAndArtistIgnoreCaseAndOuterSpaces() {
        XCTAssertTrue(WishlistMatch.isSameRecord(record("  Kind of Blue ", "Miles Davis"),
                                                 record("kind of blue", "MILES DAVIS ")))
    }

    func testDifferentArtistDoesNotMatch() {
        XCTAssertFalse(WishlistMatch.isSameRecord(record("Blue", "Joni Mitchell"), record("Blue", "Weezer")))
    }

    func testEmptyReleaseIdIsIgnored() {
        XCTAssertFalse(WishlistMatch.isSameRecord(record("A", "B", release: ""), record("C", "D", release: "")))
    }

    func testStatusPrefersOwnership() {
        let wanted = record("Blue", "Joni Mitchell")
        let owned = [record("blue", "joni mitchell"), record("Other", "X")]
        XCTAssertEqual(WishlistRecordStatus.of(wanted, owned: owned, wishlist: [wanted]), .youOwnThis(matchCount: 1))
        XCTAssertEqual(WishlistRecordStatus.of(wanted, owned: [], wishlist: [wanted]), .onYourWishlist)
        XCTAssertEqual(WishlistRecordStatus.of(wanted, owned: [], wishlist: []), .notOwned)
    }
}
