//
//  SpinTag.swift
//  Sonex
//
//  What a Spin Tag holds and how its ID is read back (REQ-04, SNX-65).
//
//  A linked tag stores `sonex://album/<tag id>`; iOS opens that URL when the
//  tag is tapped (background tag reading), and the app looks the record up by
//  `vinyl_entries.nfc_tag_hash`.
//
//  🐞 BUG-20 (fixed Nov 19): foreground scans derived the ID from Swift's
//  `String.hashValue`, which is randomized on every launch, so re-scanning a
//  linked tag never found its record. The ID is now read from the stored URL;
//  other tags get a stable SHA-256 of their contents.
//

import CoreNFC
import CryptoKit
import Foundation

enum SpinTag {
    /// The URL written to a tag for a given tag ID.
    static func url(for tagId: String) -> String { "sonex://album/\(tagId)" }

    /// The tag ID inside a Sonex tag URL, if it is one.
    static func tagId(from url: URL) -> String? {
        guard url.scheme == "sonex", url.host == "album",
              url.pathComponents.count == 2 else { return nil }
        let id = url.pathComponents[1]
        return id.isEmpty ? nil : id
    }

    /// A new ID for a blank tag.
    static func newTagId() -> String { "spin_" + UUID().uuidString.lowercased() }

    /// The stable ID for a tag's NDEF message: the Sonex ID when the tag holds
    /// a Sonex URL, otherwise a hash of the records (same tag → same ID).
    static func tagId(from message: NFCNDEFMessage) -> String {
        for record in message.records {
            if let url = record.wellKnownTypeURIPayload(), let id = tagId(from: url) { return id }
        }
        var bytes = Data()
        for record in message.records {
            bytes.append(record.type)
            bytes.append(record.payload)
        }
        let digest = SHA256.hash(data: bytes)
        return "ndef_" + digest.map { String(format: "%02x", $0) }.joined()
    }
}
