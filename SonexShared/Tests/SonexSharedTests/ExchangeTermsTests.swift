import XCTest
@testable import SonexShared

/// SNX-90 / PM-01: any cash part is 0 or at least $2. Mirrors validate_exchange_terms.
final class ExchangeTermsTests: XCTestCase {
    func testPlainSwapIsValid() {
        XCTAssertTrue(ExchangeTerms(sellingId: "a", buyingId: "b", offerAmt: nil).isValid)
        XCTAssertTrue(ExchangeTerms(sellingId: "a", buyingId: "b", offerAmt: 0).isValid)
        XCTAssertEqual(ExchangeTerms(sellingId: "a", buyingId: "b").kind, .swap)
    }

    func testSweetenerUnderTwoDollarsIsInvalid() {
        let terms = ExchangeTerms(sellingId: "a", buyingId: "b", offerAmt: 1.99)
        XCTAssertFalse(terms.isValid)
        XCTAssertEqual(terms.cashHint, "A sweetener is at least $2")
        XCTAssertFalse(ExchangeTerms(sellingId: "a", buyingId: "b", offerAmt: 0.01).isValid)
    }

    func testTwoDollarSweetenerIsValid() {
        let terms = ExchangeTerms(sellingId: "a", buyingId: "b", offerAmt: 2)
        XCTAssertTrue(terms.isValid)
        XCTAssertNil(terms.cashHint)
        XCTAssertEqual(terms.kind, .swapSweetener)
    }

    func testCashSaleMinimum() {
        XCTAssertFalse(ExchangeTerms(sellingId: "a", offerAmt: 1.99).isValid)
        XCTAssertEqual(ExchangeTerms(sellingId: "a", offerAmt: 1.99).cashHint, "Cash offers start at $2")
        XCTAssertTrue(ExchangeTerms(sellingId: "a", offerAmt: 2).isValid)
        XCTAssertFalse(ExchangeTerms(sellingId: "a").isValid) // nothing offered
        XCTAssertEqual(ExchangeTerms(sellingId: "a", offerAmt: 5).kind, .cashSale)
    }

    func testSameRecordBothSidesAndLimits() {
        XCTAssertFalse(ExchangeTerms(sellingId: "a", buyingId: "a").isValid)
        XCTAssertFalse(ExchangeTerms(sellingId: "", offerAmt: 10).isValid)
        XCTAssertFalse(ExchangeTerms(sellingId: "a", offerAmt: ExchangeLimits.maxCash + 1).isValid)
        XCTAssertFalse(ExchangeTerms(sellingId: "a", buyingId: "b", offerAmt: -1).isValid)
    }

    func testParseCash() {
        XCTAssertEqual(ExchangeLimits.parseCash("1,234.567"), 1234.57)
        XCTAssertNil(ExchangeLimits.parseCash("0"))
        XCTAssertNil(ExchangeLimits.parseCash("abc"))
        XCTAssertNil(ExchangeLimits.parseCash("100001"))
    }

    func testExchangeDecodesKindAndDefaultsToOffer() throws {
        let quick = #"{"id":"x","seller_id":"s","buyer_id":"b","status":"offer","offer_amt":25,"kind":"quick_swap","expires_at":"2026-12-01T12:00:00Z"}"#
        let decoded = try JSONDecoder().decode(Exchange.self, from: Data(quick.utf8))
        XCTAssertTrue(decoded.isQuickSwap)
        XCTAssertNil(decoded.sellingId)
        let old = #"{"id":"y","seller_id":"s","buyer_id":"b","status":"accepted","selling_id":"r"}"#
        XCTAssertEqual(try JSONDecoder().decode(Exchange.self, from: Data(old.utf8)).kind, .offer)
    }
}
