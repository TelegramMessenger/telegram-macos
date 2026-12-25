import ChatModeTypes
import FeatureNavigation
import Foundation
import PlatformServices
import Postbox
import TelegramContext
import TelegramCore
import TelegramUtils
import LoomUI

extension AccountContextProtocol {
    func openNews(_ peerId: PeerId, _ recommendation: EngineFeedRecommendation?, _ translation: (from: String, to: String)?, at messageId: MessageId? = nil) {
        let canPresent = mainShell?.newsChannelNavigationGuard()
        var focus = ChatFocusTarget(messageId: messageId)
        focus?.cachedAnchor = true
        openChat(.peer(peerId), focus: focus, additional: canPresent != nil, news: (recommendation, translation), canPresent: canPresent)
    }

    func openNewsComments(_ post: MessageId) { AppActions.perform(.chatOpenComments, self, (post, mainShell?.newsChannelNavigationGuard())) }
}

public extension AppAction where Input == Void, Output == LoomImageSource {
    static var newsDrawnImageSource: Self { .init("news.drawnImageSource") }
}

public extension AppAction where Input == (Message, CGFloat, CGFloat, (MessageId, EngineFeedAction) -> Void, (PeerId, MessageId?) -> Void), Output == NewsNativePostContent? {
    static var newsMakePostContent: Self { .init("news.makePostContent") }
}

struct NewsReactionLanding {
    let window: PlatformWindow
    let reaction: MessageReaction.Reaction
    let icon: NSRect
    let from: NSRect?
    let conceal: (Bool) -> Void
    let landed: () -> Void
}
