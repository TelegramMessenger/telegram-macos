import Cocoa
import Postbox
import SwiftSignalKit
import TelegramCore

public struct WebpageModalState: Equatable {
    public struct ButtonState: Equatable {
        public enum Priority {
            case main
            case secondary
        }

        public enum Position: String {
            case top
            case bottom
            case left
            case right
        }

        public var priority: Priority
        public var text: String?
        public var backgroundColor: NSColor
        public var textColor: NSColor
        public var isVisible: Bool
        public var isLoading: Bool
        public var isShining: Bool
        public var position: Position?

        public init(priority: Priority, text: String? = nil, backgroundColor: NSColor, textColor: NSColor, isVisible: Bool, isLoading: Bool, isShining: Bool, position: Position? = nil) {
            self.priority = priority
            self.text = text
            self.backgroundColor = backgroundColor
            self.textColor = textColor
            self.isVisible = isVisible
            self.isLoading = isLoading
            self.isShining = isShining
            self.position = position
        }
    }

    public var backgroundColor: NSColor?
    public var headerColor: NSColor?
    public var headerColorKey: String?
    public var bottomBarColor: NSColor?
    public var hasSettings: Bool = false
    public var isBackButton: Bool = false
    public var needConfirmation: Bool = false
    public var isLoading: Bool = false
    public var favicon: NSImage? = nil
    public var error: RequestWebViewError? = nil
    public var isSite: Bool = false
    public var title: String? = nil
    public var url: String?
    public var subtitle: String?
    public var peer: EnginePeer?
    public var main: ButtonState?
    public var secondary: ButtonState?

    public var hasButton: Bool {
        return main?.isVisible == true || secondary?.isVisible == true
    }

    public init(backgroundColor: NSColor? = nil, headerColor: NSColor? = nil, headerColorKey: String? = nil, bottomBarColor: NSColor? = nil, hasSettings: Bool = false, isBackButton: Bool = false, needConfirmation: Bool = false, isLoading: Bool = false, favicon: NSImage? = nil, error: RequestWebViewError? = nil, isSite: Bool = false, title: String? = nil, url: String? = nil, subtitle: String? = nil, peer: EnginePeer? = nil, main: ButtonState? = nil, secondary: ButtonState? = nil) {
        self.backgroundColor = backgroundColor
        self.headerColor = headerColor
        self.headerColorKey = headerColorKey
        self.bottomBarColor = bottomBarColor
        self.hasSettings = hasSettings
        self.isBackButton = isBackButton
        self.needConfirmation = needConfirmation
        self.isLoading = isLoading
        self.favicon = favicon
        self.error = error
        self.isSite = isSite
        self.title = title
        self.url = url
        self.subtitle = subtitle
        self.peer = peer
        self.main = main
        self.secondary = secondary
    }
}

public struct WebpageModalBotData {
    public let queryId: Int64?
    public let bot: Peer
    public let peerId: PeerId?
    public let buttonText: String
    public let keepAliveSignal: Signal<Never, KeepWebViewError>?
    public let sameOrigin: Bool

    public init(queryId: Int64?, bot: Peer, peerId: PeerId?, buttonText: String, keepAliveSignal: Signal<Never, KeepWebViewError>?, sameOrigin: Bool) {
        self.queryId = queryId
        self.bot = bot
        self.peerId = peerId
        self.buttonText = buttonText
        self.keepAliveSignal = keepAliveSignal
        self.sameOrigin = sameOrigin
    }
}

public enum WebpageModalRequestData {
    case simple(url: String, botdata: WebpageModalBotData, source: RequestSimpleWebViewSource)
    case normal(url: String, botdata: WebpageModalBotData)

    public var url: String {
        switch self {
        case let .simple(url, _, _):
            return url
        case let .normal(url, _):
            return url
        }
    }

    public var bot: Peer {
        switch self {
        case let .simple(_, bot, _):
            return bot.bot
        case let .normal(_, bot):
            return bot.bot
        }
    }

    public var buttonText: String {
        switch self {
        case let .simple(_, botdata, _):
            return botdata.buttonText
        case let .normal(_, botdata):
            return botdata.buttonText
        }
    }

    public var isInline: Bool {
        switch self {
        case let .simple(_, _, source):
            switch source {
            case .inline:
                return true
            default:
                return false
            }
        case .normal:
            return false
        }
    }

    public var sameOrigin: Bool {
        switch self {
        case let .simple(_, botdata, _):
            return botdata.sameOrigin
        case let .normal(_, botdata):
            return botdata.sameOrigin
        }
    }
}
