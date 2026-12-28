import AppAnalytics
import ChatModeTypes
import Postbox
import TelegramContext
import TelegramCore
import TelegramUtils

public enum PremiumAppActions {
    public static func openLinkObserved(_ context: any AccountContextProtocol, _ url: String, _ openInfo: @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void, analyticsContext: AnalyticsContext) {
        analyticsContext.withPresentation {
            context.openLink(url, analyticsContext: analyticsContext) { peerId, isChat, messageId, action in
                analyticsContext.restricting(peerId: peerId).withPresentation { openInfo(peerId, isChat, messageId, action) }
            }
        }
    }

    public static func openChatObserved(_ context: any AccountContextProtocol, _ peerId: PeerId, _ action: ChatInitialAction?, analyticsContext inheritedContext: AnalyticsContext) {
        let restricted = inheritedContext.restricting(peerId: peerId)
        restricted.withPresentation { context.openChat(.peer(peerId), action: action, reuse: .back, analyticsContext: restricted) }
    }
}
