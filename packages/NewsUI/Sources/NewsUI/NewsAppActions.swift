import ChatModeTypes
import Foundation
import PlatformServices
import Postbox
import TelegramContext
import TelegramCore
import TelegramUtils
import LoomUI

public extension AppAction where Input == Void, Output == (() -> Bool)? {
    static var newsNavigationGuard: Self { .init("news.navigationGuard") }
}

extension AccountContextProtocol {
    func openNews(_ peerId: PeerId, _ recommendation: EngineFeedRecommendation?, _ translation: (from: String, to: String)?, at messageId: MessageId? = nil) {
        let canPresent = AppActions.perform(.newsNavigationGuard, self, ()) ?? nil
        var focus = ChatFocusTarget(messageId: messageId)
        focus?.cachedAnchor = true
        openChat(.peer(peerId), focus: focus, additional: canPresent != nil, news: (recommendation, translation), canPresent: canPresent)
    }
}

public extension AppAction where Input == Void, Output == LoomImageSource {
    static var newsDrawnImageSource: Self { .init("news.drawnImageSource") }
}

public extension AppAction where Input == MessageId, Output == Void {
    static var newsOpenComments: Self { .init("news.openComments") }
}

public extension AppAction where Input == (Message, CGFloat, CGFloat, (MessageId, EngineFeedAction) -> Void, (PeerId, MessageId?) -> Void), Output == NewsNativePostContent? {
    static var newsMakePostContent: Self { .init("news.makePostContent") }
}

public extension AppAction where Input == ([ContextReaction], (MessageReaction.Reaction, NSRect?) -> Void), Output == LoomMenuPresenter.TopPanel? {
    static var newsReactionsPanel: Self { .init("news.reactionsPanel") }
}

public struct NewsReactionLanding {
    public let window: PlatformWindow
    public let reaction: MessageReaction.Reaction
    public let icon: NSRect
    public let from: NSRect?
    public let conceal: (Bool) -> Void
    public let landed: () -> Void
}

public extension AppAction where Input == NewsReactionLanding, Output == Void {
    static var newsReactionEffect: Self { .init("news.reactionEffect") }
}
