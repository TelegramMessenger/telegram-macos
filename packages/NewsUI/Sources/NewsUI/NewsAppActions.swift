import Cocoa
import Postbox
import TelegramContext
import TelegramCore
import TelegramUtils
import LoomUI

public extension AppAction where Input == (MessageId, EngineFeedRecommendation?), Output == Void {
    static var newsOpenMessage: Self { .init("news.openMessage") }
}

public extension AppAction where Input == (TelegramMediaFile, Message), Output == Void {
    static var newsQuickLook: Self { .init("news.quickLook") }
}

public extension AppAction where Input == Void, Output == LoomImageSource {
    static var newsDrawnImageSource: Self { .init("news.drawnImageSource") }
}

public extension AppAction where Input == (MessageId, () -> Void), Output == Void {
    static var newsSendStarsReaction: Self { .init("news.sendStarsReaction") }
}

public extension AppAction where Input == MessageId, Output == Void {
    static var newsStarReactionsSheet: Self { .init("news.starReactionsSheet") }
}

public extension AppAction where Input == (PeerId, EngineFeedRecommendation?), Output == Void {
    static var newsOpenPeer: Self { .init("news.openPeer") }
}

public extension AppAction where Input == (Message, CGFloat, CGFloat, (MessageId, EngineFeedAction) -> Void, (PeerId, MessageId?) -> Void), Output == NewsNativePostContent? {
    static var newsMakePostContent: Self { .init("news.makePostContent") }
}

public extension AppAction where Input == ([Media], Message, Int, (Int) -> NSView?, (Int32) -> Void), Output == Void {
    static var newsOpenGallery: Self { .init("news.openGallery") }
}

public extension AppAction where Input == ([MessageId], () -> Void), Output == Void {
    static var newsForward: Self { .init("news.forward") }
}

public extension AppAction where Input == (URL, NSView, () -> Void), Output == Void {
    static var newsShareExternally: Self { .init("news.shareExternally") }
}

public extension AppAction where Input == MessageId, Output == Void {
    static var newsOpenComments: Self { .init("news.openComments") }
}

public extension AppAction where Input == ([ContextReaction], (MessageReaction.Reaction, NSRect?) -> Void), Output == LoomMenuPresenter.TopPanel? {
    static var newsReactionsPanel: Self { .init("news.reactionsPanel") }
}

public struct NewsReactionLanding {
    public let window: NSWindow
    public let reaction: MessageReaction.Reaction
    public let icon: NSRect
    public let from: NSRect?
    public let conceal: (Bool) -> Void
    public let landed: () -> Void
}

public extension AppAction where Input == NewsReactionLanding, Output == Void {
    static var newsReactionEffect: Self { .init("news.reactionEffect") }
}
