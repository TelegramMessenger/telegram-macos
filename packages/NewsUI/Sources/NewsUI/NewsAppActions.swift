import Cocoa
import Postbox
import TelegramContext
import TelegramCore

public extension AppAction where Input == (MessageId, EngineFeedRecommendation?), Output == Void {
    static var newsOpenMessage: Self { .init("news.openMessage") }
}

public extension AppAction where Input == (PeerId, EngineFeedRecommendation?), Output == Void {
    static var newsOpenPeer: Self { .init("news.openPeer") }
}

public extension AppAction where Input == (Message, CGFloat, (MessageId, EngineFeedAction) -> Void, (PeerId, MessageId?) -> Void), Output == NewsNativePostContent? {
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
