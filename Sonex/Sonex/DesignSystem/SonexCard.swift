//
//  SonexCard.swift
//  Sonex
//
//  The rounded card used by Discover post details (VIS-18) and Create Post
//  (VIS-20): a small colored caps title, optional trailing note, content.
//

import SwiftUI

struct SonexCard<Content: View>: View {
    let title: String
    var tint: Color = .sonexAccent
    var trailing: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title.uppercased())
                    .font(.caption.weight(.bold))
                    .tracking(1.2)
                    .foregroundStyle(tint)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if let trailing {
                    Text(trailing).font(.caption).foregroundStyle(Color.sonexMilk.opacity(0.6))
                }
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.sonexSurface.opacity(0.75), in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Color.sonexMilk.opacity(0.08)))
    }
}
