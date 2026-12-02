import Foundation
import Cocoa
import TGUIKit

struct QrStudioGlassAppearance: Equatable {
    let tintColor: NSColor

    var isDark: Bool {
        return self.tintColor.lightness <= 0.8
    }

    var iconColor: NSColor {
        return self.isDark ? .white : .black
    }
}

enum QrStudioGlass {
    static func appearance(for backdrop: QrStudioBackdrop) -> QrStudioGlassAppearance {
        let background: QrStudioColor
        switch backdrop {
        case let .gift(gift):
            background = QrStudioColor.mix(gift.outer, gift.inner, 0.1)
        case let .theme(theme) where !theme.colors.isEmpty:
            let count = CGFloat(theme.colors.count)
            background = QrStudioColor(
                theme.colors.reduce(0) { $0 + $1.r } / count,
                theme.colors.reduce(0) { $0 + $1.g } / count,
                theme.colors.reduce(0) { $0 + $1.b } / count
            )
        default:
            background = backdrop.baseColor
        }
        let blend: CGFloat = background.nsColor.lightness > 0.8 ? 1 : 0
        func overlay(_ channel: CGFloat) -> CGFloat {
            let value = channel < 0.5 ? 2 * channel * blend : 1 - 2 * (1 - channel) * (1 - blend)
            return channel + (max(0, min(1, value)) - channel) * 0.25
        }
        return QrStudioGlassAppearance(tintColor: NSColor(srgbRed: overlay(background.r), green: overlay(background.g), blue: overlay(background.b), alpha: 1))
    }
}
