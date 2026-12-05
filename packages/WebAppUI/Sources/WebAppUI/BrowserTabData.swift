import AppAnalytics
import Cocoa
import WebKit
import Foundation
import Localization
import LockdownMode
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramLinks
import TelegramTheme
import TelegramUtils
import TGUIKit

public protocol BrowserPage: AnyObject {
    var findWebView: WKWebView? { get }
    func performPageFind(_ action: NSTextFinder.Action) -> Bool
    func dismissPageFind() -> Bool
    func contextMenu() -> ContextMenu
    func backButtonPressed()
    func reloadPage()
    func cancelPendingInvoices()
    func cancelPendingPageActions()
    func fullscreenChanged(_ isFullscreen: Bool)
    var externalState: Signal<WebpageModalState, NoError> { get }

    func add(_ tab: BrowserTabData.Data) -> Bool
}

public extension BrowserPage {
    var findWebView: WKWebView? { nil }
    func performPageFind(_ action: NSTextFinder.Action) -> Bool { false }
    func dismissPageFind() -> Bool { false }
    func cancelPendingInvoices() {}
    func cancelPendingPageActions() { cancelPendingInvoices() }
    func fullscreenChanged(_ isFullscreen: Bool) {}
}

public struct BrowserTabData: Comparable, Identifiable {

    public enum LoadingState: Equatable {
        case none
        case loading
        case error(RequestWebViewError)
    }

    public enum Unique: Hashable {
        case webapp(Int64)
        case url(String)
        case instantView(MediaId)
        case game(MessageId)
    }

    public enum Data: Equatable {
        case mainapp(bot: EnginePeer, source: RequestSimpleWebViewSource)
        case webapp(bot: EnginePeer, peerId: PeerId, buttonText: String, url: String?, payload: String?, threadId: Int64?, replyTo: MessageId?, fromMenu: Bool)
        case simple(bot: EnginePeer, url: String?, buttonText: String, source: RequestSimpleWebViewSource)
        case straight(bot: EnginePeer, peerId: PeerId, title: String, result: RequestWebViewResult)
        case tonsite(url: String)
        case instantView(url: String, webPage: TelegramMediaWebpage, anchor: String?)
        case game(url: String, peerId: PeerId, messageId: MessageId)

        public var peer: EnginePeer? {
            switch self {
            case .mainapp(let bot, _):
                return bot
            case .webapp(let bot, _, _, _, _, _, _, _):
                return bot
            case .simple(let bot, _, _, _):
                return bot
            case let .straight(bot, _, _, _):
                return bot
            case .tonsite, .instantView, .game:
                return nil
            }
        }

        public var canBeRecent: Bool {
            switch self {
            case .mainapp:
                return true
            case let .webapp(_, _, _, _, _, _, _, fromMenu):
                return fromMenu
            case .instantView, .game, .tonsite:
                return true
            default:
                return false
            }
        }

        public var newUniqueId: Unique {
            switch self {
            case let .mainapp(bot, _):
                return .webapp(bot.id.toInt64())
            case let .webapp(bot, _, _, _, _, _, _, fromMenu):
                if fromMenu {
                    return .webapp(bot.id.toInt64())
                } else {
                    return .webapp(arc4random64())
                }
            case let .simple(bot, _, _, source):
                switch source {
                case .generic:
                    return .webapp(arc4random64())
                case .inline, .settings:
                    return .webapp(bot.id.toInt64())
                }
            case .straight:
                return .webapp(arc4random64())
            case let .tonsite(url):
                return .url(url)
            case let .instantView(_, webPage, _):
                return .instantView(webPage.webpageId)
            case let .game(_, _, messageId):
                return .game(messageId)
            }
        }
    }

    public var titleText: String {
        contentTitle ?? L.webBrowser.instantView
    }

    var contentTitle: String? {
        switch data {
        case let .mainapp(peer, _):
            return peer._asPeer().displayTitle
        case let .simple(peer, _, _, _):
            return peer._asPeer().displayTitle
        case let .webapp(peer, _, _, _, _, _, _, _):
            return peer._asPeer().displayTitle
        case let .straight(_, _, title, _):
            return title
        case let .tonsite(url):
            if let title = external?.title {
                return title
            }
            if let parsedUrl = URL(string: url) {
                return parsedUrl.host ?? ""
            } else {
                return url
            }
        case .instantView:
            return external?.title
        case .game:
            return external?.title ?? "Game"
        }
    }

    public var index: Int
    public let unique: Unique
    public let data: Data
    public var loadingState: LoadingState = .none

    public var isLoading: Bool {
        if let external, external.isLoading {
            return true
        } else {
            switch self.loadingState {
            case .loading:
                return true
            default:
                return false
            }
        }
    }

    public var external: WebpageModalState? = nil
    public var selected: Bool
    public var tabColor: NSColor = .black

    public var textColor: NSColor {
        return tabColor.lightness > 0.8 ? NSColor(0x000000) : NSColor(0xffffff)
    }

    public var stableId: AnyHashable {
        return self.unique
    }

    public static func < (lhs: BrowserTabData, rhs: BrowserTabData) -> Bool {
        return lhs.index < rhs.index
    }

    public var peer: EnginePeer? {
        return external?.peer ?? self.data.peer
    }

    public init(index: Int, unique: Unique, data: Data, loadingState: LoadingState = .none, external: WebpageModalState? = nil, selected: Bool, tabColor: NSColor = .black) {
        self.index = index
        self.unique = unique
        self.data = data
        self.loadingState = loadingState
        self.external = external
        self.selected = selected
        self.tabColor = tabColor
    }
}

public final class BrowserLinkManager {
    public weak var window: Window?
    public let context: any AccountContextProtocol
    public let unique: BrowserTabData.Unique
    private weak var session: WebappBrowserSession?
    private let analyticsOrigin: BrowserAnalyticsOrigin?

    init(context: any AccountContextProtocol, window: Window?, unique: BrowserTabData.Unique, session: WebappBrowserSession?, analyticsOrigin: BrowserAnalyticsOrigin?) {
        self.window = window
        self.context = context
        self.unique = unique
        self.session = session
        self.analyticsOrigin = analyticsOrigin
    }

    public func back() {
    }

    public func close(confirm: Bool) {
        session?.requestCloseTab(unique, checkConfirm: confirm)
    }

    public func open(_ tab: BrowserTabData.Data) {
        if LockdownMode.effectiveRule(for: tab.lockdownCategory, scope: .extended) == .allow {
            session?.insertTab(tab, inheritedOrigin: analyticsOrigin, uniqueId: nil)
        } else {
            BrowserStateContext.get(context).open(tab: tab, analyticsContext: analyticsOrigin?.context, scope: .extended)
        }
    }

    public func getExternal() -> WebpageModalState? {
        return session?.externalState(for: unique)
    }
}
