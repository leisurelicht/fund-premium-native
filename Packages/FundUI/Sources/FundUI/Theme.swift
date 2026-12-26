import FundCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// 源小程序的视觉语言，补充了深色模式与「增强对比度」取值。
public enum Theme {
    public static let accent = Color(light: 0x4C6EF5, dark: 0x7C95FF)
    public static let page = Color(light: 0xFBFBFD, dark: 0x121216)
    public static let title = Color(light: 0x2D2D3A, dark: 0xF2F2F7)

    static let card = Color(light: 0xFFFFFF, dark: 0x1E1E26)
    static let cardPressed = Color(light: 0xF8F9FC, dark: 0x282832)
    static let textPrimary = Color(light: 0x1E1E2E, dark: 0xF2F2F7)
    static let textSecondary = Color(light: 0x9CA3AF, dark: 0x9CA3AF, lightContrast: 0x4B5563, darkContrast: 0xD1D5DB)
    static let textTertiary = Color(light: 0xB0B5C0, dark: 0x848A97, lightContrast: 0x5B6270, darkContrast: 0xC4C8D0)
    static let neutral = Color(light: 0x6B7280, dark: 0xA6ACB9, lightContrast: 0x374151, darkContrast: 0xE5E7EB)
    static let border = Color(light: 0xF0F0F3, dark: 0x2D2D38, lightContrast: 0x9CA3AF, darkContrast: 0x7C828F)
    static let divider = Color(light: 0xF2F4F8, dark: 0x2C2C36)
    static let segment = Color(light: 0xF1F2F6, dark: 0x24242D)
    static let segmentActive = Color(light: 0xFFFFFF, dark: 0x3A3A47)
    static let chip = Color(light: 0xF0F2F8, dark: 0x2C2C37)
    static let note = Color(light: 0xF8F9FC, dark: 0x1A1A21)
    static let plot = Color(light: 0xFAFBFD, dark: 0x18181E)
    static let grid = Color(light: 0xF0F2F8, dark: 0x2A2A34)
    static let zeroLine = Color(light: 0xDDE1E8, dark: 0x50505E)

    // 红涨绿跌，深色模式只提亮，不改变含义。
    static let up = Color(light: 0xE8453C, dark: 0xFF6B61, lightContrast: 0xB91C1C, darkContrast: 0xFF9A93)
    static let down = Color(light: 0x1CAD6D, dark: 0x3DD68C, lightContrast: 0x0B6B41, darkContrast: 0x7DEBB5)
    static let mild = Color(light: 0xF06B32, dark: 0xFF9457, lightContrast: 0xB23F0C, darkContrast: 0xFFB48A)
    static let limited = Color(light: 0xF0883A, dark: 0xFFAA5C, lightContrast: 0xA3500B, darkContrast: 0xFFC48F)
    static let warning = Color(light: 0xF76707, dark: 0xFF922B)

    static let upFill = Color(light: 0xFFF1F0, dark: 0x3A2220)
    static let downFill = Color(light: 0xEDF9F3, dark: 0x17321F)
    static let mildFill = Color(light: 0xFFF6EE, dark: 0x3A2A1C)
    static let warningFill = Color(light: 0xFFF0E6, dark: 0x3A2A1C)
}

extension Color {
    init(light: UInt32, dark: UInt32, lightContrast: UInt32? = nil, darkContrast: UInt32? = nil) {
        func pick(isDark: Bool, isHighContrast: Bool) -> UInt32 {
            if isDark { return isHighContrast ? darkContrast ?? dark : dark }
            return isHighContrast ? lightContrast ?? light : light
        }
        #if canImport(UIKit)
        self.init(uiColor: UIColor { traits in
            UIColor(hex: pick(
                isDark: traits.userInterfaceStyle == .dark,
                isHighContrast: traits.accessibilityContrast == .high
            ))
        })
        #else
        self.init(nsColor: NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [
                .aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua,
            ])
            return NSColor(hex: pick(
                isDark: match == .darkAqua || match == .accessibilityHighContrastDarkAqua,
                isHighContrast: match == .accessibilityHighContrastAqua || match == .accessibilityHighContrastDarkAqua
            ))
        })
        #endif
    }
}

#if canImport(UIKit)
private typealias PlatformColor = UIColor
#else
private typealias PlatformColor = NSColor
#endif

private extension PlatformColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

/// iOS 使用 Dynamic Type 文本样式；macOS 的同名样式偏小，按弹窗密度单独取值。
enum FundFont {
    #if os(macOS)
    static let title = Font.system(size: 17, weight: .heavy)
    static let hero = Font.system(size: 28, weight: .heavy).monospacedDigit()
    static let price = Font.system(size: 19, weight: .heavy).monospacedDigit()
    static let name = Font.system(size: 14, weight: .bold)
    static let section = Font.system(size: 13, weight: .bold)
    static let value = Font.system(size: 13, weight: .bold).monospacedDigit()
    static let body = Font.system(size: 13)
    static let label = Font.system(size: 11).monospacedDigit()
    static let small = Font.system(size: 10).monospacedDigit()
    #else
    static let title = Font.title3.weight(.heavy)
    static let hero = Font.largeTitle.weight(.heavy).monospacedDigit()
    static let price = Font.title3.weight(.heavy).monospacedDigit()
    static let name = Font.subheadline.weight(.bold)
    static let section = Font.subheadline.weight(.bold)
    static let value = Font.subheadline.weight(.bold).monospacedDigit()
    static let body = Font.subheadline
    static let label = Font.caption.monospacedDigit()
    static let small = Font.caption2.monospacedDigit()
    #endif
}

extension ChangeTone {
    var color: Color {
        switch self {
        case .up: Theme.up
        case .down: Theme.down
        case .flat: Theme.neutral
        }
    }

    /// 价格无涨跌时使用主文字色。
    var priceColor: Color { self == .flat ? Theme.textPrimary : color }
}

extension PremiumTone {
    var color: Color {
        switch self {
        case .high: Theme.up
        case .mild: Theme.mild
        case .discount: Theme.down
        case .flat: Theme.neutral
        }
    }

    var fill: Color {
        switch self {
        case .high: Theme.upFill
        case .mild: Theme.mildFill
        case .discount: Theme.downFill
        case .flat: Theme.card
        }
    }
}

extension SubscriptionStatus {
    var color: Color {
        switch self {
        case .suspended: Theme.up
        case .limited: Theme.limited
        case .open: Theme.down
        }
    }

    var fill: Color {
        switch self {
        case .suspended: Theme.upFill
        case .limited: Theme.mildFill
        case .open: Theme.downFill
        }
    }
}
