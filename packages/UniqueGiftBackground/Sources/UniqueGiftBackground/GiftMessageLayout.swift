import Cocoa
import TelegramCore
import TGUIKit

public struct GiftMessageLayout {
    public static let avatarSize: CGFloat = 20
    public static let avatarSpacing: CGFloat = 6
    public static let tailWidth: CGFloat = 6
    public static let topSpacing: CGFloat = 4
    public static let bottomSpacing: CGFloat = 10
    public static let insets = NSEdgeInsets(top: 5, left: 10, bottom: 5, right: 10)

    public let peer: EnginePeer?
    public let text: TextViewLayout
    public let minimumBubbleWidth: CGFloat
    public let minimumBubbleHeight: CGFloat

    public init(peer: EnginePeer?, text: TextViewLayout, minimumBubbleWidth: CGFloat = 0, minimumBubbleHeight: CGFloat = GiftMessageLayout.avatarSize) {
        self.peer = peer
        self.text = text
        self.minimumBubbleWidth = minimumBubbleWidth
        self.minimumBubbleHeight = minimumBubbleHeight
    }

    public var bubbleSize: NSSize {
        let width = GiftMessageLayout.tailWidth + GiftMessageLayout.insets.left + text.layoutSize.width + GiftMessageLayout.insets.right
        let height = GiftMessageLayout.insets.top + text.layoutSize.height + GiftMessageLayout.insets.bottom
        return NSMakeSize(max(width, minimumBubbleWidth), max(height, minimumBubbleHeight))
    }

    public var size: NSSize {
        let bubble = bubbleSize
        return NSMakeSize(GiftMessageLayout.avatarSize + GiftMessageLayout.avatarSpacing + bubble.width, bubble.height)
    }

    public var height: CGFloat {
        return GiftMessageLayout.topSpacing + size.height + GiftMessageLayout.bottomSpacing
    }

    public func makeSize(width: CGFloat) {
        let inset = GiftMessageLayout.avatarSize + GiftMessageLayout.avatarSpacing + GiftMessageLayout.tailWidth + GiftMessageLayout.insets.left + GiftMessageLayout.insets.right
        text.measure(width: width - inset)
    }
}
