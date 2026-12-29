import Foundation
import Strings
import TelegramCore
import InAppSettings
import InputDataUI
import PlatformServices
import SwiftSignalKit
import LoomCore
import LoomUI
import ChatModeTypes
import TelegramContext
import TelegramUtils

public enum ChatHistoryInitialSearchLocation: Equatable {
    case index(EngineMessage.Index, String?, NSRange?)
    case id(EngineMessage.Id, String?, NSRange?)
}

public struct ChatHistoryLocationInput: ValueEquatable {
    public var content: ChatHistoryLocation
    public var id: Int32
    public var tag: EngineHistoryViewInputTag?
    public var chatLocation: ChatLocation
    public var keptMessageIds: Set<EngineMessage.Id>

    public init(content: ChatHistoryLocation, chatLocation: ChatLocation, tag: EngineHistoryViewInputTag?, id: Int32, keptMessageIds: Set<EngineMessage.Id> = []) {
        self.content = content
        self.chatLocation = chatLocation
        self.id = id
        self.tag = tag
        self.keptMessageIds = keptMessageIds
    }

    public func isValueEqual(to other: ChatHistoryLocationInput) -> Bool {
        id == other.id && content == other.content && tag == other.tag && chatLocation == other.chatLocation
    }
}

public enum ChatHistoryLocation: Equatable {
    case Initial(count: Int, scrollPosition: TableScrollState?)
    case InitialSearch(location: ChatHistoryInitialSearchLocation, count: Int, cachedAnchor: Bool = false)
    case Navigation(index: EngineMessageHistoryAnchorIndex, anchorIndex: EngineMessageHistoryAnchorIndex, count: Int, side: TableSavingSide)
    case Scroll(index: EngineMessageHistoryAnchorIndex, anchorIndex: EngineMessageHistoryAnchorIndex, sourceIndex: EngineMessageHistoryAnchorIndex, scrollPosition: TableScrollState, count: Int, animated: Bool)

    public var count: Int {
        switch self {
        case let .Initial(count, _), let .InitialSearch(_, count, _),
             let .Navigation(_, _, count, _), let .Scroll(_, _, _, _, count, _):
            return count
        }
    }

    public var side: TableSavingSide? {
        if case let .Navigation(_, _, _, side) = self { return side }
        return nil
    }
}

public enum ChatHistoryViewScrollPosition: Equatable {
    case keepInPlace(messageId: EngineMessage.Id)
    case unread(index: EngineMessage.Index)
    case scroll(TableScrollState)
    case positionRestoration(index: EngineMessage.Index, relativeOffset: CGFloat)
    case index(index: EngineMessageHistoryAnchorIndex, position: TableScrollState, directionHint: ListViewScrollToItemDirectionHint, animated: Bool)
}

public struct ChatHistoryCombinedInitialData {
    public var initialData: EngineInitialMessageHistoryData? = nil
    public var buttonKeyboardMessage: EngineRawMessage? = nil
    public var cachedData: EngineCachedPeerData? = nil
    public var cachedDataMessages: [EngineMessage.Id: [EngineRawMessage]]? = nil
    public var limitsConfiguration: LimitsConfiguration = .defaultValue
    public var autoplayMedia: AutoplayMediaPreferences = .defaultSettings
    public var autodownloadSettings: AutomaticMediaDownloadSettings = .defaultSettings

    public static let empty = ChatHistoryCombinedInitialData()
}

public enum ChatHistoryViewUpdateType: Equatable {
    case Initial(fadeIn: Bool)
    case Generic(type: EngineViewUpdateType)
}

public enum ChatHistoryViewUpdate {
    case Loading(initialData: ChatHistoryCombinedInitialData, type: ChatHistoryViewUpdateType)
    case HistoryView(view: EngineRawMessageHistoryView, type: ChatHistoryViewUpdateType, scrollPosition: ChatHistoryViewScrollPosition?, initialData: ChatHistoryCombinedInitialData)
}

public typealias ChatHistoryViewResult = (EngineRawMessageHistoryView, EngineViewUpdateType, EngineInitialMessageHistoryData?)
public typealias ChatHistoryViewSignal = Signal<ChatHistoryViewResult, NoError>
public typealias ChatHistoryReads = (
    interest: (EngineChatLocationInput) -> ChatHistoryViewSignal,
    message: (EngineChatLocationInput, EngineMessage.Id, Bool, Bool) -> ChatHistoryViewSignal,
    window: (EngineChatLocationInput, EngineMessageHistoryAnchorIndex, EngineMessageHistoryAnchorIndex, Bool, EngineMessageHistoryViewReadState?, Set<EngineMessage.Id>) -> ChatHistoryViewSignal
)

