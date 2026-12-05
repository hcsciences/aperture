import SwiftUI
import UIKit

/// The web app's palette (assets/css/app.css), as light and dark pairs. Everything on screen is
/// built from these; a color typed by hand elsewhere is a bug.
enum Palette {
    static let paper = Color(light: 0xF5F6F8, dark: 0x000000)
    static let surface = Color(light: 0xFFFFFF, dark: 0x121317)
    static let sunken = Color(light: 0xECEEF2, dark: 0x1C1E24)
    static let ink = Color(light: 0x1B1D22, dark: 0xF1F2F5)
    static let muted = Color(light: 0x6E7380, dark: 0x9BA1AD)
    static let line = Color(light: 0xE3E5EA, dark: 0x262932)
    static let action = Color(light: 0x2747E8, dark: 0x6F86FF)
    static let actionInk = Color(light: 0xFFFFFF, dark: 0x0A0B10)
    static let heart = Color(light: 0xE5243B, dark: 0xFF4D61)
    /// The date stamp's LED orange.
    static let stamp = Color(light: 0xFF5A1F, dark: 0xFF6A2B)
    static let ringPink = Color(hex: 0xFF2D7A)

    /// Unseen stories: the stamp-to-action ring, as on the web.
    static var storyRing: AngularGradient {
        AngularGradient(
            colors: [stamp, ringPink, action, stamp], center: .center, startAngle: .degrees(200),
            endAngle: .degrees(560))
    }
}

enum Space {
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255)
    }

    init(light: UInt32, dark: UInt32) {
        self.init(
            uiColor: UIColor { traits in
                let hex = traits.userInterfaceStyle == .dark ? dark : light
                return UIColor(
                    red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                    blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
            })
    }
}
