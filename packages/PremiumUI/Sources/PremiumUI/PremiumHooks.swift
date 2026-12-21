import AppAnalytics
import ChatModeTypes
import InAppSettings
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

public extension AppAction where Input == (PeerId, ChatInitialAction?, AnalyticsContext), Output == Void {
    static var premiumOpenChat: Self { .init("premium.openChat") }
}
public extension AppAction where Input == (PremiumValue, AnalyticsContext), Output == Void {
    static var premiumOpenBusinessFeature: Self { .init("premium.openBusinessFeature") }
}
public extension AppAction where Input == TelegramMediaFile, Output == Signal<Never, NoError> {
    static var premiumPreloadVideo: Self { .init("premium.preloadVideo") }
}
public extension AppAction where Input == (String, (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void, AnalyticsContext), Output == Void {
    static var premiumOpenLink: Self { .init("premium.openLink") }
}

public enum PremiumAppActions {
    private static func observed(_ analyticsContext: AnalyticsContext, _ body: () -> Void) {
        let presentation = analyticsContext.beginPresentation()
        defer { presentation.end() }
        body()
    }

    public static func openLinkObserved(_ context: any AccountContextProtocol, _ url: String, _ openInfo: @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void, analyticsContext: AnalyticsContext) {
        observed(analyticsContext) {
            AppActions.perform(.premiumOpenLink, context, (url, { peerId, isChat, messageId, action in
                observed(analyticsContext.restricting(peerId: peerId)) { openInfo(peerId, isChat, messageId, action) }
            }, analyticsContext))
        }
    }

    public static func openChatObserved(_ context: any AccountContextProtocol, _ peerId: PeerId, _ action: ChatInitialAction?, analyticsContext inheritedContext: AnalyticsContext) {
        let restricted = inheritedContext.restricting(peerId: peerId)
        observed(restricted) { AppActions.perform(.premiumOpenChat, context, (peerId, action, restricted)) }
    }

    public static func openBusinessFeatureObserved(_ context: any AccountContextProtocol, _ value: PremiumValue, analyticsContext: AnalyticsContext) {
        observed(analyticsContext) { AppActions.perform(.premiumOpenBusinessFeature, context, (value, analyticsContext)) }
    }
}
