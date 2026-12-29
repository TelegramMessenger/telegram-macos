import Foundation; import LoomCore
import SwiftSignalKit
import TelegramCore

@propertyWrapper
public struct SameObject<Object: AnyObject>: Equatable {
    public var wrappedValue: Object?

    public init(wrappedValue: Object?) { self.wrappedValue = wrappedValue }

    public static func == (lhs: SameObject, rhs: SameObject) -> Bool { lhs.wrappedValue === rhs.wrappedValue }
}

public struct WebpageModalState: Equatable {
    public struct ButtonState: Equatable {
        public enum Priority { case main, secondary }
        public enum Position: String { case top, bottom, left, right }

        public var priority: Priority
        public var text: String?
        public var backgroundColor: String?
        public var textColor: String?
        public var isVisible: Bool
        public var isActive: Bool
        public var isLoading: Bool
        public var isShining: Bool
        public var position: Position?

        public init(priority: Priority, text: String? = nil, backgroundColor: String?, textColor: String?, isVisible: Bool, isActive: Bool = true, isLoading: Bool, isShining: Bool, position: Position? = nil) {
            self.priority = priority; self.text = text; self.backgroundColor = backgroundColor; self.textColor = textColor
            self.isVisible = isVisible; self.isActive = isActive; self.isLoading = isLoading; self.isShining = isShining; self.position = position
        }
    }

    public var backgroundColor: String?
    public var headerColor: String?
    public var headerColorKey: String?
    public var bottomBarColor: String?
    public var hasSettings: Bool = false
    public var isBackButton: Bool = false
    public var needConfirmation: Bool = false
    public var isLoading: Bool = false
    @SameObject public var favicon: LoomPixelImage? = nil
    public var error: RequestWebViewError? = nil
    public var isSite: Bool = false
    public var title: String? = nil
    public var url: String?
    public var subtitle: String?
    public var peer: EnginePeer?
    public var main: ButtonState?
    public var secondary: ButtonState?

    public init(backgroundColor: String? = nil, headerColor: String? = nil, headerColorKey: String? = nil, bottomBarColor: String? = nil, hasSettings: Bool = false, isBackButton: Bool = false, needConfirmation: Bool = false, isLoading: Bool = false, favicon: LoomPixelImage? = nil, error: RequestWebViewError? = nil, isSite: Bool = false, title: String? = nil, url: String? = nil, subtitle: String? = nil, peer: EnginePeer? = nil, main: ButtonState? = nil, secondary: ButtonState? = nil) {
        self.backgroundColor = backgroundColor; self.headerColor = headerColor; self.headerColorKey = headerColorKey; self.bottomBarColor = bottomBarColor
        self.hasSettings = hasSettings; self.isBackButton = isBackButton; self.needConfirmation = needConfirmation; self.isLoading = isLoading
        self.favicon = favicon; self.error = error; self.isSite = isSite; self.title = title
        self.url = url; self.subtitle = subtitle; self.peer = peer; self.main = main; self.secondary = secondary
    }
}

public struct WebpageModalBotData {
    public let bot: EnginePeer
    public let buttonText: String
    public let keepAliveSignal: Signal<Never, KeepWebViewError>?
    public let sameOrigin: Bool

    public init(bot: EnginePeer, buttonText: String, keepAliveSignal: Signal<Never, KeepWebViewError>?, sameOrigin: Bool) {
        self.bot = bot; self.buttonText = buttonText
        self.keepAliveSignal = keepAliveSignal; self.sameOrigin = sameOrigin
    }
}

package enum WebpageModalRequestData {
    case simple(url: String, botdata: WebpageModalBotData, source: RequestSimpleWebViewSource)
    case normal(url: String, botdata: WebpageModalBotData)

    private var parts: (url: String, botdata: WebpageModalBotData) {
        switch self {
        case let .simple(url, botdata, _), let .normal(url, botdata): return (url, botdata)
        }
    }

    package var url: String { parts.url }
    package var bot: EnginePeer { parts.botdata.bot }
    package var buttonText: String { parts.botdata.buttonText }
    package var sameOrigin: Bool { parts.botdata.sameOrigin }
}
