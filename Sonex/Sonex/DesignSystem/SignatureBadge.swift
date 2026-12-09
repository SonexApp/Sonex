//
//  SignatureBadge.swift
//  Sonex
//
//  VIS-21 (owner, Dec 1): Sonex Signature members (`users.is_signature`) get
//  a small vinyl record badge on their avatar everywhere avatars appear
//  (profile, other profiles, Discover posts, exchanges, Quick Swap, follower
//  and following lists), plus a "Signature" pill on their profile.
//  `is_signature` is set only by the server (D-32), so the badge can't be
//  faked from the app.
//

import SwiftUI

/// A tiny record: black vinyl with grooves and a Neon label.
struct SignatureBadge: View {
    var size: CGFloat = 18

    var body: some View {
        ZStack {
            Circle().fill(Color.black)
            Circle().stroke(Color.white.opacity(0.18), lineWidth: max(0.5, size * 0.03))
                .padding(size * 0.16)
            Circle().stroke(Color.white.opacity(0.12), lineWidth: max(0.5, size * 0.03))
                .padding(size * 0.27)
            Circle().fill(Color.sonexNeon).frame(width: size * 0.38, height: size * 0.38)
            Circle().fill(Color.sonexEspresso).frame(width: size * 0.09, height: size * 0.09)
        }
        .frame(width: size, height: size)
        .overlay(Circle().strokeBorder(Color.sonexEspresso, lineWidth: max(1.5, size * 0.1)))
        .shadow(color: .black.opacity(0.4), radius: 1.5, y: 1)
        .accessibilityElement()
        .accessibilityLabel("Sonex Signature member")
    }
}

/// The "Signature" pill shown next to a member's name on a profile.
struct SignaturePill: View {
    var body: some View {
        HStack(spacing: 5) {
            SignatureBadge(size: 14)
                .accessibilityHidden(true)
            Text("Signature")
                .font(.caption.weight(.bold))
                .foregroundStyle(Color.sonexNeon)
        }
        .padding(.leading, 4)
        .padding(.trailing, 9)
        .padding(.vertical, 4)
        .background(Color.sonexNeon.opacity(0.12), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.sonexNeon.opacity(0.35)))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Sonex Signature member")
    }
}
