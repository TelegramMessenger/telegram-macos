import Cocoa
import TGUIKit
import TelegramMedia
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import InAppSettings
import ChatModeTypes
import AppAnalytics

public extension AppAction where Input == (PeerId, ChatInitialAction?, AnalyticsContext), Output == Void {
    static var premiumOpenChat: Self { .init("premium.openChat") }
}

public extension AppAction where Input == ([MessageTextEntity], String, CGFloat, (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void, NSColor?, Bool, Bool), Output == NSAttributedString {
    static var premiumApplyMessageEntities: Self { .init("premium.applyMessageEntities") }
}

public extension AppAction where Input == (String, AnalyticsContext), Output == Void {
    static var premiumShowStickerPackPreview: Self { .init("premium.showStickerPackPreview") }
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
    public static func openLinkObserved(_ context: any AccountContextProtocol, _ url: String, _ openInfo: @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void, analyticsContext: AnalyticsContext) {
        let presentation = analyticsContext.beginPresentation()
        defer { presentation.end() }
        let callback: (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void = { peerId, isChat, messageId, action in
            let destination = analyticsContext.restricting(peerId: peerId)
            let delivery = destination.beginPresentation()
            defer { delivery.end() }
            openInfo(peerId, isChat, messageId, action)
        }
        AppActions.perform(.premiumOpenLink, context, (url, callback, analyticsContext))
    }

    public static func openChatObserved(_ context: any AccountContextProtocol, _ peerId: PeerId, _ action: ChatInitialAction?, analyticsContext inheritedContext: AnalyticsContext) {
        let analyticsContext = inheritedContext.restricting(peerId: peerId)
        let presentation = analyticsContext.beginPresentation()
        defer { presentation.end() }
        AppActions.perform(.premiumOpenChat, context, (peerId, action, analyticsContext))
    }

    public static func showStickerPackPreviewObserved(_ context: any AccountContextProtocol, _ shortName: String, analyticsContext: AnalyticsContext) {
        let presentation = analyticsContext.beginPresentation()
        defer { presentation.end() }
        AppActions.perform(.premiumShowStickerPackPreview, context, (shortName, analyticsContext))
    }

    public static func openBusinessFeatureObserved(_ context: any AccountContextProtocol, _ value: PremiumValue, analyticsContext: AnalyticsContext) {
        let presentation = analyticsContext.beginPresentation()
        defer { presentation.end() }
        AppActions.perform(.premiumOpenBusinessFeature, context, (value, analyticsContext))
    }
}
