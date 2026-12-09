//
//  SpinTagLink.swift
//  SonexShared
//
//  SNX-85 (decided Nov 24): every Spin Tag holds one NDEF URI record,
//  `https://sonex-app.com/tag/<tagId>`. A phone without Sonex opens the
//  website (WEB-02); a phone with Sonex opens the app (universal link).
//  `<tagId>` is 22 base64url characters from 128 random bits, created by the
//  server (`issue_spin_tag`), never the chip UID or a vinyl id.
//
//  Tags written before Dec 1 hold `sonex://album/<id>` or `sonex://tag/<id>`.
//  They're still read; re-tagging writes the new format.
//

import Foundation

public enum SpinTagLink {
    public static let host = "sonex-app.com"

    /// The URL written to a tag.
    public static func url(for tagId: String) -> String { "https://\(host)/tag/\(tagId)" }

    /// A tag id this app would issue today (22 base64url characters).
    public static func isCurrentId(_ id: String) -> Bool {
        id.count == 22 && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    public enum Format: Equatable, Sendable {
        /// `https://sonex-app.com/tag/<id>`
        case current
        /// `sonex://album/<id>` or `sonex://tag/<id>` (read only)
        case legacy
    }

    /// The tag id inside a Sonex tag URL, or nil if the URL isn't one.
    public static func parse(_ url: URL) -> (id: String, format: Format)? {
        let parts = url.pathComponents.filter { $0 != "/" }
        switch url.scheme?.lowercased() {
        case "https":
            guard let h = url.host?.lowercased(), h == host || h == "www." + host,
                  parts.count == 2, parts[0] == "tag", isValidId(parts[1]) else { return nil }
            return (parts[1], .current)
        case "sonex":
            guard let h = url.host?.lowercased(), h == "album" || h == "tag",
                  parts.count == 1, isValidId(parts[0]) else { return nil }
            return (parts[0], .legacy)
        default:
            return nil
        }
    }

    public static func parse(_ string: String) -> (id: String, format: Format)? {
        URL(string: string.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap(parse)
    }

    /// Ids the server accepts (current and legacy): 8 to 100 URL-safe characters.
    static func isValidId(_ id: String) -> Bool {
        (8...100).contains(id.count)
            && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) }
    }
}

/// Profile codes for Quick Swap (SNX-83c): `https://sonex-app.com/u/<token>`.
/// The token is short-lived and single use; never a user id.
public enum ReceiveCodeLink {
    public static func url(for token: String) -> String { "https://\(SpinTagLink.host)/u/\(token)" }

    public static func token(from string: String) -> String? {
        guard let url = URL(string: string.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https",
              let h = url.host?.lowercased(), h == SpinTagLink.host || h == "www." + SpinTagLink.host
        else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count == 2, parts[0] == "u", SpinTagLink.isCurrentId(parts[1]) else { return nil }
        return parts[1]
    }
}
