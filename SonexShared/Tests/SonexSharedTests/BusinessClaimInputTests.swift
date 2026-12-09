import XCTest
@testable import SonexShared

/// SNX-97: form checks match the `business_claims` table checks.
final class BusinessClaimInputTests: XCTestCase {
    func testPhone() {
        XCTAssertTrue(BusinessClaimInput.isValidPhone("(718) 555-0100"))
        XCTAssertTrue(BusinessClaimInput.isValidPhone(" +1 718.555.0100 "))
        XCTAssertFalse(BusinessClaimInput.isValidPhone("555-01"))
        XCTAssertFalse(BusinessClaimInput.isValidPhone("call 718 555 0100"))
        XCTAssertFalse(BusinessClaimInput.isValidPhone(String(repeating: "1", count: 21)))
    }

    func testFullName() {
        XCTAssertTrue(BusinessClaimInput.isValidFullName("Al"))
        XCTAssertFalse(BusinessClaimInput.isValidFullName("  A  "))
        XCTAssertFalse(BusinessClaimInput.isValidFullName(String(repeating: "a", count: 101)))
    }
}
