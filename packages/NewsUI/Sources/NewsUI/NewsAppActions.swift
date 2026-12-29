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
    func openNews(_ peerId: EnginePeer.Id, _ recommendation: EngineFeedRecommendation?, _ translation: (from: String, to: String)?, at messageId: EngineMessage.Id? = nil) {
        let canPresent = mainShell?.newsChannelNavigationGuard()
        var focus = ChatFocusTarget(messageId: messageId)
        focus?.cachedAnchor = true
        openChat(.peer(peerId), focus: focus, additional: canPresent != nil, news: (recommendation, translation), canPresent: canPresent)
    }

    func openNewsComments(_ post: EngineMessage.Id) { AppActions.perform(.chatOpenComments, self, (post, mainShell?.newsChannelNavigationGuard())) }
}

public extension AppAction {
    static var newsDrawnImageSource: AppAction<Void, LoomImageSource> { .init("news.drawnImageSource") }
    static var newsMakePostContent: AppAction<(Message, CGFloat, CGFloat, (EngineMessage.Id, EngineFeedAction) -> Void, (EnginePeer.Id, EngineMessage.Id?) -> Void), NewsNativePostContent?> { .init("news.makePostContent") }
}

struct NewsReactionLanding {
    let window: PlatformWindow
    let reaction: MessageReaction.Reaction
    let icon: NSRect
    let from: NSRect?
    let conceal: (Bool) -> Void
    let landed: () -> Void
}
