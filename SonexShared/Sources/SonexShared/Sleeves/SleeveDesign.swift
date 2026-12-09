//
//  SleeveDesign.swift
//  SonexShared
//
//  SNX-100: the deterministic part of a generated sleeve. The same record
//  (title + artist + id) always gets the same layout, colours and grain, on
//  every device and every launch, so the art never changes once picked.
//  Uses FNV-1a (stable) instead of Swift's per-launch randomized `hashValue`.
//

import Foundation

public struct SleeveDesign: Equatable, Sendable {
    /// The layouts a generated sleeve can use.
    public enum Style: Int, CaseIterable, Sendable {
        case rings, stripes, bigType, halftone, splitBlock
    }

    public let seed: UInt64
    public let style: Style

    public init(title: String, artist: String, recordId: String) {
        self.init(seed: Self.seed(title: title, artist: artist, recordId: recordId))
    }

    public init(seed: UInt64) {
        self.seed = seed
        let styles = Style.allCases
        style = styles[Int(Self.mix(seed ^ 0x5157_4C45) % UInt64(styles.count))]
    }

    /// Case and surrounding spaces don't change the art.
    public static func seed(title: String, artist: String, recordId: String) -> UInt64 {
        let parts = [title, artist, recordId].map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        // Unit separator keeps "ab"+"c" and "a"+"bc" apart.
        return fnv1a64(parts.joined(separator: "\u{1F}"))
    }

    /// 64-bit FNV-1a over the UTF-8 bytes.
    public static func fnv1a64(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return hash
    }

    /// A stable value in 0..<1 for the given salt (splitmix64).
    public func unit(_ salt: UInt64) -> Double {
        Double(Self.mix(seed &+ salt &* 0x9E37_79B9_7F4A_7C15) >> 11) / Double(UInt64(1) << 53)
    }

    /// A stable index in 0..<count for the given salt.
    public func pick(_ count: Int, salt: UInt64) -> Int {
        guard count > 0 else { return 0 }
        return Int(Self.mix(seed ^ (salt &* 0xD6E8_FEB8_6659_FD93)) % UInt64(count))
    }

    private static func mix(_ value: UInt64) -> UInt64 {
        var z = value &+ 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
