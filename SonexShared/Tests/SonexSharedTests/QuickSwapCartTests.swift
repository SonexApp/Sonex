import XCTest
@testable import SonexShared

/// SNX-83h: cart totals and the rules the server re-checks.
final class QuickSwapCartTests: XCTestCase {
    func testToggleUsesListedPriceAndTotals() {
        var cart = QuickSwapCart()
        cart.toggle("r1", listedPrice: 12.5)
        cart.toggle("r2", listedPrice: 7.255)
        XCTAssertEqual(cart.totalCents, 1250 + 726)
        XCTAssertTrue(cart.isValid)
        cart.toggle("r1", listedPrice: 12.5)
        XCTAssertFalse(cart.contains("r1"))
        XCTAssertEqual(cart.totalCents, 726)
    }

    func testTotalUnderTwoDollarsIsInvalid() {
        var cart = QuickSwapCart()
        cart.toggle("r1", listedPrice: 1.99)
        XCTAssertEqual(cart.problem, "The total must be at least $2.")
        cart.setPrice(200, for: "r1")
        XCTAssertTrue(cart.isValid)
    }

    func testFreeLineAllowedWhenTotalIsEnough() {
        var cart = QuickSwapCart()
        cart.toggle("r1", listedPrice: nil)
        cart.toggle("r2", listedPrice: 5)
        XCTAssertEqual(cart.lines.first?.priceCents, 0)
        XCTAssertTrue(cart.isValid)
    }

    func testEmptyCartAndLineCap() {
        var cart = QuickSwapCart()
        XCTAssertEqual(cart.problem, "Add at least one record.")
        for i in 0..<30 { cart.toggle("r\(i)", listedPrice: 1) }
        XCTAssertEqual(cart.lines.count, QuickSwapCart.maxLines)
    }

    func testPriceEditingIsClamped() {
        var cart = QuickSwapCart()
        cart.toggle("r1", listedPrice: 10)
        cart.setPrice(-5, for: "r1")
        XCTAssertEqual(cart.totalCents, 0)
        cart.setPrice(QuickSwapCart.maxTotalCents + 1, for: "r1")
        XCTAssertEqual(cart.totalCents, QuickSwapCart.maxTotalCents)
    }

    func testParseAndFormatCents() {
        XCTAssertEqual(QuickSwapCart.parseCents("$1,200.50"), 120050)
        XCTAssertEqual(QuickSwapCart.parseCents("12.5"), 1250)
        XCTAssertNil(QuickSwapCart.parseCents(""))
        XCTAssertNil(QuickSwapCart.parseCents("-1"))
        XCTAssertEqual(QuickSwapCart.format(cents: 1205), "$12.05")
        XCTAssertEqual(QuickSwapCart.cents(0.1 + 0.2), 30)
    }

    func testRPCParamsCarryServerTotal() throws {
        var cart = QuickSwapCart()
        cart.toggle("r1", listedPrice: 3)
        let params = CreateQuickSwapRPCParams(receiveToken: "tok", cart: cart)
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(params)) as! [String: Any]
        XCTAssertEqual(json["p_total_cents"] as? Int, 300)
        XCTAssertEqual((json["p_items"] as? [[String: Any]])?.first?["vinyl_entry_id"] as? String, "r1")
    }
}