public func chatHistoryViewForLocation(_ location: ChatHistoryLocation, context: any AccountContextProtocol, chatLocation _chatLocation: ChatLocation, fixedCombinedReadStates: (() -> EngineMessageHistoryViewReadState?)?, tag: EngineHistoryViewInputTag?, mode: ChatMode = .history, reads: ChatHistoryReads? = nil, includeCombinedLocation: Bool = false, chatLocationContextHolder: Atomic<ChatLocationContextHolder?> = Atomic(value: nil), chatLocationInput: EngineChatLocationInput? = nil, keptMessageIds: Set<EngineMessage.Id> = [], initialThreadView: ChatHistoryViewSignal? = nil) -> Signal<ChatHistoryViewUpdate, NoError> {
    if case let .customChatContents(contents) = mode {
        return contents.historyView |> map { .HistoryView(view: $0.0, type: .Generic(type: $0.1), scrollPosition: nil, initialData: .init()) }
    }

    let account = context.account
    let chatLocationInput = chatLocationInput ?? context.chatLocationInput(for: _chatLocation, contextHolder: chatLocationContextHolder)
    let ignoreRelatedChats: Bool = { if case .tag(.pinned) = tag { return true }; return false }()

    func window(_ index: EngineMessageHistoryAnchorIndex, _ anchor: EngineMessageHistoryAnchorIndex, states: EngineMessageHistoryViewReadState? = nil, keeping ids: Set<EngineMessage.Id> = []) -> ChatHistoryViewSignal {
        reads?.window(chatLocationInput, index, anchor, ignoreRelatedChats, states, ids) ?? account.viewTracker.aroundMessageHistoryViewForLocation(chatLocationInput, index: index, anchorIndex: anchor, count: location.count, ignoreRelatedChats: ignoreRelatedChats, fixedCombinedReadStates: states, tag: tag, orderStatistics: includeCombinedLocation ? [.combinedLocation] : [], keepingMessageIdsUnderHoles: ids)
    }
    func modeSignal(_ history: () -> ChatHistoryViewSignal, customLink: ChatHistoryViewSignal = .complete()) -> ChatHistoryViewSignal {
        if case .scheduled = mode { return account.viewTracker.scheduledMessagesViewForLocation(chatLocationInput) }
        if case .customLink = mode { return customLink }
        return history()
    }

    switch location {
    case let .Initial(count, scroll):
        var preloaded = false
        var fadeIn = false
        let emptyCustomLink: ChatHistoryViewSignal = .single((EngineRawMessageHistoryView(tag: nil, namespaces: .all, entries: [], holeEarlier: false, holeLater: false, isLoading: false), .Generic, nil))
        let signal = modeSignal({
            if let tag {
                return account.viewTracker.aroundMessageHistoryViewForLocation(chatLocationInput, index: .upperBound, anchorIndex: .upperBound, count: count, ignoreRelatedChats: ignoreRelatedChats, fixedCombinedReadStates: nil, tag: tag, orderStatistics: includeCombinedLocation ? [.combinedLocation] : [])
            }
            if let initialThreadView, case .thread = _chatLocation { return initialThreadView }
            return reads?.interest(chatLocationInput) ?? account.viewTracker.aroundMessageOfInterestHistoryViewForLocation(chatLocationInput, count: count, tag: tag, orderStatistics: includeCombinedLocation ? [.combinedLocation] : [])
        }, customLink: emptyCustomLink)

        let isPeerHiddenByCollapsedCommunity: Signal<Bool, NoError>
        if case let .peer(peerId) = _chatLocation {
            isPeerHiddenByCollapsedCommunity = context.engine.peers.isHiddenByCollapsedCommunity(peerId: peerId) |> distinctUntilChanged
        } else {
            isPeerHiddenByCollapsedCommunity = .single(false)
        }

        return combineLatest(signal, isPeerHiddenByCollapsedCommunity) |> map { viewData, isHiddenByCollapsed -> ChatHistoryViewUpdate in
            let (view, updateType, initialData) = viewData
            let isInChatList = view.isAddedToChatList || isHiddenByCollapsed
            let combinedInitialData = extractAdditionalData(view: view, initialData: initialData, chatLocation: _chatLocation)
            let genericType = ChatHistoryViewUpdateType.Generic(type: updateType)

            if preloaded { return .HistoryView(view: view, type: genericType, scrollPosition: nil, initialData: combinedInitialData) }
            if view.isLoading { return .Loading(initialData: combinedInitialData, type: genericType) }

            var scrollPosition: ChatHistoryViewScrollPosition?
            var canScrollToRead = isInChatList
            if case let .thread(message) = _chatLocation {
                canScrollToRead = canScrollToRead || !message.isForumPost
                if tag == nil, message.isForumPost, view.maxReadIndex == nil, case let .message(index) = view.anchorIndex {
                    let position = TableScrollState.top(id: AnyHashable(0), innerId: nil, animated: false, focus: .init(focus: false), inset: 0)
                    scrollPosition = .index(index: .message(index), position: position, directionHint: .Up, animated: false)
                }
            }

            var waitsForHistory = false
            if let maxReadIndex = view.maxReadIndex, tag == nil, canScrollToRead {
                scrollPosition = .unread(index: maxReadIndex)
                let targetIndex = view.entries.firstIndex(where: { $0.index >= maxReadIndex }) ?? 0
                let nearLaterEnd = targetIndex + 40 >= view.entries.count
                if (view.holeEarlier && targetIndex <= 40) || (view.holeLater && nearLaterEnd) {
                    waitsForHistory = true
                } else if view.holeEarlier && nearLaterEnd {
                    if case let .peer(peerId) = _chatLocation, case let .peer(readStates)? = view.fixedReadStates {
                        let incoming = view.entries.lazy.filter { !$0.message.flags.intersection(.IsIncomingMask).isEmpty }
                        waitsForHistory = readStates[peerId]?.count != Int32(incoming.count)
                    } else {
                        waitsForHistory = true
                    }
                }
            } else if isInChatList, tag == nil, let opaqueState = (initialData?.storedInterfaceState).flatMap(_internal_decodeStoredChatInterfaceState) {
                if let historyScrollState = ChatInterfaceState.parse(opaqueState)?.historyScrollState {
                    scrollPosition = .positionRestoration(index: historyScrollState.messageIndex, relativeOffset: CGFloat(historyScrollState.relativeOffset))
                }
            } else {
                waitsForHistory = (!isInChatList && view.holeEarlier && view.entries.count <= 2) ||
                    (view.entries.isEmpty && (view.holeEarlier || view.holeLater))
            }

            if waitsForHistory {
                fadeIn = true
                return .Loading(initialData: combinedInitialData, type: genericType)
            }
            if let scroll, updateType == .Initial, scrollPosition == nil { scrollPosition = .scroll(scroll) }
            preloaded = true
            return .HistoryView(view: view, type: .Initial(fadeIn: fadeIn), scrollPosition: scrollPosition, initialData: combinedInitialData)
        }

    case let .InitialSearch(searchLocation, count, cachedAnchor):
        var preloaded = false
        var pinnedCachedAnchor = false
        var fadeIn = false

        let messageId: EngineMessage.Id
        let searchFocus: (EngineMessage.Index) -> TableScrollFocus
        let signal: ChatHistoryViewSignal
        switch searchLocation {
        case let .index(index, text, range):
            messageId = index.id
            searchFocus = { .init(focus: $0 == index, string: text, range: range) }
            signal = modeSignal { window(.message(index), .message(index)) }
        case let .id(id, text, range):
            messageId = id
            searchFocus = { .init(focus: $0.id == id, string: text, range: range) }
            signal = modeSignal {
                reads?.message(chatLocationInput, id, ignoreRelatedChats, cachedAnchor) ?? account.viewTracker.aroundIdMessageHistoryViewForLocation(chatLocationInput, count: count, ignoreRelatedChats: ignoreRelatedChats, messageId: id, tag: tag, orderStatistics: includeCombinedLocation ? [.combinedLocation] : [], includeAnchorWhileLoading: cachedAnchor)
            }
        }

        return signal |> map { view, updateType, initialData -> ChatHistoryViewUpdate in
            let combinedInitialData = extractAdditionalData(view: view, initialData: initialData, chatLocation: _chatLocation)
            let reportedGenericType: ChatHistoryViewUpdateType = pinnedCachedAnchor ? .Generic(type: .Generic) : .Generic(type: updateType)
            let anchorIndex = view.anchorIndex
            let targetIndex = preloaded ? 0 : (view.entries.firstIndex { anchorIndex.isLessOrEqual(to: $0.index) } ?? 0)
            let waitsForHistory = !preloaded && ((view.holeEarlier && targetIndex <= count / 2) || (view.holeLater && view.entries.count - targetIndex <= count / 2))

            if cachedAnchor, view.isAnchorOnlyWhileLoading || waitsForHistory,
               let anchorView = view.isAnchorOnlyWhileLoading ? view : view.anchorOnlyWhileLoading(),
               case let .message(anchorIndex) = anchorView.anchorIndex {
                if pinnedCachedAnchor {
                    return .HistoryView(view: anchorView, type: reportedGenericType, scrollPosition: nil, initialData: combinedInitialData)
                }
                pinnedCachedAnchor = true
                let scroll = TableScrollState.center(id: 0, innerId: nil, animated: false, focus: searchFocus(anchorIndex), inset: 0)
                return .HistoryView(view: anchorView, type: .Initial(fadeIn: false), scrollPosition: .index(index: .message(anchorIndex), position: scroll, directionHint: .Down, animated: false), initialData: combinedInitialData)
            }

            if cachedAnchor, pinnedCachedAnchor, view.isLoading, view.entries.isEmpty {
                return .HistoryView(view: view, type: .Generic(type: .Generic), scrollPosition: nil, initialData: combinedInitialData)
            }
            if preloaded {
                return .HistoryView(view: view, type: .Generic(type: updateType), scrollPosition: nil, initialData: combinedInitialData)
            }
            if waitsForHistory {
                fadeIn = true
                return .Loading(initialData: combinedInitialData, type: reportedGenericType)
            }

            let reportUpdateType: ChatHistoryViewUpdateType = updateType == .FillHole ? .Generic(type: updateType) : .Initial(fadeIn: fadeIn)
            preloaded = true

            if pinnedCachedAnchor {
                return .HistoryView(view: view, type: .Generic(type: .Generic), scrollPosition: .keepInPlace(messageId: messageId), initialData: combinedInitialData)
            }

            let scroll: TableScrollState = view.entries.count > targetIndex
                ? .center(id: ChatHistoryEntryId.message(view.entries[targetIndex].message), innerId: nil, animated: false, focus: searchFocus(view.entries[targetIndex].index), inset: 0)
                : .none(liveUpdate: false)
            return .HistoryView(view: view, type: reportUpdateType, scrollPosition: .index(index: anchorIndex, position: scroll, directionHint: .Down, animated: false), initialData: combinedInitialData)
        }

    case let .Navigation(index, anchorIndex, _, _), let .Scroll(index, anchorIndex, _, _, _, _):
        let chatScrollPosition: ChatHistoryViewScrollPosition? = {
            guard case let .Scroll(_, _, sourceIndex, scrollPosition, _, animated) = location else { return nil }
            return .index(index: index, position: scrollPosition, directionHint: sourceIndex > index ? .Down : .Up, animated: animated)
        }()
        var first = true
        let signal = modeSignal {
            window(index, anchorIndex, states: fixedCombinedReadStates?(), keeping: chatScrollPosition == nil ? keptMessageIds : [])
        }
        return signal |> map { view, updateType, initialData -> ChatHistoryViewUpdate in
            let combinedInitialData = extractAdditionalData(view: view, initialData: initialData, chatLocation: _chatLocation)
            if chatScrollPosition != nil, view.isLoading || (view.entries.isEmpty && (view.holeEarlier || view.holeLater)) {
                return .Loading(initialData: combinedInitialData, type: .Generic(type: updateType))
            }
            defer { first = false }
            return .HistoryView(view: view, type: .Generic(type: first ? .UpdateVisible : updateType), scrollPosition: first ? chatScrollPosition : nil, initialData: combinedInitialData)
        }
    }
}

