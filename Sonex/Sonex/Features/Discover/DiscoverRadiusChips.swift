//
//  DiscoverRadiusChips.swift
//  Sonex
//
//  SNX-104: hyper-local radius chips over the Discover map, in miles
//  (0.25–6 mi, default 1 mi; owner Dec 9 follow-up). Chips above the member's tier cap are hidden (Signature
//  5 km around any area, free 10 km around them, SNX-93); the server clamps
//  the radius the same way. SNX-103: a Following chip mirrors the Nearby
//  Posts list's All / Following switch, since the map and list share a fetch.
//

import SwiftUI
import SonexShared

struct DiscoverRadiusChips: View {
    let viewModel: DiscoverViewModel

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(viewModel.availableRadiusOptions, id: \.self) { meters in
                    chip(Self.label(meters),
                         isOn: viewModel.searchRadius == meters,
                         accessibilityLabel: "Radius \(Self.spokenLabel(meters))") {
                        viewModel.setSearchRadius(meters)
                    }
                }

                Divider()
                    .frame(height: 24)
                    .overlay(Color.sonexMilk.opacity(0.3))
                    .accessibilityHidden(true)

                chip("Following", icon: "person.2.fill",
                     isOn: viewModel.followingOnly,
                     accessibilityLabel: "Only people I follow") {
                    viewModel.followingOnly.toggle()
                }
            }
            .padding(.horizontal, 16)
        }
        .scrollClipDisabled()
    }

    private func chip(_ title: String, icon: String? = nil, isOn: Bool,
                      accessibilityLabel: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let icon { Image(systemName: icon).imageScale(.small) }
                Text(title)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(isOn ? Color.sonexTextOnAccent : Color.sonexMilk)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background {
                if isOn {
                    Capsule().fill(Color.sonexAccent)
                } else {
                    Capsule().fill(.regularMaterial)
                }
            }
            .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
            // 44 pt touch target around the slimmer chip.
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// "0.25 mi", "1 mi", "6 mi".
    static func label(_ meters: Double) -> String {
        "\(miles(meters).formatted(.number.precision(.fractionLength(0...2)))) mi"
    }

    /// "0.25 miles", "1 mile" for VoiceOver.
    static func spokenLabel(_ meters: Double) -> String {
        Measurement(value: miles(meters), unit: UnitLength.miles)
            .formatted(.measurement(width: .wide, usage: .asProvided,
                                    numberFormatStyle: .number.precision(.fractionLength(0...2))))
    }

    private static func miles(_ meters: Double) -> Double {
        // Round to the option's own precision so 402.336 m reads 0.25, not 0.2500001.
        (meters / DiscoverViewModel.metersPerMile * 100).rounded() / 100
    }
}
