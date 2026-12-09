import XCTest
@testable import SonexShared

/// SNX-92: barcode lookup input.
final class RetailBarcodeTests: XCTestCase {
    func testAcceptsValidCodes() {
        XCTAssertEqual(RetailBarcode.normalize("036000291452"), "036000291452")      // UPC-A
        XCTAssertEqual(RetailBarcode.normalize("0 36000 29145 2"), "036000291452")
        XCTAssertEqual(RetailBarcode.normalize("4006381333931"), "4006381333931")    // EAN-13
        XCTAssertEqual(RetailBarcode.normalize("96385074"), "96385074")              // EAN-8
    }

    func testRejectsOtherText() {
        XCTAssertNil(RetailBarcode.normalize("036000291453")) // wrong check digit
        XCTAssertNil(RetailBarcode.normalize("1989"))         // an album title
        XCTAssertNil(RetailBarcode.normalize("GUTS"))
        XCTAssertNil(RetailBarcode.normalize(""))
    }

    func testVariantsCoverUPCAndEAN() {
        XCTAssertEqual(RetailBarcode.variants(of: "0036000291452"), ["0036000291452", "036000291452"])
        XCTAssertEqual(RetailBarcode.variants(of: "036000291452"), ["036000291452", "0036000291452"])
        XCTAssertEqual(RetailBarcode.variants(of: "4006381333931"), ["4006381333931"])
    }
}
