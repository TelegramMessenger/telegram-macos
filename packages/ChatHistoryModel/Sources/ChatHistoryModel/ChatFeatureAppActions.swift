import AppAnalytics
import Foundation
import ChatModeTypes
import InputDataUI
import LoomCore
import SwiftSignalKit
import LoomUI
import TelegramContext
import TelegramCore
import TelegramUtils

public extension AccountContextProtocol {
    func openCreateForumTopic(_ peerId: EnginePeer.Id) {
        LoomScreens.open("forum.topic", context: self, state: ["peer": .string(String(peerId.toInt64()))])
    }

    func openEditForumTopic(_ peerId: EnginePeer.Id, data: MessageHistoryThreadData, threadId: Int64, navigation: LoomNavigationHost? = nil) {
        LoomScreens.open("forum.topic", context: self, state: ["peer": .string(String(peerId.toInt64())), "threadId": .string(String(threadId)),
            "name": .string(data.info.title), "originalIcon": .string(data.info.icon.map(String.init) ?? ""),
            "originalColor": .int(Int(data.info.iconColor)), "hidden": .bool(data.isHidden)], presentation: navigation == nil ? .automatic : .push, navigation: navigation)
    }
}

public extension AppAction {
    static var chatRemoveThreadInteractively: AppAction<(EnginePeer.Id, Int64?, EnginePeer.Id?), Signal<Bool, NoError>> { .init("chat.removeThreadInteractively") }
    static var chatCloseDeletedSavedChat: AppAction<Int64, Void> { .init("chat.closeDeletedSavedChat") }
    static var chatHandleReselect: AppAction<Bool, Bool> { .init("chat.handleReselect") }
    static var chatFocusHashtagSearchMessage: AppAction<(String, Bool, ChatHistoryEntryId), Bool> { .init("chat.focusHashtagSearchMessage") }
    static var chatShowHashtagSearchMessages: AppAction<(String, Bool, (SearchMessagesResult, SearchMessagesState)?), Void> { .init("chat.showHashtagSearchMessages") }
    static var chatFocusMessage: AppAction<(EnginePeer.Id, ChatFocusTarget, Bool, Bool), Bool> { .init("chat.focusMessage") }
    static var chatFocusOrInvokeTopic: AppAction<(EnginePeer.Id, Int64, Bool, EngineMessage.Id?, ChatInitialAction?, (() -> Void)?), Bool> { .init("chat.focusOrInvokeTopic") }
    static func chatMakeEventLogHistory<Configuration>() -> AppAction<EnginePeer, ChatEventLogHistoryHandle<Configuration>> { .init("chat.makeEventLogHistory") }
}

public struct ChatEventLogHistoryHandle<Configuration> {
    public let configuration: Configuration
    public let bind: (@escaping (EnginePeer.Id) -> Void, @escaping (Int64, Bool) -> Void, @escaping (ChatFocusTarget) -> Void, @escaping (AnyObject) -> Void) -> () -> Void
    public let update: ([ChatHistoryEntry]) -> Void

    public init(configuration: Configuration,
                bind: @escaping (@escaping (EnginePeer.Id) -> Void, @escaping (Int64, Bool) -> Void, @escaping (ChatFocusTarget) -> Void, @escaping (AnyObject) -> Void) -> () -> Void,
                update: @escaping ([ChatHistoryEntry]) -> Void) {
        (self.configuration, self.bind, self.update) = (configuration, bind, update)
    }
}
