//
//  Colors.swift
//  Sonex Design System
//
//  Created by Ricardo Payares on 4/29/26.
//
//  Sonex color system: a dark, modern-retro theme (owner, Nov 20).
//
//  Brand palette (Sonex Backlog → Applied Brand Colors):
//    Wine #4F0803 · Spicy #AA1F1F · Olive #4C4B1E · Neon #C5D83F
//    Espresso #150C0C · Milk #F6E3CB
//
//  Roles:
//    background  Espresso, with warm brown surfaces derived from it
//    text        Milk (never pure white), dimmed with opacity
//    accent      Neon: tint, primary buttons, selection, "live" states
//    secondary   Spicy: the + button, unread badges, destructive actions
//    tints       Wine and Olive: pills, chips, selected backgrounds
//
//  Views use the role tokens (`sonexAccent`, `sonexBackground`, `sonexMilk`, …),
//  so a future palette change happens here only.
//

import SwiftUI

// MARK: - Brand palette

extension Color {
    private static func hex(_ value: UInt32) -> Color {
        Color(red: Double((value >> 16) & 0xFF) / 255,
              green: Double((value >> 8) & 0xFF) / 255,
              blue: Double(value & 0xFF) / 255)
    }

    static let sonexWine     = hex(0x4F0803)
    static let sonexSpicy    = hex(0xAA1F1F)
    static let sonexOlive    = hex(0x4C4B1E)
    static let sonexNeon     = hex(0xC5D83F)
    static let sonexEspresso = hex(0x150C0C)
    static let sonexMilk     = hex(0xF6E3CB)
}

// MARK: - Roles

extension Color {
    // Accent (Neon)
    /// Primary accent: tint, primary buttons, selection.
    static let sonexAccent = sonexNeon
    /// Pressed / darker accent.
    static let sonexAccentDark = hex(0x9DAE2C)
    /// Highlight accent.
    static let sonexAccentLight = hex(0xDCEA7A)
    /// Secondary accent (Spicy), lifted slightly for legibility on Espresso.
    static let sonexSecondary = hex(0xC8352B)

    // Backgrounds (Espresso and warm surfaces built from it)
    /// Screen background.
    static let sonexBackground = sonexEspresso
    /// Cards, rows, sheets.
    static let sonexSurface = hex(0x231512)
    /// Cards on cards, overlays.
    static let sonexSurfaceElevated = hex(0x2E1C18)

    // Text (Milk)
    static let sonexTextPrimary = sonexMilk
    static let sonexTextSecondary = sonexMilk.opacity(0.72)
    static let sonexTextTertiary = sonexMilk.opacity(0.48)
    /// Text on Neon (and other light fills).
    static let sonexTextOnAccent = sonexEspresso

    // Semantic
    static let sonexSuccess = sonexNeon
    static let sonexError = hex(0xD8432F)
    static let sonexWarning = hex(0xE3A130)
    static let sonexInfo = hex(0x7FA7B5)

    // Glass and UI elements
    static let sonexGlassTint = sonexSurface.opacity(0.6)
    static let sonexGlassBorder = sonexMilk.opacity(0.1)
    static let sonexSeparator = hex(0x3B2622)
    static let sonexInputBackground = hex(0x2A1916)
    static let sonexSelection = sonexAccent.opacity(0.2)
}

// MARK: - Color Provider Protocol
protocol ColorProviding {
    var primary: Color { get }
    var background: Color { get }
    var surface: Color { get }
    var textPrimary: Color { get }
    var textSecondary: Color { get }
    var success: Color { get }
    var error: Color { get }
    var warning: Color { get }
}

// MARK: - Dark Theme Implementation
struct SonexDarkTheme: ColorProviding {
    let primary: Color = .sonexAccent
    let background: Color = .sonexBackground
    let surface: Color = .sonexSurface
    let textPrimary: Color = .sonexTextPrimary
    let textSecondary: Color = .sonexTextSecondary
    let success: Color = .sonexSuccess
    let error: Color = .sonexError
    let warning: Color = .sonexWarning
}

// MARK: - Dynamic Color Helpers
extension Color {
    /// Creates a color that adapts to light/dark modes
    static func sonexDynamic(light: Color, dark: Color) -> Color {
        return Color(UIColor { traitCollection in
            switch traitCollection.userInterfaceStyle {
            case .dark:
                return UIColor(dark)
            case .light:
                return UIColor(light)
            default:
                return UIColor(dark)
            }
        })
    }
}

