//
//  SonexDBManager+Admin.swift
//  Sonex
//
//  SNX-106: the admin screen's calls. Every RPC checks `is_admin` on the
//  server (and the Edge Function does too), so hiding the screen from other
//  users is only cosmetic; nothing here trusts the client.
//

import Foundation
import Supabase
import SonexShared

// MARK: - Rows

/// One open report from `admin_reports()`.
struct AdminReport: Decodable, Identifiable, Sendable {
    let id: String
    let createdAt: String
    let reason: String
    let details: String?
    let targetType: String
    let targetId: String
    let reporter: String
    /// Post title / type, username, or message text (nil once the target is gone).
    let targetSummary: String?
    /// The reported user, the post's author or the message's sender.
    let targetUserId: String?
    let reportCount: Int

    var target: ReportTarget? { ReportTarget(rawValue: targetType) }
    var reasonLabel: String { ReportReason(rawValue: reason)?.label ?? reason.capitalized }
    var createdDate: Date? { SonexDate.parse(createdAt) }

    enum CodingKeys: String, CodingKey {
        case id, reason, details, reporter
        case createdAt = "created_at"
        case targetType = "target_type"
        case targetId = "target_id"
        case targetSummary = "target_summary"
        case targetUserId = "target_user_id"
        case reportCount = "report_count"
    }
}

/// One pending venue claim from `admin_pending_claims()`.
struct AdminClaim: Decodable, Identifiable, Sendable {
    let id: String
    let createdAt: String
    let claimantId: String
    let claimantUsername: String
    let postId: String
    let venueTitle: String?
    let venueAddress: String?
    let businessPhone: String
    let fullName: String

    var createdDate: Date? { SonexDate.parse(createdAt) }

    enum CodingKeys: String, CodingKey {
        case id
        case createdAt = "created_at"
        case claimantId = "claimant_id"
        case claimantUsername = "claimant_username"
        case postId = "post_id"
        case venueTitle = "venue_title"
        case venueAddress = "venue_address"
        case businessPhone = "business_phone"
        case fullName = "full_name"
    }
}

// MARK: - Calls

extension SonexDBManager {

    private func requireAdminSession() throws {
        guard userID != nil else { throw SonexDBError.notAuthenticated }
        guard isOnline else { throw SonexDBError.noNetworkConnection }
    }

    func adminReports() async throws -> [AdminReport] {
        try requireAdminSession()
        return try await supabase.rpc("admin_reports").execute().value
    }

    func adminPendingClaims() async throws -> [AdminClaim] {
        try requireAdminSession()
        return try await supabase.rpc("admin_pending_claims").execute().value
    }

    /// Resolves the report and every other open report on the same target.
    func adminResolveReport(id: String, dismissed: Bool) async throws {
        try requireAdminSession()
        nonisolated struct Params: Encodable, Sendable { let p_report_id: String; let p_status: String }
        try await supabase.rpc("admin_resolve_report",
                               params: Params(p_report_id: id, p_status: dismissed ? "dismissed" : "actioned"))
            .execute()
    }

    /// Deletes a Discover post; its open reports are marked actioned.
    func adminDeletePost(id: String) async throws {
        try requireAdminSession()
        nonisolated struct Params: Encodable, Sendable { let p_post_id: String }
        try await supabase.rpc("admin_delete_post", params: Params(p_post_id: id)).execute()
    }

    func adminReviewClaim(id: String, approve: Bool) async throws {
        try requireAdminSession()
        nonisolated struct Params: Encodable, Sendable { let p_claim_id: String; let p_approve: Bool }
        try await supabase.rpc("admin_review_claim", params: Params(p_claim_id: id, p_approve: approve)).execute()
    }

    func adminSetSignature(userId: String, on: Bool) async throws {
        try requireAdminSession()
        nonisolated struct Params: Encodable, Sendable { let p_user_id: String; let p_on: Bool }
        try await supabase.rpc("admin_set_signature", params: Params(p_user_id: userId, p_on: on)).execute()
        // An admin changing their own badge sees it right away.
        if (try? await getCurrentSonexUserId()) == userId {
            _ = try? await fetchCurrentUser(forceRefresh: true)
        }
    }

    /// Deletes another user's account through the `admin-delete-user` Edge
    /// Function (same routine as the user's own Delete Account). The server
    /// refuses admins and the caller's own account.
    func adminDeleteUser(id: String) async throws {
        try requireAdminSession()
        nonisolated struct Body: Encodable, Sendable { let user_id: String }
        nonisolated struct Result: Decodable, Sendable { let deleted: Bool?; let error: String? }
        do {
            let result: Result = try await supabase.functions.invoke(
                "admin-delete-user", options: FunctionInvokeOptions(method: .post, body: Body(user_id: id)))
            guard result.deleted == true else {
                throw SonexDBError.externalServiceError(result.error ?? "The account wasn't deleted.")
            }
        } catch let FunctionsError.httpError(_, data) {
            let message = (try? JSONDecoder().decode(Result.self, from: data))?.error
            throw SonexDBError.externalServiceError(message ?? "Deleting the account failed. Please try again.")
        }
        notifyProfileStatsChanged(followGraphChanged: true, otherUserId: id)
    }

    /// Up to 20 users whose username contains `query` (for granting Signature).
    func adminSearchUsers(_ query: String) async throws -> [SonexUser] {
        try requireAdminSession()
        guard let pattern = UsernameSearch.likePattern(for: query) else { return [] }
        return try await supabase.from("users")
            .select()
            .ilike("username", pattern: pattern)
            .order("username")
            .limit(20)
            .execute()
            .value
    }
}
