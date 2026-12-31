import AppAnalytics
import InputDataUI
import LoomApp
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

public struct ChatOpening {
    public enum Reuse { case focus(TableScrollState), back }

    public let location: ChatLocation
    public private(set) weak var navigation: LoomNavigationHost?
    public var mode = ChatMode.history
    public let focus: ChatFocusTarget?, action: ChatInitialAction?
    public var holder: Atomic<ChatLocationContextHolder?>?
    public let additional: Bool
    public var animated = true
    public var style: ViewControllerStyle?
    public var instant = false
    public let reuse: Reuse?
    public var news: (recommendation: EngineFeedRecommendation?, translation: (from: String, to: String)?)
    public let analyticsContext: AnalyticsContext?
    public var canPresent: (() -> Bool)?, onBusy: (() -> Void)?
    public var present: ((LoomNavigationHost, LoomScreenHost) -> Void)?
    public var cancelled: () -> Void = {}
    public var opened: (LoomScreenHost) -> Void = { _ in }
}

public extension AppAction {
    static var galleryCaptionLink: AppAction<(EngineRawMessage, MessageTextEntityType, String), Any?> { .init("gallery.captionLink") }
    static var chatOpen: AppAction<ChatOpening, Void> { .init("chat.open") }
    static var chatPush: AppAction<(ChatOpening, (() -> Void)?), Void> { .init("chat.push") }
    static var chatOpenComments: AppAction<(EngineMessage.Id, (() -> Bool)?), Void> { .init("chat.openComments") }
    static var chatOpenTopic: AppAction<(EnginePeer.Id, Int64, ChatInitialAction?), Void> { .init("chat.openTopic") }
    static var starsResolveOnchainGiftOffer: AppAction<(EngineMessage.Id, StarGiftOnchainOfferDecision), Void> { .init("stars.resolveOnchainGiftOffer") }
    static var chatWelcomeContents: AppAction<EnginePeer.Id, any ChatCustomContentsProtocol> { .init("chat.welcomeContents") }
}

public extension AccountContextProtocol {
    func openChat(_ location: ChatLocation, in navigation: LoomNavigationHost? = nil, mode: ChatMode = .history, focus: ChatFocusTarget? = nil, action: ChatInitialAction? = nil, holder: Atomic<ChatLocationContextHolder?>? = nil, additional: Bool = false,
                  animated: Bool = true, style: ViewControllerStyle? = nil, instant: Bool = false, reuse: ChatOpening.Reuse? = nil, news: (recommendation: EngineFeedRecommendation?, translation: (from: String, to: String)?) = (nil, nil),
                  analyticsContext: AnalyticsContext? = nil, canPresent: (() -> Bool)? = nil, onBusy: (() -> Void)? = nil, present: ((LoomNavigationHost, LoomScreenHost) -> Void)? = nil, cancelled: @escaping () -> Void = {}, opened: @escaping (LoomScreenHost) -> Void = { _ in }) {
        AppActions.perform(.chatOpen, self, ChatOpening(location: location, navigation: navigation ?? bindings.rootNavigation(), mode: mode, focus: focus, action: action, holder: holder, additional: additional, animated: animated, style: style,
            instant: instant, reuse: reuse, news: news, analyticsContext: analyticsContext, canPresent: canPresent, onBusy: onBusy, present: present, cancelled: cancelled, opened: opened))
    }

    func pushChat(_ peerId: EnginePeer.Id, in navigation: LoomNavigationHost? = nil, focus: ChatFocusTarget? = nil, action: ChatInitialAction? = nil, additional: Bool = false, reuse: ChatOpening.Reuse? = nil, analyticsContext: AnalyticsContext? = nil, beforePush: (() -> Void)? = nil) {
        AppActions.perform(.chatPush, self, (ChatOpening(location: .peer(peerId), navigation: navigation ?? bindings.rootNavigation(), focus: focus, action: action, additional: additional, reuse: reuse, news: (nil, nil), analyticsContext: analyticsContext), beforePush))
    }
}
