//
//  SonexDBManager+Safety.swift
//  Sonex
//
//  Trust & safety and account controls:
//    SNX-29 report / block (REQ-26, App Review 1.2)
//    SNX-28 Terms + Privacy acceptance (REQ-27)
//    SNX-31 account deletion (REQ-03, App Review 5.1.1(v))
//

import Foundation
import Supabase
import SonexShared

// MARK: - Reports

/// What can be reported (`reports.target_type`).
enum ReportTarget: String, Sendable {
    case post, user, message
}

/// Why (`reports.reason`). `closedPermanently` is only for venues (SNX-62).
enum ReportReason: String, CaseIterable, Identifiable, Sendable {
    case spam, harassment, inappropriate, scam, other
    case closedPermanently = "closed_permanently"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .spam:              return "Spam"
        case .harassment:        return "Harassment or bullying"
        case .inappropriate:     return "Inappropriate content"
        case .scam:              return "Scam or fraud"
        case .other:             return "Something else"
        case .closedPermanently: return "Permanently closed"
        }
    }

    /// Reasons offered in the report sheet (venue closure has its own button).
    static var userFacing: [ReportReason] { [.spam, .harassment, .inappropriate, .scam, .other] }
}

extension SonexDBManager {

    private func requireOnlineSession() throws {
        guard userID != nil else { throw SonexDBError.notAuthenticated }
        guard isOnline else { throw SonexDBError.noNetworkConnection }
    }

    /// Files a private report for the Sonex team (reviewed within 24 h, REQ-26).
    /// Reporting the same thing for the same reason twice is treated as done.
    func report(_ target: ReportTarget, id targetId: String, reason: ReportReason, details: String? = nil) async throws {
        try requireOnlineSession()
        nonisolated struct Payload: Encodable, Sendable {
            let reporter_id: String
            let target_type: String
            let target_id: String
            let reason: String
            let details: String?
        }
        let trimmed = details?.trimmingCharacters(in: .whitespacesAndNewlines)
        let payload = Payload(reporter_id: try await getCurrentSonexUserId(),
                              target_type: target.rawValue,
                              target_id: targetId,
                              reason: reason.rawValue,
                              details: (trimmed?.isEmpty ?? true) ? nil : String(trimmed!.prefix(500)))
        do {
            try await supabase.from("reports").insert(payload).execute()
        } catch let error as PostgrestError where error.code == "23505" {
            return // already reported
        }
    }

    /// Whether the signed-in user already filed this report.
    func hasReported(_ target: ReportTarget, id targetId: String, reason: ReportReason) async -> Bool {
        guard userID != nil, isOnline else { return false }
        struct Row: Decodable { let id: String }
        let rows: [Row]? = try? await supabase
            .from("reports")
            .select("id")
            .eq("target_type", value: target.rawValue)
            .eq("target_id", value: targetId)
            .eq("reason", value: reason.rawValue)
            .limit(1)
            .execute()
            .value
        return !(rows ?? []).isEmpty
    }

    // MARK: Venue closures (SNX-62, now stored in `reports`)

    func reportVenueClosed(postId: String) async throws {
        try await report(.post, id: postId, reason: .closedPermanently)
    }

    func hasReportedVenueClosed(postId: String) async -> Bool {
        await hasReported(.post, id: postId, reason: .closedPermanently)
    }
}

// MARK: - Blocks

extension SonexDBManager {

    /// Blocks a user. The server also removes follows both ways and closes any
    /// open exchange between you; their posts disappear from your Discover and
    /// yours from theirs.
    func blockUser(userId: String) async throws {
        try requireOnlineSession()
        nonisolated struct Payload: Encodable, Sendable { let blocker_id: String; let blocked_id: String }
        do {
            try await supabase.from("blocks")
                .insert(Payload(blocker_id: try await getCurrentSonexUserId(), blocked_id: userId))
                .execute()
        } catch let error as PostgrestError where error.code == "23505" {
            // already blocked
        }
        notifyProfileStatsChanged(followGraphChanged: true, otherUserId: userId)
    }

    func unblockUser(userId: String) async throws {
        try requireOnlineSession()
        try await supabase.from("blocks")
            .delete()
            .eq("blocker_id", value: try await getCurrentSonexUserId())
            .eq("blocked_id", value: userId)
            .execute()
    }

    /// People you've blocked, for Settings → Blocked Users.
    func fetchBlockedUsers() async throws -> [SonexUser] {
        try requireOnlineSession()
        struct Row: Decodable { let blocked: SonexUser? }
        let rows: [Row] = try await supabase
            .from("blocks")
            .select("blocked:users!blocks_blocked_id_fkey(*)")
            .order("created_at", ascending: false)
            .execute()
            .value
        return rows.compactMap(\.blocked)
    }

    /// Whether you have blocked this user (not whether they blocked you).
    func hasBlocked(userId: String) async -> Bool {
        guard userID != nil, isOnline else { return false }
        struct Row: Decodable { let blocked_id: String }
        let rows: [Row]? = try? await supabase.from("blocks")
            .select("blocked_id").eq("blocked_id", value: userId).limit(1)
            .execute().value
        return !(rows ?? []).isEmpty
    }

    /// Everyone on either side of a block with you; their content is hidden.
    func hiddenUserIds() async -> Set<String> {
        guard userID != nil, isOnline else { return [] }
        let ids: [String]? = try? await supabase.rpc("my_hidden_user_ids").execute().value
        return Set(ids ?? [])
    }
}

// MARK: - Terms acceptance (SNX-28)

extension SonexDBManager {

    /// Whether the signed-in user has accepted the current Terms + Privacy Policy.
    func needsTermsAcceptance() async -> Bool {
        guard let user = try? await fetchCurrentUser() else { return false }
        return user.termsVersion != SonexLinks.termsVersion
    }

    /// Records acceptance; the server stamps the time.
    func acceptTerms() async throws {
        try requireOnlineSession()
        nonisolated struct Params: Encodable, Sendable { let p_version: String }
        try await supabase.rpc("accept_terms", params: Params(p_version: SonexLinks.termsVersion)).execute()
        _ = try? await fetchCurrentUser(forceRefresh: true)
    }
}

// MARK: - Account deletion (SNX-31)

extension SonexDBManager {

    /// Permanently deletes the account: records, crates, posts, RSVPs, follows,
    /// messages and open exchanges, uploaded images, and the sign-in itself.
    /// Completed exchanges stay in the other person's history without your name.
    func deleteAccount() async throws {
        try requireOnlineSession()
        nonisolated struct Result: Decodable, Sendable { let deleted: Bool?; let error: String? }
        do {
            let result: Result = try await supabase.functions.invoke(
                "delete-account", options: FunctionInvokeOptions(method: .post))
            guard result.deleted == true else {
                throw SonexDBError.externalServiceError(result.error ?? "Account deletion didn't finish.")
            }
        } catch let FunctionsError.httpError(_, data) {
            let message = (try? JSONDecoder().decode(Result.self, from: data))?.error
            throw SonexDBError.externalServiceError(message ?? "Account deletion failed. Please try again.")
        }
        // The account no longer exists; end the local session and wipe caches.
        await endLocalSession()
    }
}
