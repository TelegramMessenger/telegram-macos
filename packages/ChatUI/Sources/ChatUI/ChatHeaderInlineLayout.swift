import Foundation
import CoreGraphics

struct ChatHeaderInlineLayout {
    struct Frames: Equatable {
        var accessory: CGRect?
        var pinned: CGRect?
    }

    static let minimumAccessoryWidth: CGFloat = 320
    static let minimumTitleBesidePluginButton: CGFloat = 136

    static func pluginButtonReserve(buttonWidth: CGFloat, available: CGFloat, spacing: CGFloat) -> CGFloat {
        available >= buttonWidth + minimumTitleBesidePluginButton ? buttonWidth + spacing : 0
    }
    static let minimumSearchAccessoryWidth: CGFloat = 480
    private static let minimumTitleWidth: CGFloat = 220

    static func canFitAccessory(in available: CGRect, spacing: CGFloat) -> Bool {
        available.width - minimumTitleWidth - spacing >= minimumAccessoryWidth
    }

    static func accessoryFrame(in available: CGRect, preferredTitleWidth: CGFloat, spacing: CGFloat) -> CGRect? {
        let titleWidth = min(260, max(minimumTitleWidth, preferredTitleWidth))
        let accessoryWidth = available.width - titleWidth - spacing
        guard accessoryWidth >= minimumAccessoryWidth else {
            return nil
        }
        return CGRect(x: available.minX + titleWidth + spacing, y: available.minY, width: accessoryWidth, height: available.height)
    }

    static func pinnedFrame(in available: CGRect, preferredTitleWidth: @autoclosure () -> CGFloat?, spacing: CGFloat) -> CGRect? {
        let minimumPinnedWidth: CGFloat = 280
        guard available.width >= 260 + spacing + minimumPinnedWidth else { return nil }
        let maxTitleWidth = available.width - spacing - minimumPinnedWidth
        let titleWidth = min(maxTitleWidth, preferredTitleWidth() ?? maxTitleWidth)
        let width = available.width - spacing - titleWidth
        return CGRect(x: available.maxX - width, y: available.minY, width: width, height: available.height)
    }
}
