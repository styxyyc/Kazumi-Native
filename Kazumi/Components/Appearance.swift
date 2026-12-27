import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

enum Accent: String, CaseIterable {
    case ocean, rose, indigo, orange

    var label: String {
        switch self {
        case .ocean: "海蓝"
        case .rose: "玫瑰"
        case .indigo: "靛蓝"
        case .orange: "暖橙"
        }
    }

    var color: Color {
        switch self {
        case .ocean: return .accentColor
        case .rose: return adaptive(light: 0xB92059, dark: 0xFF91B4)
        case .indigo: return adaptive(light: 0x4942B3, dark: 0xB2AFFF)
        case .orange: return adaptive(light: 0xAE4707, dark: 0xFFAF73)
        }
    }

    private func adaptive(light: UInt32, dark: UInt32) -> Color {
        #if os(iOS)
        Color(
            uiColor: UIColor { traits in
                let value = traits.userInterfaceStyle == .dark ? dark : light
                return UIColor(
                    red: CGFloat(value >> 16) / 255, green: CGFloat((value >> 8) & 255) / 255,
                    blue: CGFloat(value & 255) / 255, alpha: 1)
            })
        #else
        Color(nsColor: NSColor(name: nil) { appearance in
            let value = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(
                srgbRed: CGFloat(value >> 16) / 255, green: CGFloat((value >> 8) & 255) / 255,
                blue: CGFloat(value & 255) / 255, alpha: 1)
        })
        #endif
    }
}

extension EnvironmentValues {
    @Entry var kazumiTint: Color = .accentColor
}
