//
//  SonexAccounts.swift
//  SonexShared
//
//  The Sonex team's own account ("admin") posts the curated venues (record
//  stores, listening spaces, dancing bars) and occasional demo posts. Its
//  profile isn't linked from posts (owner, Dec 1).
//

import Foundation

public enum SonexAccounts {
    public static let teamUsernames: Set<String> = ["admin"]

    public static func isTeam(username: String?) -> Bool {
        guard let username else { return false }
        return teamUsernames.contains(username.lowercased())
    }
}
