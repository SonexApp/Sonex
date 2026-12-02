//
//  RetailBarcode.swift
//  SonexShared
//
//  SNX-92 (owner, Dec 2): looking an album up by the barcode on its sleeve.
//  iPhones report a 12-digit UPC-A as a 13-digit EAN with a leading 0, and
//  catalogs store either form, so lookups try both.
//

import Foundation

public enum RetailBarcode {
    /// Digits only, if `text` is a complete EAN-8, UPC-A or EAN-13 number with
    /// a correct check digit. Spaces and dashes are allowed; letters aren't.
    public static func normalize(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.allSatisfy({ ("0"..."9").contains($0) || $0 == " " || $0 == "-" }) else { return nil }
        let digits = trimmed.filter { ("0"..."9").contains($0) }
        guard [8, 12, 13].contains(digits.count), hasValidCheckDigit(digits) else { return nil }
        return digits
    }

    /// The forms a catalog may have stored this barcode in.
    public static func variants(of barcode: String) -> [String] {
        if barcode.count == 13, barcode.hasPrefix("0") { return [barcode, String(barcode.dropFirst())] }
        if barcode.count == 12 { return [barcode, "0" + barcode] }
        return [barcode]
    }

    static func hasValidCheckDigit(_ digits: String) -> Bool {
        let values = digits.compactMap(\.wholeNumberValue)
        guard let check = values.last else { return false }
        // From the right (check digit excluded): weights 3, 1, 3, 1, …
        let sum = values.dropLast().reversed().enumerated().reduce(0) { $0 + $1.element * ($1.offset.isMultiple(of: 2) ? 3 : 1) }
        return (10 - sum % 10) % 10 == check
    }
}
