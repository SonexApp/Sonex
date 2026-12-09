//
//  DiscoverPostMarker.swift
//  Sonex
//
//  A post's pin on the Discover map. VIS-35: each pin has a gentle ambient
//  motion by post type (a slow pulse ring for gatherings, a soft bob for
//  drops and spots, slowly turning grooves for record stores), offset per
//  post so the map never moves in lockstep, and live posts glow.
//
//  The motion lives in a low-rate TimelineView inside the pin only; the map's
//  data never changes per frame. It stops (pins rest still) with Reduce
//  Motion, while the Discover tab is hidden, and while the app is inactive.
//

import SwiftUI
import SonexShared

struct DiscoverPostMarker: View {
    let post: DiscoverPost
    /// False with Reduce Motion, when the Discover tab is hidden, or when the
    /// app isn't active.
    let animated: Bool
    @State private var showingDetail = false

    var body: some View {
        Button { showingDetail = true } label: {
            // 20 fps is plenty for motion this slow.
            TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: !animated)) { context in
                DiscoverPostMarkerFace(
                    post: post,
                    time: animated ? context.date.timeIntervalSinceReferenceDate : nil,
                    isLive: post.isLive(at: context.date))
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityText)
        .accessibilityHint("Opens the post")
        .sheet(isPresented: $showingDetail) {
            DiscoverPostDetailView(post: post)
        }
    }

    private var accessibilityText: String {
        let name = post.title ?? post.type.displayName
        var text = name == post.type.displayName ? name : "\(name), \(post.type.displayName)"
        if post.isLive() { text += ", live now" }
        return text
    }
}

// MARK: - Face

private struct DiscoverPostMarkerFace: View {
    let post: DiscoverPost
    /// Seconds for the ambient motion; nil draws the pin at rest.
    let time: TimeInterval?
    let isLive: Bool

    private static let size: CGFloat = 36

    var body: some View {
        let tint = post.type.color
        let ambience = post.type.markerAmbience
        let progress = cycleProgress(period: ambience.period)

        ZStack {
            Circle()
                .fill(tint.gradient)
                .frame(width: Self.size, height: Self.size)
                .overlay(Circle().stroke(Color.sonexMilk.opacity(0.9), lineWidth: 2))
                .overlay {
                    // Record stores: grooves that turn slowly, like a platter.
                    if ambience == .spin {
                        Circle()
                            .strokeBorder(Color.sonexMilk.opacity(0.45),
                                          style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                            .padding(4)
                            .rotationEffect(.degrees((progress ?? 0) * 360))
                    }
                }
                .shadow(color: .black.opacity(0.2), radius: 4, x: 0, y: 2)

            Image(systemName: post.type.icon)
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(Color.sonexMilk)
        }
        // Soft bob for drops, scouting and night spots.
        .offset(y: ambience == .bob ? -2.5 * sin((progress ?? 0) * 2 * .pi) : 0)
        .background {
            ZStack {
                // Live: a warm glow in the post's color, breathing gently.
                if isLive {
                    Circle()
                        .fill(tint)
                        .frame(width: Self.size + 12, height: Self.size + 12)
                        .blur(radius: 8)
                        .opacity(0.6 + 0.25 * sin((cycleProgress(period: 3) ?? 0.25) * 2 * .pi))
                }
                // Gatherings: a ring that slowly expands and fades.
                if ambience == .pulse, let progress {
                    Circle()
                        .stroke(tint, lineWidth: 2)
                        .frame(width: Self.size, height: Self.size)
                        .scaleEffect(1 + 0.55 * progress)
                        .opacity(0.7 * (1 - progress))
                }
            }
        }
        // 44 pt touch target around the 36 pt pin.
        .frame(width: 44, height: 44)
        .contentShape(Circle())
    }

    /// 0..<1 through a cycle of `period` seconds, offset by the post's phase so
    /// neighbouring pins never move together. Nil at rest.
    private func cycleProgress(period: TimeInterval) -> Double? {
        guard let time else { return nil }
        let t = time / period + post.ambientPhase
        return t - t.rounded(.down)
    }
}

// MARK: - Ambience by type

enum DiscoverMarkerAmbience {
    case pulse, bob, spin

    /// Seconds per cycle: slow enough to read as ambient, not as an alert.
    var period: TimeInterval {
        switch self {
        case .pulse: return 2.8
        case .bob: return 3.4
        case .spin: return 9
        }
    }
}

extension DiscoverPostType {
    var markerAmbience: DiscoverMarkerAmbience {
        switch self {
        case .recordStore: return .spin
        case .event, .djSet, .recordSwap, .collectionSale: return .pulse
        case .crateDrop, .scouting, .listeningSpace, .dancingBar: return .bob
        }
    }
}

private extension DiscoverPost {
    /// A stable 0..<1 phase from the post id (String.hashValue changes per launch).
    var ambientPhase: Double {
        let hash = id.unicodeScalars.reduce(UInt32(2166136261)) { ($0 ^ $1.value) &* 16777619 }
        return Double(hash % 1000) / 1000
    }
}