private func extractAdditionalData(view: EngineRawMessageHistoryView, initialData: EngineInitialMessageHistoryData?, chatLocation: ChatLocation) -> ChatHistoryCombinedInitialData {
    var result = ChatHistoryCombinedInitialData(initialData: initialData, buttonKeyboardMessage: view.topTaggedMessages.first)
    for data in view.additionalData {
        switch data {
        case let .cachedPeerData(id, value) where chatLocation == .peer(id):
            result.cachedData = value
        case let .cachedPeerDataMessages(id, value) where chatLocation == .peer(id):
            result.cachedDataMessages = value?.mapValues { [$0] }
        case let .message(messageId, messages): result.cachedDataMessages = [messageId: messages]
        case let .preferencesEntry(key, value):
            if key == PreferencesKeys.limitsConfiguration { result.limitsConfiguration = value?.get(LimitsConfiguration.self) ?? .defaultValue }
            if key == ApplicationSpecificPreferencesKeys.autoplayMedia { result.autoplayMedia = value?.get(AutoplayMediaPreferences.self) ?? .defaultSettings }
            if key == ApplicationSpecificPreferencesKeys.automaticMediaDownloadSettings { result.autodownloadSettings = value?.get(AutomaticMediaDownloadSettings.self) ?? .defaultSettings }
        default: break
        }
    }
    let preloadVideos = result.autoplayMedia.preloadVideos && result.autodownloadSettings.automaticDownload
        && (result.autodownloadSettings.categories.video.fileSize ?? 0) >= 5 * 1024 * 1024
    result.autoplayMedia = result.autoplayMedia.with(\.preloadVideos, preloadVideos)
    return result
}

