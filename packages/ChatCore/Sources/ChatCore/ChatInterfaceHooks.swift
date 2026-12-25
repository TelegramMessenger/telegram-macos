import Foundation
import LoomUI
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import ChatHistoryModel

public protocol ChatInterfaceController: AnyObject {
    var navigationController: LoomNavigationHost? { get }
    var chatInteraction: ChatInteraction { get }
    var chatHistory: ChatLoomHistoryModel { get }
}

public extension AppAction where Input == (PeerId, Bool, GroupCallSummary), Output == Signal<GroupCallPanelData?, GetCurrentGroupCallError> {
    static var chatInterfaceMakeGroupCallPanelData: Self { .init("chatInterface.makeGroupCallPanelData") }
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
