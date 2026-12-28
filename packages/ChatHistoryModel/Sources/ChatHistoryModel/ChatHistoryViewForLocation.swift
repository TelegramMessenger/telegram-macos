import Foundation
import Strings
import Postbox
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
    case index(MessageIndex, String?, NSRange?)
    case id(MessageId, String?, NSRange?)
}

public struct ChatHistoryLocationInput: ValueEquatable {
    public var content: ChatHistoryLocation
    public var id: Int32
    public var tag: HistoryViewInputTag?
    public var chatLocation: ChatLocation
    public var keptMessageIds: Set<MessageId>

    public init(content: ChatHistoryLocation, chatLocation: ChatLocation, tag: HistoryViewInputTag?, id: Int32, keptMessageIds: Set<MessageId> = []) {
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
    case Navigation(index: MessageHistoryAnchorIndex, anchorIndex: MessageHistoryAnchorIndex, count: Int, side: TableSavingSide)
    case Scroll(index: MessageHistoryAnchorIndex, anchorIndex: MessageHistoryAnchorIndex, sourceIndex: MessageHistoryAnchorIndex, scrollPosition: TableScrollState, count: Int, animated: Bool)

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
    case keepInPlace(messageId: MessageId)
    case unread(index: MessageIndex)
    case scroll(TableScrollState)
    case positionRestoration(index: MessageIndex, relativeOffset: CGFloat)
    case index(index: MessageHistoryAnchorIndex, position: TableScrollState, directionHint: ListViewScrollToItemDirectionHint, animated: Bool)
}

public struct ChatHistoryCombinedInitialData {
    public var initialData: InitialMessageHistoryData? = nil
    public var buttonKeyboardMessage: Message? = nil
    public var cachedData: CachedPeerData? = nil
    public var cachedDataMessages: [MessageId: [Message]]? = nil
    public var limitsConfiguration: LimitsConfiguration = .defaultValue
    public var autoplayMedia: AutoplayMediaPreferences = .defaultSettings
    public var autodownloadSettings: AutomaticMediaDownloadSettings = .defaultSettings