public func preloadedChatHistoryViewForLocation(_ location: ChatHistoryLocation, context: any AccountContextProtocol, chatLocation: ChatLocation, chatLocationContextHolder: Atomic<ChatLocationContextHolder?>, tag: EngineHistoryViewInputTag?) -> Signal<ChatHistoryViewUpdate, NoError> {
    (chatHistoryViewForLocation(location, context: context, chatLocation: chatLocation, fixedCombinedReadStates: nil, tag: tag, chatLocationContextHolder: chatLocationContextHolder)
        |> castError(Bool.self)
        |> mapToSignal { update -> Signal<ChatHistoryViewUpdate, Bool> in
            switch update {
            case .Loading(_, .Generic(.FillHole)), .HistoryView(_, .Generic(.FillHole), _, _): return .fail(true)
            default: return .single(update)
            }
        })
    |> restartIfError
}

public struct ThreadInfo {
    public var message: ChatReplyThreadMessage
    public var isChannelPost: Bool
    public var isMonoforumPost: Bool
    public var contextHolder: Atomic<ChatLocationContextHolder?>

    public init(message: ChatReplyThreadMessage, isChannelPost: Bool, isMonoforumPost: Bool, contextHolder: Atomic<ChatLocationContextHolder?>) {
        self.message = message
        self.isChannelPost = isChannelPost
        self.isMonoforumPost = isMonoforumPost
        self.contextHolder = contextHolder
    }
}

