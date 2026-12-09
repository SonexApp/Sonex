//
//  SonexLinks.swift
//  Sonex
//
//  One place for the public contact and legal addresses (REQ-26, REQ-27).
//  The pages themselves are published on sonex-app.com (SNX-57).
//

import Foundation

enum SonexLinks {
    static let supportEmail = "support@sonex-app.com"
    static let termsURL   = URL(string: "https://sonex-app.com/terms")!
    static let privacyURL = URL(string: "https://sonex-app.com/privacy")!

    /// Version of the Terms + Privacy Policy users accept. Bump it (yyyy-MM-dd)
    /// whenever either document changes; everyone is asked to accept again.
    static let termsVersion = "2026-11-19"

    /// `mailto:` link for Settings → Contact support.
    static var supportMailURL: URL {
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = supportEmail
        components.queryItems = [URLQueryItem(name: "subject", value: "Sonex support")]
        return components.url!
    }
}
