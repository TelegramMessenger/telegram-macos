import AppAnalytics
import Foundation
import ChatModeTypes
import InputDataUI
import LoomCore
import Postbox
import SwiftSignalKit
import LoomUI
import TelegramContext
import TelegramCore
import TelegramUtils

public extension AccountContextProtocol {
    func openCreateForumTopic(_ peerId: PeerId) {
        LoomScreens.open("forum.topic", context: self, state: ["peer": .string(String(peerId.toInt64()))])
    }

    func openEditForumTopic(_ peerId: PeerId, data: MessageHistoryThreadData, threadId: Int64, navigation: LoomNavigationHost? = nil) {
        LoomScreens.open("forum.topic", context: self, state: ["peer": .string(String(peerId.toInt64())), "threadId": .string(String(threadId)),
            "name": .string(data.info.title), "originalIcon": .string(data.info.icon.map(String.init) ?? ""),
            "originalColor": .int(Int(data.info.iconColor)), "hidden": .bool(data.isHidden)], presentation: navigation == nil ? .automatic : .push, navigation: navigation)
    }
}

public extension AppAction {
    static var chatRemoveThreadInteractively: AppAction<(PeerId, Int64?, PeerId?), Signal<Bool, NoError>> { .init("chat.removeThreadInteractively") }
    static var chatCloseDeletedSavedChat: AppAction<Int64, Void> { .init("chat.closeDeletedSavedChat") }
    static var chatHandleReselect: AppAction<Bool, Bool> { .init("chat.handleReselect") }
    static var chatFocusHashtagSearchMessage: AppAction<(String, Bool, Message), Bool> { .init("chat.focusHashtagSearchMessage") }
    static var chatShowHashtagSearchMessages: AppAction<(String, Bool, (SearchMessagesResult, SearchMessagesState)?), Void> { .init("chat.showHashtagSearchMessages") }
    static var chatFocusMessage: AppAction<(PeerId, ChatFocusTarget, Bool, Bool), Bool> { .init("chat.focusMessage") }
    static var chatFocusOrInvokeTopic: AppAction<(PeerId, Int64, Bool, MessageId?, ChatInitialAction?, (() -> Void)?), Bool> { .init("chat.focusOrInvokeTopic") }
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
