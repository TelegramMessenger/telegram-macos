import AppAnalytics
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

public struct ChatOpening {
    public enum Reuse {
        case focus(TableScrollState)
        case back
    }

    public let location: ChatLocation
    public private(set) weak var navigation: LoomNavigationHost?
    public var mode = ChatMode.history
    public let focus: ChatFocusTarget?
    public let action: ChatInitialAction?
    public var holder: Atomic<ChatLocationContextHolder?>?
    public let additional: Bool
    public var animated = true
    public var style: ViewControllerStyle?
    public var instant = false
    public let reuse: Reuse?
    public var news: (recommendation: EngineFeedRecommendation?, translation: (from: String, to: String)?)
    public let analyticsContext: AnalyticsContext?
    public var canPresent: (() -> Bool)?
    public var present: ((LoomNavigationHost, LoomScreenHost) -> Void)?
    public var opened: (LoomScreenHost) -> Void = { _ in }
}

public extension AppAction where Input == (Message, MessageTextEntityType, String, () -> Void), Output == Any? {
    static var galleryCaptionLink: Self { .init("gallery.captionLink") }
}

public extension AppAction where Input == ChatOpening, Output == Void {
    static var chatOpen: Self { .init("chat.open") }
}

public extension AppAction where Input == (ChatOpening, (() -> Void)?), Output == Void {
    static var chatPush: Self { .init("chat.push") }
}

public extension AppAction where Input == (MessageId, (() -> Bool)?), Output == Void {
    static var chatOpenComments: Self { .init("chat.openComments") }
}

public extension AppAction where Input == (PeerId, Int64, ChatInitialAction?), Output == Void {
    static var chatOpenTopic: Self { .init("chat.openTopic") }
}

public extension AppAction where Input == (MessageId, StarGiftOnchainOfferDecision), Output == Void {
    static var starsResolveOnchainGiftOffer: Self { .init("stars.resolveOnchainGiftOffer") }
}

public extension AppAction where Input == PeerId, Output == any ChatCustomContentsProtocol {
    static var chatWelcomeContents: Self { .init("chat.welcomeContents") }
}

public extension AccountContextProtocol {
    func openChat(_ location: ChatLocation, in navigation: LoomNavigationHost? = nil, mode: ChatMode = .history, focus: ChatFocusTarget? = nil, action: ChatInitialAction? = nil, holder: Atomic<ChatLocationContextHolder?>? = nil, additional: Bool = false,
                  animated: Bool = true, style: ViewControllerStyle? = nil, instant: Bool = false, reuse: ChatOpening.Reuse? = nil, news: (recommendation: EngineFeedRecommendation?, translation: (from: String, to: String)?) = (nil, nil),
                  analyticsContext: AnalyticsContext? = nil, canPresent: (() -> Bool)? = nil, present: ((LoomNavigationHost, LoomScreenHost) -> Void)? = nil, opened: @escaping (LoomScreenHost) -> Void = { _ in }) {
        AppActions.perform(.chatOpen, self, ChatOpening(location: location, navigation: navigation ?? bindings.rootNavigation(), mode: mode, focus: focus, action: action, holder: holder, additional: additional, animated: animated, style: style,
            instant: instant, reuse: reuse, news: news, analyticsContext: analyticsContext, canPresent: canPresent, present: present, opened: opened))
    }

    func pushChat(_ peerId: PeerId, in navigation: LoomNavigationHost? = nil, focus: ChatFocusTarget? = nil, action: ChatInitialAction? = nil, additional: Bool = false, reuse: ChatOpening.Reuse? = nil, analyticsContext: AnalyticsContext? = nil, beforePush: (() -> Void)? = nil) {
        AppActions.perform(.chatPush, self, (ChatOpening(location: .peer(peerId), navigation: navigation ?? bindings.rootNavigation(), focus: focus, action: action, additional: additional, reuse: reuse, news: (nil, nil), analyticsContext: analyticsContext), beforePush))
    }
}
