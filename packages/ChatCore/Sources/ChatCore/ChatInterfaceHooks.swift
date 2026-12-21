import Foundation
import LoomAppKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import ChatHistoryModel
import TelegramCallsCore

public protocol ChatInterfaceController: AnyObject {
    var navigationController: LoomNavigationHost? { get }
    var chatInteraction: ChatInteraction { get }
    var chatHistory: ChatLoomHistoryModel { get }
}

public extension AppAction where Input == Void, Output == Void {
    static var chatInterfaceFreezeAlert: Self { .init("chatInterface.freezeAlert") }
}

public extension AppAction where Input == String, Output == Signal<Peer?, NoError> {
    static var chatInterfaceResolveUsername: Self { .init("chatInterface.resolveUsername") }
}

public extension AppAction where Input == (PeerId, Bool, GroupCallSummary), Output == Signal<GroupCallPanelData?, GetCurrentGroupCallError> {
    static var chatInterfaceMakeGroupCallPanelData: Self { .init("chatInterface.makeGroupCallPanelData") }
}

public extension AppAction where Input == (ChatInterfaceTempState, PeerId, Int64?), Output == Void {
    static var chatInterfaceSetTempState: Self { .init("chatInterface.setTempState") }
}

public extension AppAction where Input == Void, Output == InputSources {
    static var chatInterfaceInputSource: Self { .init("chatInterface.inputSource") }
}

public extension AppAction where Input == (ReplyMarkupButtonAction.PeerTypes, String), Output == Void {
    static var chatInterfaceShareSwitchInlineQuery: Self { .init("chatInterface.shareSwitchInlineQuery") }
}

public extension AppAction where Input == (String, EnginePeer, MessageActionUrlAuthResult.ClientData?, MessageActionUrlAuthResult.Flags, MessageActionUrlSubject, [String]?, EnginePeer.Id?), Output == Void {
    static var chatInterfaceShowLoginWidgetConfirmation: Self { .init("chatInterface.showLoginWidgetConfirmation") }
}

public extension AppAction where Input == Void, Output == Signal<Bool, NoError> {
    static var chatInterfaceNewsFeedEnabled: Self { .init("chatInterface.newsFeedEnabled") }
}

public struct ChatInterfaceHooks {
    public let executeUrl: (ChatInteraction, String) -> Void
    public let executeConfirmedUrl: (ChatInteraction, String) -> Void

    public init(executeUrl: @escaping (ChatInteraction, String) -> Void,
                executeConfirmedUrl: @escaping (ChatInteraction, String) -> Void) {
        self.executeUrl = executeUrl
        self.executeConfirmedUrl = executeConfirmedUrl
    }

    private static var _shared: ChatInterfaceHooks?

    public static var shared: ChatInterfaceHooks {
        if let value = _shared {
            return value
        }
        preconditionFailure("ChatInterfaceHooks.install must be called before chat interface is used")
    }

    public static func install(_ hooks: ChatInterfaceHooks) {
        assert(Thread.isMainThread, "ChatInterfaceHooks.install must be called on the main thread")
        _shared = hooks
    }
}