    public static let empty = ChatHistoryCombinedInitialData()
}

public enum ChatHistoryViewUpdateType: Equatable {
    case Initial(fadeIn: Bool)
    case Generic(type: ViewUpdateType)
}

public enum ChatHistoryViewUpdate {
    case Loading(initialData: ChatHistoryCombinedInitialData, type: ChatHistoryViewUpdateType)
    case HistoryView(view: MessageHistoryView, type: ChatHistoryViewUpdateType, scrollPosition: ChatHistoryViewScrollPosition?, initialData: ChatHistoryCombinedInitialData)
}

public func chatHistoryViewForLocation(_ location: ChatHistoryLocation, context: any AccountContextProtocol, chatLocation _chatLocation: ChatLocation, fixedCombinedReadStates: (() -> MessageHistoryViewReadState?)?, tag: HistoryViewInputTag?, mode: ChatMode = .history, additionalData: [AdditionalMessageHistoryViewData] = [], orderStatistics: MessageHistoryViewOrderStatistics = [], chatLocationContextHolder: Atomic<ChatLocationContextHolder?> = Atomic(value: nil), chatLocationInput: ChatLocationInput? = nil, keptMessageIds: Set<MessageId> = [], initialThreadView: Signal<(MessageHistoryView, ViewUpdateType, InitialMessageHistoryData?), NoError>? = nil) -> Signal<ChatHistoryViewUpdate, NoError> {
    if case let .customChatContents(contents) = mode {
        return contents.historyView |> map { .HistoryView(view: $0.0, type: .Generic(type: $0.1), scrollPosition: nil, initialData: .init()) }
    }

    let account = context.account
    let chatLocationInput = chatLocationInput ?? context.chatLocationInput(for: _chatLocation, contextHolder: chatLocationContextHolder)
    let ignoreRelatedChats: Bool = { if case .tag(.pinned) = tag { return true }; return false }()

    typealias ViewSignal = Signal<(MessageHistoryView, ViewUpdateType, InitialMessageHistoryData?), NoError>
    func modeSignal(_ history: () -> ViewSignal, customLink: ViewSignal = .complete()) -> ViewSignal {
        switch mode {
        case .history, .thread, .pinned, .customChatContents, .preview: return history()
        case .scheduled: return account.viewTracker.scheduledMessagesViewForLocation(chatLocationInput)
        case .customLink: return customLink
        }
    }

    switch location {
    case let .Initial(count, scroll):
        var preloaded = false
        var fadeIn = false
        let emptyCustomLink: ViewSignal = .single((MessageHistoryView(tag: nil, namespaces: .all, entries: [], holeEarlier: false, holeLater: false, isLoading: false), .Generic, nil))
        let signal = modeSignal({
            if let tag {
                return account.viewTracker.aroundMessageHistoryViewForLocation(chatLocationInput, index: .upperBound, anchorIndex: .upperBound, count: count, ignoreRelatedChats: ignoreRelatedChats, fixedCombinedReadStates: nil, tag: tag, orderStatistics: orderStatistics)
            }
            if let initialThreadView, case .thread = _chatLocation { return initialThreadView }
            return account.viewTracker.aroundMessageOfInterestHistoryViewForLocation(chatLocationInput, count: count, tag: tag, orderStatistics: orderStatistics, additionalData: additionalData)
        }, customLink: emptyCustomLink)

        let isPeerHiddenByCollapsedCommunity: Signal<Bool, NoError> = {
            if case let .peer(peerId) = _chatLocation {
                return context.engine.peers.isHiddenByCollapsedCommunity(peerId: peerId) |> distinctUntilChanged
            }
            return .single(false)
        }()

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
                    var incomingCount: Int32 = 0
                    for entry in view.entries where !entry.message.flags.intersection(.IsIncomingMask).isEmpty {
                        incomingCount += 1
                    }
                    if case let .peer(peerId) = _chatLocation, case let .peer(readStates)? = view.fixedReadStates {
                        waitsForHistory = readStates[peerId]?.count != incomingCount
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

        func searchFocus(at index: MessageIndex) -> TableScrollFocus {
            switch searchLocation {
            case let .id(id, text, range): return .init(focus: index.id == id, string: text, range: range)
            case let .index(target, text, range): return .init(focus: index == target, string: text, range: range)
            }
        }

        let signal = modeSignal {
            switch searchLocation {
            case let .index(index, _, _):
                return account.viewTracker.aroundMessageHistoryViewForLocation(chatLocationInput, index: .message(index), anchorIndex: .message(index), count: count, ignoreRelatedChats: ignoreRelatedChats, fixedCombinedReadStates: nil, tag: tag, orderStatistics: orderStatistics, additionalData: additionalData)
            case let .id(id, _, _):
                return account.viewTracker.aroundIdMessageHistoryViewForLocation(chatLocationInput, count: count, ignoreRelatedChats: ignoreRelatedChats, messageId: id, tag: tag, orderStatistics: orderStatistics, additionalData: additionalData, includeAnchorWhileLoading: cachedAnchor)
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
                let scroll = TableScrollState.center(id: 0, innerId: nil, animated: false, focus: searchFocus(at: anchorIndex), inset: 0)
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

            let reportUpdateType: ChatHistoryViewUpdateType = {
                if case .FillHole = updateType { return .Generic(type: updateType) }
                return .Initial(fadeIn: fadeIn)
            }()
            preloaded = true

            if pinnedCachedAnchor {
                let messageId: MessageId
                switch searchLocation {
                case let .id(id, _, _): messageId = id
                case let .index(index, _, _): messageId = index.id
                }
                return .HistoryView(view: view, type: .Generic(type: .Generic), scrollPosition: .keepInPlace(messageId: messageId), initialData: combinedInitialData)
            }

            let scroll: TableScrollState = view.entries.count > targetIndex
                ? .center(id: ChatHistoryEntryId.message(view.entries[targetIndex].message), innerId: nil, animated: false, focus: searchFocus(at: view.entries[targetIndex].index), inset: 0)
                : .none(liveUpdate: false)
            return .HistoryView(view: view, type: reportUpdateType, scrollPosition: .index(index: anchorIndex, position: scroll, directionHint: .Down, animated: false), initialData: combinedInitialData)
        }

    case let .Navigation(index, anchorIndex, count, _), let .Scroll(index, anchorIndex, _, _, count, _):
        let chatScrollPosition: ChatHistoryViewScrollPosition? = {
            guard case let .Scroll(_, _, sourceIndex, scrollPosition, _, animated) = location else { return nil }
            return .index(index: index, position: scrollPosition, directionHint: sourceIndex > index ? .Down : .Up, animated: animated)
        }()
        var first = true
        let signal = modeSignal {
            account.viewTracker.aroundMessageHistoryViewForLocation(chatLocationInput, index: index, anchorIndex: anchorIndex, count: count, ignoreRelatedChats: ignoreRelatedChats, fixedCombinedReadStates: fixedCombinedReadStates?(), tag: tag, orderStatistics: orderStatistics, additionalData: additionalData, keepingMessageIdsUnderHoles: chatScrollPosition == nil ? keptMessageIds : [])
        }
        return signal |> map { view, updateType, initialData -> ChatHistoryViewUpdate in
            let combinedInitialData = extractAdditionalData(view: view, initialData: initialData, chatLocation: _chatLocation)
            if chatScrollPosition != nil, view.isLoading || (view.entries.isEmpty && (view.holeEarlier || view.holeLater)) {
                return .Loading(initialData: combinedInitialData, type: .Generic(type: updateType))
            }
            if first {
                first = false
                return .HistoryView(view: view, type: .Generic(type: .UpdateVisible), scrollPosition: chatScrollPosition, initialData: combinedInitialData)
            }
            return .HistoryView(view: view, type: .Generic(type: updateType), scrollPosition: nil, initialData: combinedInitialData)
        }
    }
}

private func extractAdditionalData(view: MessageHistoryView, initialData: InitialMessageHistoryData?, chatLocation: ChatLocation) -> ChatHistoryCombinedInitialData {
    var result = ChatHistoryCombinedInitialData(initialData: initialData, buttonKeyboardMessage: view.topTaggedMessages.first)
    for data in view.additionalData {
        switch data {
        case let .cachedPeerData(peerIdValue, value):
            if case .peer(peerIdValue) = chatLocation { result.cachedData = value }
        case let .cachedPeerDataMessages(peerIdValue, value):
            if case .peer(peerIdValue) = chatLocation { result.cachedDataMessages = value?.mapValues { [$0] } }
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

public func preloadedChatHistoryViewForLocation(_ location: ChatHistoryLocation, context: any AccountContextProtocol, chatLocation: ChatLocation, chatLocationContextHolder: Atomic<ChatLocationContextHolder?>, tag: HistoryViewInputTag?, additionalData: [AdditionalMessageHistoryViewData]) -> Signal<ChatHistoryViewUpdate, NoError> {
    (chatHistoryViewForLocation(location, context: context, chatLocation: chatLocation, fixedCombinedReadStates: nil, tag: tag, additionalData: additionalData, chatLocationContextHolder: chatLocationContextHolder)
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
    case channelPost(MessageId)
    case groupMessage(MessageId)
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

public func fetchAndPreloadReplyThreadInfo(context: any AccountContextProtocol, subject: ThreadSubject, atMessageId: MessageId? = nil, preload: Bool = true) -> Signal<ThreadInfo, FetchChannelReplyThreadMessageError> {
    let messageId: MessageId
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
        return preloadedChatHistoryViewForLocation(input, context: context, chatLocation: .thread(replyThreadMessage), chatLocationContextHolder: holder, tag: nil, additionalData: [])
        |> mapToSignal { update -> Signal<ThreadInfo, NoError> in
            guard case .HistoryView = update else { return .complete() }
            return .single(info)
        }
        |> take(1)
        |> castError(FetchChannelReplyThreadMessageError.self)
    }
}
