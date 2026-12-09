//
//  RetroPalette.swift
//  SonexShared
//
//  Colors for shared enums (post types, RSVP states), tuned to the app's dark
//  modern-retro theme (owner, Nov 20). Mid-tone, saturated colors so map pins
//  read on the dark map with a Milk icon, and type labels read on Espresso.
//  The app's full palette lives in DesignSystemColors.swift.
//

import SwiftUI

enum RetroPalette {
    static func hex(_ value: UInt32) -> Color {
        Color(red: Double((value >> 16) & 0xFF) / 255,
              green: Double((value >> 8) & 0xFF) / 255,
              blue: Double(value & 0xFF) / 255)
    }

    static let neon      = hex(0xC5D83F) // brand Neon
    static let spicy     = hex(0xC8352B) // brand Spicy, lifted for dark backgrounds
    static let mustard   = hex(0xD08A1E)
    static let olive     = hex(0x8A8833) // brand Olive, lifted
    static let teal      = hex(0x3F8A8F)
    static let berry     = hex(0xA8407A)
    static let ember     = hex(0xD6603A)
    static let dustyBlue = hex(0x5D7FA3)
    static let plum      = hex(0x7E5C99)
    static let jade      = hex(0x2F8F6E)
    static let alert     = hex(0xD8432F)
    static let gold      = hex(0xE3A130)
}