public enum ThreadSubject {
    case channelPost(EngineMessage.Id)
    case groupMessage(EngineMessage.Id)
}

public enum MissingThread {
    case post, topic, message

    public func say(in window: PlatformWindow) {
        LoomAppUI.info(self == .post ? L.chat.discussionMessageDeleted : self == .topic ? L.chatSend.failureTopicDeleted : L.chat.openMessageNotExist, for: window)
    }
}

public extension Signal where E == FetchChannelReplyThreadMessageError {
    func saying(_ missing: MissingThread, in window: PlatformWindow, while isWanted: (() -> Bool)? = nil) -> Signal<T, NoError> {
        self |> deliverOnMainQueue |> `catch` { _ in
            if isWanted?() != false { missing.say(in: window) }
            return .complete()
        }
    }
}

public func fetchAndPreloadReplyThreadInfo(context: any AccountContextProtocol, subject: ThreadSubject, atMessageId: EngineMessage.Id? = nil, preload: Bool = true) -> Signal<ThreadInfo, FetchChannelReplyThreadMessageError> {
    let messageId: EngineMessage.Id
    switch subject {
    case let .channelPost(id), let .groupMessage(id): messageId = id
    }
    return context.engine.messages.fetchChannelReplyThreadMessage(messageId: messageId, atMessageId: atMessageId?.id)
    |> mapToSignal { replyThreadMessage -> Signal<ThreadInfo, FetchChannelReplyThreadMessageError> in
        let holder = Atomic<ChatLocationContextHolder?>(value: nil)
        let info = ThreadInfo(message: replyThreadMessage, isChannelPost: replyThreadMessage.isChannelPost, isMonoforumPost: replyThreadMessage.isMonoforumPost, contextHolder: holder)
        guard preload, !replyThreadMessage.isNotAvailable else { return .single(info) }
        let input: ChatHistoryLocation
        switch replyThreadMessage.initialAnchor {
        case .automatic:
            input = atMessageId.map { .InitialSearch(location: .id($0, nil, nil), count: 40) } ?? .Initial(count: 40, scrollPosition: nil)
        case let .lowerBoundMessage(index):
            input = .Navigation(index: .message(index), anchorIndex: .message(index), count: 40, side: .upper)
        }
        return preloadedChatHistoryViewForLocation(input, context: context, chatLocation: .thread(replyThreadMessage), chatLocationContextHolder: holder, tag: nil)
        |> mapToSignal { update -> Signal<ThreadInfo, NoError> in
            guard case .HistoryView = update else { return .complete() }
            return .single(info)
        }
        |> take(1)
        |> castError(FetchChannelReplyThreadMessageError.self)
    }
}
