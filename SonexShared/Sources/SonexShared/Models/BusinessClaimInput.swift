//
//  BusinessClaimInput.swift
//  SonexShared
//
//  SNX-97: the claim form's checks, kept in step with the `business_claims`
//  table checks so the form can say what's wrong before sending. The server
//  still enforces them.
//

import Foundation

public enum BusinessClaimInput {
    /// `^[0-9+()\-. ]{7,20}$` on the trimmed phone number.
    public static func isValidPhone(_ phone: String) -> Bool {
        let trimmed = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = CharacterSet(charactersIn: "0123456789+()-. ")
        return (7...20).contains(trimmed.count)
            && trimmed.unicodeScalars.allSatisfy(allowed.contains)
    }

    /// 2 to 100 characters once trimmed.
    public static func isValidFullName(_ name: String) -> Bool {
        (2...100).contains(name.trimmingCharacters(in: .whitespacesAndNewlines).count)
    }
}
