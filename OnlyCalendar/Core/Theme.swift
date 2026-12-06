import SwiftUI
import UIKit

enum Theme {
    // MARK: Asset Colors
    static let accent = Color("AccentColor")
    static let background = Color("background")
    static let surface = Color("foreground")
    static let text = Color("background_font")
    static let hintText = Color("hint_font")
    static let lunarPill = Color("hint_lunar")
    static let monthBadge = Color("hint_month")
    static let restDay = Color("day_rest")
    static let workDay = Color("day_work")

    // MARK: Semantic Colors
    static let taskDone = workDay
    static let taskRemaining = Color.adaptive(
        light: UIColor(red: 0.965, green: 0.796, blue: 0.490, alpha: 1.0), // Warm apricot amber
        dark: UIColor(red: 0xC2 / 255.0, green: 0x8A / 255.0, blue: 0.0, alpha: 0.95)
    )
    static let selectedFill = Color.adaptive(
        light: UIColor(red: 0xCE / 255.0, green: 0x6B / 255.0, blue: 0x65 / 255.0, alpha: 0.10),
        dark: UIColor.white.withAlphaComponent(0.107)
    )
    static let selectedStroke = Color.adaptive(
        light: UIColor(red: 0xCE / 255.0, green: 0x6B / 255.0, blue: 0x65 / 255.0, alpha: 0.45),
        dark: UIColor(named: "foreground")?.withAlphaComponent(0.9) ?? UIColor.white.withAlphaComponent(0.25)
    )
    static let detailCardBackground = Color.adaptive(
        light: UIColor.white,
        dark: UIColor(red: 0x46 / 255.0, green: 0x47 / 255.0, blue: 0x4A / 255.0, alpha: 1.0)
    )
    static let detailCardBorder = Color.adaptive(
        light: UIColor.black.withAlphaComponent(0.08),
        dark: UIColor.clear
    )
}

extension Color {
    init(hex: UInt, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha
        )
    }

    static func adaptive(light: UIColor, dark: UIColor) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }
}
