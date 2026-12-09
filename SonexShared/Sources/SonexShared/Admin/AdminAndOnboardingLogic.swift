import Foundation

// MARK: - Admin user search (SNX-106)

public enum UsernameSearch {
    /// An `ilike` pattern matching usernames that contain `input`, or nil when
    /// there's nothing to search for. The input is trimmed, `\`, `%` and `_`
    /// are escaped so they match literally, and `*` (PostgREST's wildcard
    /// alias, never part of a username) is dropped.
    public static func likePattern(for input: String) -> String? {
        let trimmed = input
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "*", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "@"))
        guard !trimmed.isEmpty else { return nil }
        let escaped = trimmed
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
        return "%\(escaped)%"
    }
}

// MARK: - Tab tours (SNX-96)

/// Which tabs' tours have been seen, stored as one comma-separated string
/// (an `@AppStorage` value on this device; no personal data).
public struct OnboardingSeenTabs: Equatable {
    public private(set) var tabs: Set<SonexTab>

    public init(stored: String) {
        tabs = Set(stored.split(separator: ",").compactMap { SonexTab(rawValue: String($0)) })
    }

    public func hasSeen(_ tab: SonexTab) -> Bool { tabs.contains(tab) }

    public mutating func markSeen(_ tab: SonexTab) { tabs.insert(tab) }

    /// Stable order (the tab order), so the stored value only changes when the set does.
    public var stored: String {
        SonexTab.allCases.filter(tabs.contains).map(\.rawValue).joined(separator: ",")
    }
}