// MARK: - Gradient Definitions
extension LinearGradient {
    /// Primary accent gradient (Neon).
    static let sonexAccentGradient = LinearGradient(
        colors: [.sonexAccentLight, .sonexAccent],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    /// Secondary gradient (Spicy → Wine), for the + button and retro highlights.
    static let sonexSecondaryGradient = LinearGradient(
        colors: [.sonexSecondary, .sonexWine],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    /// Background gradient for overlays: Espresso fading into a Wine glow.
    static let sonexBackgroundGradient = LinearGradient(
        colors: [.sonexBackground, .sonexSurface, Color.sonexWine.opacity(0.55)],
        startPoint: .top,
        endPoint: .bottom
    )

    /// Glass effect gradient
    static let sonexGlassGradient = LinearGradient(
        colors: [
            Color.sonexMilk.opacity(0.2),
            Color.sonexMilk.opacity(0.1),
            Color.clear
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

// MARK: - Color Extensions for SwiftUI
extension ShapeStyle where Self == Color {
    static var sonexAccent: Color { Color.sonexAccent }
    static var sonexMilk: Color { Color.sonexMilk }
    static var sonexTextPrimary: Color { Color.sonexTextPrimary }
    static var sonexSurface: Color { Color.sonexSurface }
}

// MARK: - Avatar color

extension Color {
    /// Retro avatar palette: warm, muted, readable with Espresso initials.
    private static let avatarPalette: [Color] = [
        sonexNeon, hex(0xE3A130), hex(0xD8432F), hex(0x9C9A44),
        hex(0x7FA7B5), hex(0xC27B95), hex(0xE07A4F), sonexMilk
    ]

    /// A user's avatar color: the same on every launch and every screen.
    /// (`hashValue` is randomized per launch, and `abs(Int.min)` traps.)
    static func avatar(for userId: String) -> Color {
        let sum = userId.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7fffffff }
        return avatarPalette[sum % avatarPalette.count]
    }
}

// MARK: - UIKit chrome

enum SonexTheme {
    /// Navigation bars, segmented controls, lists, switches and alerts drawn
    /// by UIKit pick up the palette too. Call once at launch.
    @MainActor
    static func applyUIKitAppearance() {
        let milk = UIColor(Color.sonexMilk)
        let background = UIColor(Color.sonexBackground)

        let nav = UINavigationBarAppearance()
        nav.configureWithDefaultBackground()
        nav.backgroundColor = background.withAlphaComponent(0.85)
        nav.titleTextAttributes = [.foregroundColor: milk]
        nav.largeTitleTextAttributes = [.foregroundColor: milk]
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav
        let navScrollEdge = UINavigationBarAppearance()
        navScrollEdge.configureWithTransparentBackground()
        navScrollEdge.titleTextAttributes = [.foregroundColor: milk]
        navScrollEdge.largeTitleTextAttributes = [.foregroundColor: milk]
        UINavigationBar.appearance().scrollEdgeAppearance = navScrollEdge

        let segmented = UISegmentedControl.appearance()
        segmented.selectedSegmentTintColor = UIColor(Color.sonexWine)
        segmented.backgroundColor = UIColor(Color.sonexSurface)
        segmented.setTitleTextAttributes([.foregroundColor: milk], for: .selected)
        segmented.setTitleTextAttributes([.foregroundColor: milk.withAlphaComponent(0.7)], for: .normal)

        UISwitch.appearance().onTintColor = UIColor(Color.sonexAccent)
        UIPageControl.appearance().currentPageIndicatorTintColor = UIColor(Color.sonexAccent)
    }
}

// MARK: - Backdrop

/// The screen background: Espresso with a faint Wine glow at the top and an
/// Olive haze at the bottom, for the retro feel without lifting contrast.
struct SonexBackdrop: View {
    var body: some View {
        ZStack {
            Color.sonexBackground
            RadialGradient(colors: [Color.sonexWine.opacity(0.55), .clear],
                           center: .topTrailing, startRadius: 0, endRadius: 520)
            RadialGradient(colors: [Color.sonexOlive.opacity(0.28), .clear],
                           center: .bottomLeading, startRadius: 0, endRadius: 460)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}
