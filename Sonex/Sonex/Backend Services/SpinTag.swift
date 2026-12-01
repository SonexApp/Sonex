//
//  SpinTag.swift
//  Sonex
//
//  What a Spin Tag holds and how its ID is read back (REQ-04, SNX-65, SNX-85).
//
//  A linked tag stores `https://sonex-app.com/tag/<tag id>` (SpinTagLink in
//  SonexShared). Tapping it opens the app (universal link) or the website,
//  and the app looks the record up by `vinyl_entries.nfc_tag_hash`. Older
//  tags hold `sonex://album/<id>` and keep working.
//
//  Tag ids come from the server (`issue_spin_tag`), so a blank tag reads as
//  `blank` here and the caller asks the server for an id before writing.
//

import CoreNFC
import Foundation
import SonexShared

enum SpinTag {
    /// What a scan found on the tag.
    struct Contents: Equatable {
        /// The Sonex tag id, or nil for a blank / non-Sonex tag.
        let id: String?
        /// True when the tag already holds the current https link for `id`
        /// (pre-encoded by the supplier, or written by this version), so it
        /// doesn't need writing again.
        let isCurrentFormat: Bool

        static let blank = Contents(id: nil, isCurrentFormat: false)
    }

    /// The URL written to a tag for a given tag ID.
    static func url(for tagId: String) -> String { SpinTagLink.url(for: tagId) }

    /// The tag ID inside a Sonex tag URL (current or legacy), if it is one.
    static func tagId(from url: URL) -> String? { SpinTagLink.parse(url)?.id }

    /// Reads a tag's NDEF message.
    static func contents(of message: NFCNDEFMessage?) -> Contents {
        guard let message else { return .blank }
        for record in message.records {
            if let url = record.wellKnownTypeURIPayload(), let link = SpinTagLink.parse(url) {
                return Contents(id: link.id, isCurrentFormat: link.format == .current)
            }
        }
        return .blank
    }
}

extension SpinTag {
    /// Placeholder id a scan reports for a blank / non-Sonex tag.
    static let blankId = "blank"
}
