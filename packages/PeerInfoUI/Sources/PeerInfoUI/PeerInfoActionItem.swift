import Cocoa
import TGUIKit
import LocalAnimations
import LoomUI

public struct SubActionItem {
    public let text: String
    public let destruct: Bool
    public let action: () -> Void
    public let animation: LocalAnimatedSticker
    public init(text: String, animation: LocalAnimatedSticker, destruct: Bool = false, action: @escaping () -> Void) {
        self.text = text
        self.animation = animation
        self.action = action
        self.destruct = destruct
    }
}

public final class ActionItem {
    public static let actionItemWidth: CGFloat = 125
    public static func actionItemInsetWidth(isColorfull: Bool) -> CGFloat {
        return isColorfull ? 12 : 20
    }

    public let text: String
    public let destruct: Bool
    public let image: CGImage
    public let action: () -> Void
    public let animation: LocalAnimatedSticker
    public let subItems: [SubActionItem]?

    let titleColor: NSColor
    let titleSize: NSSize
    public let size: NSSize

    public init(text: String, color: NSColor, image: CGImage, animation: LocalAnimatedSticker, destruct: Bool = false, action: @escaping () -> Void, subItems: [SubActionItem]? = nil) {
        self.text = text
        self.image = image.highlight(color: color)
        self.action = action
        self.animation = animation
        self.subItems = subItems
        self.destruct = destruct
        self.titleColor = color
        let title = NSAttributedString.initialize(string: text, color: color, font: .normal(.text))
        let width = ActionItem.actionItemWidth
        self.titleSize = TextSystem.shapeAttributedText(title, maxWidth: width, alignment: .center)?.size ?? .zero
        self.size = NSMakeSize(width, image.backingSize.height + titleSize.height + 10)
    }
}
