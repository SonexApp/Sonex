//
//  AvatarView.swift
//  Sonex
//
//  One avatar everywhere (SNX-71): the user's profile photo in a circle,
//  or their color + initials when they haven't set one (or it can't load).
//

import SwiftUI
import SonexShared

struct AvatarView: View {
    let user: SonexUser?
    var size: CGFloat = 44

    private var initials: String {
        guard let user else { return "?" }
        return String((user.displayName ?? user.username).prefix(2).uppercased())
    }

    private var fallback: some View {
        Circle()
            .fill(Color.avatar(for: user?.id ?? ""))
            .overlay {
                Text(initials)
                    .font(.system(size: size * 0.34, weight: .semibold))
                    .foregroundStyle(Color.sonexEspresso)
            }
    }

    var body: some View {
        Group {
            if let url = user?.avatarUrl, !url.isEmpty {
                CachedAsyncImageView(url: url) { fallback }
                    .scaledToFill()
            } else {
                fallback
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}
