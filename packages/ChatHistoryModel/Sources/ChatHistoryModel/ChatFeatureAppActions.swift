import AppAnalytics
import Foundation
import ChatModeTypes
import Postbox
import SwiftSignalKit
import LoomUI
import TelegramContext
import TelegramCore
import TelegramUtils

public extension AppAction {
    static var chatRemoveThreadInteractively: AppAction<(PeerId, Int64?, PeerId?), Signal<Bool, NoError>> { .init("chat.removeThreadInteractively") }
    static var chatCloseDeletedSavedChat: AppAction<Int64, Void> { .init("chat.closeDeletedSavedChat") }
    static var chatConfirmDiscardRecording: AppAction<() -> Void, Bool> { .init("chat.confirmDiscardRecording") }
    static var chatHandleReselect: AppAction<Bool, Bool> { .init("chat.handleReselect") }
    static var chatFocusHashtagSearchMessage: AppAction<(String, Bool, Message), Bool> { .init("chat.focusHashtagSearchMessage") }
    static var chatShowHashtagSearchMessages: AppAction<(String, Bool, (SearchMessagesResult, SearchMessagesState)?), Void> { .init("chat.showHashtagSearchMessages") }
    static var chatFocusMessage: AppAction<(PeerId, ChatFocusTarget, Bool, Bool), Bool> { .init("chat.focusMessage") }
    static var chatFocusOrInvokeTopic: AppAction<(PeerId, Int64, Bool, MessageId?, ChatInitialAction?, (() -> Void)?), Bool> { .init("chat.focusOrInvokeTopic") }
    static var chatListTakeInteractiveStatus: AppAction<Void, (fileId: Int64?, rect: NSRect?)?> { .init("chatList.takeInteractiveStatus") }
    static var chatListSetReactionStatus: AppAction<(TelegramMediaFile, TelegramUser, Int32, Int32?, NSRect?, StarGift.UniqueGift?), Void> { .init("chatList.setReactionStatus") }
    static func chatMakeEventLogHistory<Configuration>() -> AppAction<Peer, ChatEventLogHistoryHandle<Configuration>> { .init("chat.makeEventLogHistory") }
}

public struct ChatEventLogHistoryHandle<Configuration> {
    public let configuration: Configuration
    public let bind: (@escaping (PeerId) -> Void, @escaping (Int64, Message) -> Void, @escaping (ChatFocusTarget) -> Void, @escaping (AnyObject) -> Void) -> () -> Void
    public let update: ([ChatHistoryEntry]) -> Void

    public init(configuration: Configuration,
                bind: @escaping (@escaping (PeerId) -> Void, @escaping (Int64, Message) -> Void, @escaping (ChatFocusTarget) -> Void, @escaping (AnyObject) -> Void) -> () -> Void,
                update: @escaping ([ChatHistoryEntry]) -> Void) {
        (self.configuration, self.bind, self.update) = (configuration, bind, update)
    }
}
