import AppAnalytics
import ChatModeTypes
import TelegramContext
import TelegramCore
import TelegramUtils

public enum PremiumAppActions {
    public static func openLinkObserved(_ context: any AccountContextProtocol, _ url: String, _ openInfo: @escaping (EnginePeer.Id, Bool, EngineMessage.Id?, ChatInitialAction?) -> Void, analyticsContext: AnalyticsContext) {
        analyticsContext.withPresentation {
            context.openLink(url, analyticsContext: analyticsContext) { peerId, isChat, messageId, action in
                analyticsContext.restricting(peerId: peerId).withPresentation { openInfo(peerId, isChat, messageId, action) }
            }
        }
    }

    public static func openChatObserved(_ context: any AccountContextProtocol, _ peerId: EnginePeer.Id, _ action: ChatInitialAction?, analyticsContext inheritedContext: AnalyticsContext) {
        let restricted = inheritedContext.restricting(peerId: peerId)
        restricted.withPresentation { context.openChat(.peer(peerId), action: action, reuse: .back, analyticsContext: restricted) }
    }
}
