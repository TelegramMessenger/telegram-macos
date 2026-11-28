import Cocoa
import TGUIKit
import TelegramCore
import TelegramContext
import TelegramTheme
import GeneralRows
import AvatarUI

public struct GiftMessage {
    public static let avatarSize: CGFloat = 20
    public static let avatarSpacing: CGFloat = 6
    static let wishAvatarSize: CGFloat = 22
    public static let tailWidth: CGFloat = 6
    public static let topSpacing: CGFloat = 4
    public static let bottomSpacing: CGFloat = 10
    public static let insets = NSEdgeInsets(top: 5, left: 10, bottom: 5, right: 10)

    public let peer: EnginePeer?
    public let text: TextViewLayout
    public let minimumBubbleWidth: CGFloat
    public let minimumBubbleHeight: CGFloat

    public init(peer: EnginePeer?, text: TextViewLayout, minimumBubbleWidth: CGFloat = 0, minimumBubbleHeight: CGFloat = GiftMessage.avatarSize) {
        self.peer = peer
        self.text = text
        self.minimumBubbleWidth = minimumBubbleWidth
        self.minimumBubbleHeight = minimumBubbleHeight
    }

    public var bubbleSize: NSSize {
        let width = GiftMessage.tailWidth + GiftMessage.insets.left + text.layoutSize.width + GiftMessage.insets.right
        let height = GiftMessage.insets.top + text.layoutSize.height + GiftMessage.insets.bottom
        return NSMakeSize(max(width, minimumBubbleWidth), max(height, minimumBubbleHeight))
    }

    public var size: NSSize {
        let bubble = bubbleSize
        return NSMakeSize(GiftMessage.avatarSize + GiftMessage.avatarSpacing + bubble.width, bubble.height)
    }

    var wishPreviewSize: NSSize {
        let bubble = bubbleSize
        return NSMakeSize(Self.wishAvatarSize + bubble.width, bubble.height)
    }

    public var height: CGFloat {
        return GiftMessage.topSpacing + size.height + GiftMessage.bottomSpacing
    }

    public func makeSize(width: CGFloat) {
        let inset = GiftMessage.avatarSize + GiftMessage.avatarSpacing + GiftMessage.tailWidth + GiftMessage.insets.left + GiftMessage.insets.right
        text.measure(width: width - inset)
    }
}

public final class GiftMessageView : View {

    private static let bubble: (CGImage, NSEdgeInsets) = messageBubbleImageModern(incoming: true, fillColor: NSColor.white.withAlphaComponent(0.15), strokeColor: .clear, neighbors: .none)

    private static let wishBubble: (CGImage, NSEdgeInsets) = {
        let color = NSColor.white.withAlphaComponent(0.15).cgColor
        let path: StaticString = "M6,17.5 C6,7.83289181 13.8350169,0 23.5,0 C33.1671082,0 41,7.83501688 41,17.5 C41,27.1671082 33.1649831,35 23.5,35 C19.2941198,35 15.4354328,33.5169337 12.4179496,31.0453367 C9.05531719,34.9894816 -2.41102995e-08,35 0,35 C5.972003,31.5499861 6,26.8616169 6,26.8616169 L6,17.5 L6,17.5 "
        let image = generateImage(NSSize(width: 42, height: 36), contextGenerator: { size, context in
            context.clear(size.bounds)
            context.translateBy(x: 0.5, y: size.height - 0.5)
            context.scaleBy(x: 1, y: -1)
            context.setFillColor(color)
            context.setStrokeColor(color)
            context.setLineWidth(1)
            try? drawSvgPath(context, path: path)
            context.strokePath()
            try? drawSvgPath(context, path: path)
            context.fillPath()
        })!
        return (image, NSEdgeInsets(top: 18, left: 25, bottom: 17, right: 16))
    }()

    private let isWishPreview: Bool
    private let bubbleView = SImageView()
    private let textView = InteractiveTextView()
    private let avatar = AvatarControl(font: .avatar(6))

    public required convenience init(frame frameRect: NSRect) {
        self.init(frame: frameRect, isWishPreview: false)
    }

    init(frame frameRect: NSRect, isWishPreview: Bool) {
        self.isWishPreview = isWishPreview
        super.init(frame: frameRect)

        let avatarSize = isWishPreview ? GiftMessage.wishAvatarSize : GiftMessage.avatarSize
        avatar.setFrameSize(NSMakeSize(avatarSize, avatarSize))
        avatar.userInteractionEnabled = false

        textView.userInteractionEnabled = false

        addSubview(avatar)
        addSubview(bubbleView)
        addSubview(textView)

        self.userInteractionEnabled = false
        self.isEventLess = true

        bubbleView.data = isWishPreview ? Self.wishBubble : Self.bubble
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func set(message: GiftMessage, context: any AccountContextProtocol, animated: Bool, openPeer: (() -> Void)? = nil) {
        textView.set(text: message.text, context: context)
        avatar.setPeer(account: context.account, peer: message.peer?._asPeer(), size: isWishPreview ? avatar.frame.size : nil)
        avatar.removeAllHandlers()
        avatar.userInteractionEnabled = openPeer != nil
        if let openPeer {
            avatar.set(handler: { _ in
                openPeer()
            }, for: .Click)
        }
        needsLayout = true
    }

    public override func layout() {
        super.layout()
        self.updateLayout(size: self.frame.size, transition: .immediate)
    }

    public func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        typealias Metrics = GiftMessage

        let avatarFrame = NSMakeRect(isWishPreview ? 1 : 0, size.height - avatar.frame.height - (isWishPreview ? 2 : 0), avatar.frame.width, avatar.frame.height)
        transition.updateFrame(view: avatar, frame: avatarFrame)

        let bubbleX = avatar.frame.width + (isWishPreview ? 0 : Metrics.avatarSpacing)
        let bubbleFrame = NSMakeRect(bubbleX, 0, size.width - bubbleX, size.height)
        transition.updateFrame(view: bubbleView, frame: bubbleFrame.offsetBy(dx: isWishPreview ? -3 : 0, dy: 0))

        let bubbleBodyX = bubbleX + (isWishPreview ? 0 : Metrics.tailWidth)
        let bubbleBodyWidth = size.width - bubbleBodyX
        let textX = floorToScreenPixels(System.backingScale, bubbleBodyX + (bubbleBodyWidth - textView.frame.width) / 2)
        let textOrigin = NSMakePoint(textX, floorToScreenPixels(System.backingScale, (size.height - textView.frame.height) / 2))
        transition.updateFrame(view: textView, frame: CGRect(origin: textOrigin, size: textView.frame.size))
    }
}
