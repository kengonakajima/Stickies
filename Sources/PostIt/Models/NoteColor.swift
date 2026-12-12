import SwiftUI
import AppKit

enum NoteColor: String, CaseIterable, Codable, Sendable {
    case yellow
    case red
    case pink
    case blue
    case green
    case purple
    case white

    var displayName: String {
        switch self {
        case .yellow: "Yellow"
        case .red:    "Red"
        case .pink:   "Pink"
        case .blue:   "Blue"
        case .green:  "Green"
        case .purple: "Purple"
        case .white:  "White"
        }
    }

    /// Main sticky note paper color
    var backgroundColor: Color {
        Color(nsColor: nsBackgroundColor)
    }

    var nsBackgroundColor: NSColor {
        switch self {
        case .yellow: NSColor(calibratedRed: 1.00, green: 0.96, blue: 0.72, alpha: 1.0)
        case .red:    NSColor(calibratedRed: 1.00, green: 0.78, blue: 0.78, alpha: 1.0)
        case .pink:   NSColor(calibratedRed: 1.00, green: 0.87, blue: 0.90, alpha: 1.0)
        case .blue:   NSColor(calibratedRed: 0.84, green: 0.93, blue: 1.00, alpha: 1.0)
        case .green:  NSColor(calibratedRed: 0.85, green: 0.96, blue: 0.85, alpha: 1.0)
        case .purple: NSColor(calibratedRed: 0.92, green: 0.88, blue: 1.00, alpha: 1.0)
        case .white:  NSColor(calibratedRed: 0.97, green: 0.97, blue: 0.96, alpha: 1.0)
        }
    }

    /// Slightly darker header bar color
    var headerColor: Color {
        switch self {
        case .yellow: Color(red: 0.97, green: 0.90, blue: 0.56)
        case .red:    Color(red: 0.96, green: 0.62, blue: 0.62)
        case .pink:   Color(red: 0.97, green: 0.78, blue: 0.83)
        case .blue:   Color(red: 0.74, green: 0.87, blue: 0.98)
        case .green:  Color(red: 0.75, green: 0.91, blue: 0.76)
        case .purple: Color(red: 0.85, green: 0.79, blue: 0.97)
        case .white:  Color(red: 0.91, green: 0.91, blue: 0.90)
        }
    }

    /// Accent color for checkboxes and active indicators
    var accentColor: Color {
        switch self {
        case .yellow: Color(red: 0.68, green: 0.49, blue: 0.05)
        case .red:    Color(red: 0.76, green: 0.14, blue: 0.14)
        case .pink:   Color(red: 0.75, green: 0.23, blue: 0.40)
        case .blue:   Color(red: 0.14, green: 0.42, blue: 0.72)
        case .green:  Color(red: 0.17, green: 0.52, blue: 0.25)
        case .purple: Color(red: 0.42, green: 0.25, blue: 0.68)
        case .white:  Color(red: 0.28, green: 0.28, blue: 0.30)
        }
    }

    /// Swatch color for color picker dots
    var swatchColor: Color {
        switch self {
        case .yellow: Color(red: 0.98, green: 0.85, blue: 0.35)
        case .red:    Color(red: 0.92, green: 0.34, blue: 0.34)
        case .pink:   Color(red: 0.96, green: 0.66, blue: 0.74)
        case .blue:   Color(red: 0.58, green: 0.80, blue: 0.98)
        case .green:  Color(red: 0.60, green: 0.86, blue: 0.62)
        case .purple: Color(red: 0.74, green: 0.64, blue: 0.95)
        case .white:  Color(red: 0.92, green: 0.92, blue: 0.91)
        }
    }
}
