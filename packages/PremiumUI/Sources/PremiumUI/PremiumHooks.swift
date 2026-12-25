import AppAnalytics
import ChatModeTypes
import InAppSettings
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

public extension AppAction where Input == (PremiumValue, AnalyticsContext), Output == Void {
    static var premiumOpenBusinessFeature: Self { .init("premium.openBusinessFeature") }
}
public extension AppAction where Input == TelegramMediaFile, Output == Signal<Never, NoError> {
    static var premiumPreloadVideo: Self { .init("premium.preloadVideo") }
}
public enum PremiumAppActions {
    private static func observed(_ analyticsContext: AnalyticsContext, _ body: () -> Void) {
        let presentation = analyticsContext.beginPresentation()
        defer { presentation.end() }
        body()
    }

    public static func openLinkObserved(_ context: any AccountContextProtocol, _ url: String, _ openInfo: @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void, analyticsContext: AnalyticsContext) {
        observed(analyticsContext) {
            context.openLink(url, analyticsContext: analyticsContext) { peerId, isChat, messageId, action in
                observed(analyticsContext.restricting(peerId: peerId)) { openInfo(peerId, isChat, messageId, action) }
            }
        }
    }

    public static func openChatObserved(_ context: any AccountContextProtocol, _ peerId: PeerId, _ action: ChatInitialAction?, analyticsContext inheritedContext: AnalyticsContext) {
        let restricted = inheritedContext.restricting(peerId: peerId)
        observed(restricted) { context.openChat(.peer(peerId), action: action, reuse: .back, analyticsContext: restricted) }
    }

    public static func openBusinessFeatureObserved(_ context: any AccountContextProtocol, _ value: PremiumValue, analyticsContext: AnalyticsContext) {
        observed(analyticsContext) { AppActions.perform(.premiumOpenBusinessFeature, context, (value, analyticsContext)) }
    }
}
