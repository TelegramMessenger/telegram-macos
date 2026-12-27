import Foundation
import Strings
import Postbox
import SwiftSignalKit
import TelegramCore
import ChatInputText
import TelegramContext
import TelegramUtils
import TelegramMediaImages

public struct ChatInterfaceSelectionState: Equatable {
    public let selectedIds: Set<MessageId>
    public let lastSelectedId: MessageId?

    public init(selectedIds: Set<MessageId>, lastSelectedId: MessageId?) {
        self.selectedIds = selectedIds
        self.lastSelectedId = lastSelectedId
    }

    public func withUpdatedSelectedIds(_ ids: Set<MessageId>) -> ChatInterfaceSelectionState {
        ChatInterfaceSelectionState(selectedIds: ids, lastSelectedId: lastSelectedId)
    }
}

public struct ChatInterfaceMessageEffect: Equatable, Codable {
    public var effect: AvailableMessageEffects.MessageEffect
    public var fromRect: NSRect?

    public init(effect: AvailableMessageEffects.MessageEffect, fromRect: NSRect?) {
        self.effect = effect
        self.fromRect = fromRect
    }
}

public struct ChatInterfaceMessageActionsState: Codable, Equatable {
    private typealias MessageIdKeys = (peer: StringCodingKey, namespace: StringCodingKey, id: StringCodingKey)
    private static let closedKeyboardKeys: MessageIdKeys = ("cb.p", "cb.n", "cb.i")
    private static let processedReplyKeys: MessageIdKeys = ("pb.p", "pb.n", "pb.i")

    public let closedButtonKeyboardMessageId: MessageId?
    public let processedSetupReplyMessageId: MessageId?

    public var isEmpty: Bool { closedButtonKeyboardMessageId == nil && processedSetupReplyMessageId == nil }

    public init(closedButtonKeyboardMessageId: MessageId? = nil, processedSetupReplyMessageId: MessageId? = nil) {
        self.closedButtonKeyboardMessageId = closedButtonKeyboardMessageId
        self.processedSetupReplyMessageId = processedSetupReplyMessageId
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        closedButtonKeyboardMessageId = Self.decodeMessageId(from: container, keys: Self.closedKeyboardKeys)
        processedSetupReplyMessageId = Self.decodeMessageId(from: container, keys: Self.processedReplyKeys)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        try Self.encodeMessageId(closedButtonKeyboardMessageId, to: &container, keys: Self.closedKeyboardKeys)
        try Self.encodeMessageId(processedSetupReplyMessageId, to: &container, keys: Self.processedReplyKeys)
    }

    private static func decodeMessageId(from container: KeyedDecodingContainer<StringCodingKey>, keys: MessageIdKeys) -> MessageId? {
        guard let peerId = try? container.decodeIfPresent(Int64.self, forKey: keys.peer),
              let namespace = try? container.decodeIfPresent(Int32.self, forKey: keys.namespace),
              let id = try? container.decodeIfPresent(Int32.self, forKey: keys.id) else { return nil }
        return MessageId(peerId: PeerId(peerId), namespace: namespace, id: id)
    }

    private static func encodeMessageId(_ id: MessageId?, to container: inout KeyedEncodingContainer<StringCodingKey>, keys: MessageIdKeys) throws {
        if let id {
            try container.encode(id.peerId.toInt64(), forKey: keys.peer)
            try container.encode(id.namespace, forKey: keys.namespace)
            try container.encode(id.id, forKey: keys.id)
        } else {
            try container.encodeNil(forKey: keys.peer)
            try container.encodeNil(forKey: keys.namespace)
            try container.encodeNil(forKey: keys.id)
        }
    }

    public func withUpdatedClosedButtonKeyboardMessageId(_ id: MessageId?) -> ChatInterfaceMessageActionsState {
        ChatInterfaceMessageActionsState(closedButtonKeyboardMessageId: id, processedSetupReplyMessageId: processedSetupReplyMessageId)
    }

    public func withUpdatedProcessedSetupReplyMessageId(_ id: MessageId?) -> ChatInterfaceMessageActionsState {
        ChatInterfaceMessageActionsState(closedButtonKeyboardMessageId: closedButtonKeyboardMessageId, processedSetupReplyMessageId: id)
    }
}

public struct ChatInterfaceHistoryScrollState: Codable, Equatable {
    public let messageIndex: MessageIndex
    public let relativeOffset: Double

    public init(messageIndex: MessageIndex, relativeOffset: Double) {
        self.messageIndex = messageIndex
        self.relativeOffset = relativeOffset
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        let messageId = MessageId(
            peerId: PeerId(try container.decode(Int64.self, forKey: "m.p")),
            namespace: try container.decode(Int32.self, forKey: "m.n"),
            id: try container.decode(Int32.self, forKey: "m.i")
        )
        self.messageIndex = MessageIndex(id: messageId, timestamp: try container.decode(Int32.self, forKey: "m.t"))
        self.relativeOffset = try container.decode(Double.self, forKey: "ro")
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        try container.encode(messageIndex.timestamp, forKey: "m.t")
        try container.encode(messageIndex.id.peerId.toInt64(), forKey: "m.p")
        try container.encode(messageIndex.id.namespace, forKey: "m.n")
        try container.encode(messageIndex.id.id, forKey: "m.i")
        try container.encode(relativeOffset, forKey: "ro")
    }
}

public enum EditStateLoading: Equatable {
    case none
    case loading
    case progress(Float)
}

public struct OpaqueEditedImageData: ValueEquatable {
    private let value: Any
    private let isEqual: (Any) -> Bool

    public init<T: Equatable>(_ value: T) {
        self.value = value
        self.isEqual = { ($0 as? T) == value }
    }

    public func unwrap<T>(as _: T.Type = T.self) -> T? { value as? T }
    public func isValueEqual(to other: OpaqueEditedImageData) -> Bool { isEqual(other.value) }
}

public final class ChatEditState: ValueEquatable {
    public let inputState: ChatTextInputState
    public let originalMedia: Media?
    public let message: Message
    public let editMedia: RequestEditMessageMedia
    public let loadingState: EditStateLoading
    public let editedData: OpaqueEditedImageData?
    public let invertMedia: Bool
    public let addedMedia: Bool
    public let disableUrlPreview: String?
    public let linkBelowMessage: Bool
    public let largeMedia: Bool?

    public init(message: Message, originalMedia: Media? = nil, state: ChatTextInputState? = nil, loadingState: EditStateLoading = .none, editMedia: RequestEditMessageMedia = .keep, editedData: OpaqueEditedImageData? = nil, invertMedia: Bool? = nil, addedMedia: Bool = false, disableUrlPreview: String? = nil, linkBelowMessage: Bool = true, largeMedia: Bool? = nil) {
        self.message = message
        self.originalMedia = originalMedia ?? message.anyMedia
        if let state {
            self.inputState = state
        } else {
            let textRange = 0 ..< message.text.length
            let attributes = (message.attributes.last { $0 is TextEntitiesMessageAttribute } as? TextEntitiesMessageAttribute).map {
                chatTextAttributes(from: $0).compactMap { value -> ChatTextInputAttribute? in
                    let range = value.range.clamped(to: textRange)
                    return range.isEmpty ? nil : value.updateRange(range)
                }
            } ?? []
            self.inputState = Updated_ChatTextInputState(string: message.text, attributes: attributes).fencingPreBlocks.textInputState()
        }
        self.invertMedia = invertMedia ?? message.invertMedia
        self.loadingState = loadingState
        self.editMedia = editMedia
        self.editedData = editedData
        self.addedMedia = addedMedia
        self.disableUrlPreview = disableUrlPreview
        self.linkBelowMessage = linkBelowMessage
        self.largeMedia = largeMedia
    }

    public var canEditMedia: Bool {
        !message.media.isEmpty && (message.media[0] is TelegramMediaImage || message.media[0] is TelegramMediaFile) && message.pendingProcessingAttribute == nil
    }

    private func copy(message: Message? = nil, originalMedia: Media?? = nil, state: ChatTextInputState? = nil, loadingState: EditStateLoading? = nil, editMedia: RequestEditMessageMedia? = nil, editedData: OpaqueEditedImageData?? = nil, invertMedia: Bool? = nil, addedMedia: Bool? = nil, disableUrlPreview: String?? = nil, linkBelowMessage: Bool? = nil, largeMedia: Bool?? = nil) -> ChatEditState {
        ChatEditState(
            message: message ?? self.message, originalMedia: originalMedia ?? self.originalMedia,
            state: state ?? self.inputState, loadingState: loadingState ?? self.loadingState,
            editMedia: editMedia ?? self.editMedia, editedData: editedData ?? self.editedData,
            invertMedia: invertMedia ?? self.invertMedia, addedMedia: addedMedia ?? self.addedMedia,
            disableUrlPreview: disableUrlPreview ?? self.disableUrlPreview,
            linkBelowMessage: linkBelowMessage ?? self.linkBelowMessage, largeMedia: largeMedia ?? self.largeMedia
        )
    }

    public func withUpdatedMedia(_ media: Media) -> ChatEditState {
        copy(
            message: message.withUpdatedMedia([media]).withUpdatedStableVersion(stableVersion: message.stableVersion + 1),
            originalMedia: originalMedia ?? message.anyMedia,
            editMedia: .update(AnyMediaReference.standalone(media: media)),
            addedMedia: message.media.isEmpty || addedMedia
        )
    }

    public func withUpdatedLoadingState(_ loadingState: EditStateLoading) -> ChatEditState { copy(loadingState: loadingState) }
    public func withUpdated(state: ChatTextInputState) -> ChatEditState { copy(state: state) }
    public func withUpdatedEditedData(_ editedData: OpaqueEditedImageData?) -> ChatEditState { copy(editedData: .some(editedData)) }
    public func withUpdatedDisableUrlPreview(_ disableUrlPreview: String?) -> ChatEditState { copy(disableUrlPreview: .some(disableUrlPreview)) }
    public func withUpdatedLinkBelowMessage(_ value: Bool) -> ChatEditState { copy(linkBelowMessage: value) }
    public func withUpdatedLargeMedia(_ value: Bool?) -> ChatEditState { copy(largeMedia: .some(value)) }
    public func withUpdatedInvertMedia(_ invertMedia: Bool) -> ChatEditState { copy(invertMedia: invertMedia) }

    public func isValueEqual(to other: ChatEditState) -> Bool {
        let lhs = self
        let rhs = other
        return lhs.message.id == rhs.message.id && lhs.message.stableId == rhs.message.stableId && lhs.inputState == rhs.inputState
            && lhs.loadingState == rhs.loadingState && lhs.editMedia == rhs.editMedia && lhs.editedData == rhs.editedData
            && lhs.invertMedia == rhs.invertMedia && lhs.addedMedia == rhs.addedMedia && lhs.disableUrlPreview == rhs.disableUrlPreview
            && lhs.linkBelowMessage == rhs.linkBelowMessage && lhs.largeMedia == rhs.largeMedia
    }
}

public enum ChatUnfinishedEdits {
    private struct Key: Hashable { let account: AccountRecordId, peerId: PeerId, threadId: Int64? }
    private static let states = Atomic<[Key: ChatEditState]>(value: [:])

    public static func keep(_ state: ChatEditState?, _ context: any AccountContextProtocol, peerId: PeerId, threadId: Int64?) {
        _ = states.modify { var states = $0; states[Key(account: context.account.id, peerId: peerId, threadId: threadId)] = state; return states }
    }

    static func state(_ context: (any AccountContextProtocol)?, peerId: PeerId?, threadId: Int64?) -> ChatEditState? {
        guard let context, let peerId else { return nil }
        return states.with { $0[Key(account: context.account.id, peerId: peerId, threadId: threadId)] }
    }
}

public struct ChatInterfaceState: Codable, ValueEquatable {
    public struct ChannelSuggestPost: Equatable {
        public enum Mode: Equatable {
            case new
            case suggest(MessageId)
            case edit(MessageId)
        }
        public var amount: CurrencyAmount?
        public var date: Int32?
        public var mode: Mode

        public init(amount: CurrencyAmount?, date: Int32?, mode: Mode) {
            self.amount = amount
            self.date = date
            self.mode = mode
        }

        public var attribute: SuggestedPostMessageAttribute {
            SuggestedPostMessageAttribute(amount: amount, timestamp: date, state: nil)
        }
    }

    public private(set) var historyScrollState: ChatInterfaceHistoryScrollState?
    public private(set) var editState: ChatEditState?
    public private(set) var timestamp: Int32
    public private(set) var inputState: ChatTextInputState
    public private(set) var replyMessageId: EngineMessageReplySubject?
    public private(set) var replyMessage: Message?
    public private(set) var themeEditing: Bool
    public private(set) var forwardMessageIds: [MessageId]
    public private(set) var hideSendersName: Bool
    public private(set) var hideCaptions: Bool
    public private(set) var suggestPost: ChannelSuggestPost?
    public private(set) var linkBelowMessage: Bool
    public private(set) var largeMedia: Bool?
    public private(set) var tempSenderName: Bool?
    public private(set) var forwardMessages: [Message]
    public private(set) var dismissedPinnedMessageId: [MessageId]
    public private(set) var composeDisableUrlPreview: String?
    public private(set) var dismissedForceReplyId: MessageId?
    public private(set) var revealedSpoilers: Set<MessageId>
    public private(set) var messageActionsState: ChatInterfaceMessageActionsState
    public private(set) var messageEffect: ChatInterfaceMessageEffect?

    public var historyScrollMessageIndex: MessageIndex? { historyScrollState?.messageIndex }
    public var effectiveComposeDisableUrlPreview: String? { editState != nil ? editState?.disableUrlPreview : composeDisableUrlPreview }
    public var effectiveLinkBelowMessage: Bool { editState?.linkBelowMessage ?? linkBelowMessage }
    public var effectiveLargeMedia: Bool? { editState != nil ? editState?.largeMedia : largeMedia }

    public func isValueEqual(to rhs: ChatInterfaceState) -> Bool {
        historyScrollState == rhs.historyScrollState && editState == rhs.editState && timestamp == rhs.timestamp
            && inputState == rhs.inputState && replyMessageId == rhs.replyMessageId && forwardMessageIds == rhs.forwardMessageIds
            && dismissedPinnedMessageId == rhs.dismissedPinnedMessageId && composeDisableUrlPreview == rhs.composeDisableUrlPreview
            && dismissedForceReplyId == rhs.dismissedForceReplyId && messageActionsState == rhs.messageActionsState
            && isEqualMessageList(lhs: forwardMessages, rhs: rhs.forwardMessages) && hideSendersName == rhs.hideSendersName
            && themeEditing == rhs.themeEditing && hideCaptions == rhs.hideCaptions && revealedSpoilers == rhs.revealedSpoilers
            && tempSenderName == rhs.tempSenderName && linkBelowMessage == rhs.linkBelowMessage && largeMedia == rhs.largeMedia
            && messageEffect == rhs.messageEffect && suggestPost == rhs.suggestPost
    }

    public static func parse(_ state: OpaqueChatInterfaceState?, peerId: PeerId?, threadId: Int64?, context: (any AccountContextProtocol)?) -> ChatInterfaceState? {
        guard let state else { return nil }
        let decoded = state.opaqueData.flatMap { try? EngineDecoder.decode(ChatInterfaceState.self, from: $0) } ?? ChatInterfaceState()
        return decoded
            .withUpdatedSynchronizeableInputState(state.synchronizeableInputState)
            .updatedEditState { _ in ChatUnfinishedEdits.state(context, peerId: peerId, threadId: threadId) }
    }

    public init() { self.init(timestamp: 0) }

    public init(timestamp: Int32, inputState: ChatTextInputState = ChatTextInputState(),
                replyMessageId: EngineMessageReplySubject? = nil, replyMessage: Message? = nil,
                forwardMessageIds: [MessageId] = [], messageActionsState: ChatInterfaceMessageActionsState = ChatInterfaceMessageActionsState(),
                dismissedPinnedMessageId: [MessageId] = [], composeDisableUrlPreview: String? = nil,
                historyScrollState: ChatInterfaceHistoryScrollState? = nil, dismissedForceReplyId: MessageId? = nil,
                editState: ChatEditState? = nil, forwardMessages: [Message] = [],
                hideSendersName: Bool = false, themeEditing: Bool = false, hideCaptions: Bool = false,
                revealedSpoilers: Set<MessageId> = [], tempSenderName: Bool? = nil,
                linkBelowMessage: Bool = true, largeMedia: Bool? = nil,
                messageEffect: ChatInterfaceMessageEffect? = nil, suggestPost: ChannelSuggestPost? = nil) {
        self.timestamp = timestamp
        self.inputState = inputState
        self.replyMessageId = replyMessageId
        self.replyMessage = replyMessage
        self.forwardMessageIds = forwardMessageIds
        self.messageActionsState = messageActionsState
        self.dismissedPinnedMessageId = dismissedPinnedMessageId
        self.composeDisableUrlPreview = composeDisableUrlPreview
        self.historyScrollState = historyScrollState
        self.dismissedForceReplyId = dismissedForceReplyId
        self.editState = editState
        self.forwardMessages = forwardMessages
        self.hideSendersName = hideSendersName
        self.themeEditing = themeEditing
        self.hideCaptions = hideCaptions
        self.revealedSpoilers = revealedSpoilers
        self.tempSenderName = tempSenderName
        self.linkBelowMessage = linkBelowMessage
        self.largeMedia = largeMedia
        self.messageEffect = messageEffect
        self.suggestPost = suggestPost
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: StringCodingKey.self)
        self.init(
            timestamp: (try? c.decode(Int32.self, forKey: "ts")) ?? 0,
            inputState: (try? c.decode(ChatTextInputState.self, forKey: "is")) ?? ChatTextInputState(),
            replyMessageId: try c.decodeIfPresent(EngineMessageReplySubject.self, forKey: "reply"),
            forwardMessageIds: try c.decodeIfPresent(Data.self, forKey: "fm").map(EngineMessage.Id.decodeArrayFromData) ?? [],
            messageActionsState: try c.decodeIfPresent(ChatInterfaceMessageActionsState.self, forKey: "as") ?? ChatInterfaceMessageActionsState(),
            dismissedPinnedMessageId: try c.decodeIfPresent(Data.self, forKey: "dpl").map(EngineMessage.Id.decodeArrayFromData) ?? [],
            composeDisableUrlPreview: try c.decodeIfPresent(String.self, forKey: "dup"),
            historyScrollState: try c.decodeIfPresent(ChatInterfaceHistoryScrollState.self, forKey: "hss"),
            dismissedForceReplyId: try c.decodeIfPresent(MessageId.self, forKey: "dismissed_force_reply"),
            hideSendersName: try c.decodeIfPresent(Bool.self, forKey: "f.sn") ?? false,
            hideCaptions: try c.decodeIfPresent(Bool.self, forKey: "f.hc") ?? false,
            messageEffect: try c.decodeIfPresent(ChatInterfaceMessageEffect.self, forKey: "me")
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: StringCodingKey.self)
        try c.encode(timestamp, forKey: "ts")
        try c.encode(inputState, forKey: "is")
        try c.encodeIfPresent(replyMessageId, forKey: "reply")
        try c.encode(EngineMessage.Id.encodeArrayToData(forwardMessageIds), forKey: "fm")
        try c.encode(hideCaptions, forKey: "f.hc")
        try c.encode(hideSendersName, forKey: "f.sn")
        if messageActionsState.isEmpty { try c.encodeNil(forKey: "as") } else { try c.encode(messageActionsState, forKey: "as") }
        try c.encode(EngineMessage.Id.encodeArrayToData(dismissedPinnedMessageId), forKey: "dpl")
        if let composeDisableUrlPreview { try c.encode(composeDisableUrlPreview, forKey: "dup") } else { try c.encodeNil(forKey: "dup") }
        if let historyScrollState { try c.encode(historyScrollState, forKey: "hss") } else { try c.encodeNil(forKey: "hss") }
        try c.encodeIfPresent(dismissedForceReplyId, forKey: "dismissed_force_reply")
        try c.encodeIfPresent(messageEffect, forKey: "me")
    }

    public var synchronizeableInputState: SynchronizeableChatInputState? {
        guard !inputState.inputText.isEmpty || replyMessageId != nil else { return nil }
        return SynchronizeableChatInputState(
            replySubject: replyMessageId, text: inputState.inputText, entities: inputState.messageTextEntities(),
            timestamp: timestamp, textSelection: inputState.selectionRange, messageEffectId: messageEffect?.effect.id,
            suggestedPost: suggestPost.flatMap { $0.mode == .new ? .init(price: $0.amount, timestamp: $0.date) : nil }
        )
    }

    public func withUpdatedSynchronizeableInputState(_ state: SynchronizeableChatInputState?) -> ChatInterfaceState {
        guard let state else { return withUpdatedInputState(.init()).withUpdatedReplyMessageId(nil) }
        let selectRange = state.textSelection ?? state.text.length ..< state.text.length
        let updatedInput: ChatTextInputState
        if inputState.inputText == state.text && inputState.messageTextEntities() == state.entities {
            updatedInput = inputState.withUpdatedRange(selectRange)
        } else {
            let restored = ChatTextInputState(inputText: state.text, selectionRange: selectRange, attributes: chatTextAttributes(from: TextEntitiesMessageAttribute(entities: state.entities)))
            updatedInput = restored.textInputState().excludingAnalytics.textInputState()
        }
        return withUpdatedInputState(updatedInput).withUpdatedReplyMessageId(state.replySubject).withUpdatedTimestamp(state.timestamp)
    }

    private func updating(_ modify: (inout Self) -> Void) -> Self {
        var copy = self
        modify(&copy)
        return copy
    }

    public func withUpdatedInputState(_ inputState: ChatTextInputState) -> ChatInterfaceState {
        updating {
            if $0.editState == nil { $0.inputState = inputState }
            $0.editState = $0.editState?.withUpdated(state: inputState)
        }
    }

    public func withAddedDismissedPinnedIds(_ ids: [MessageId]) -> ChatInterfaceState { updating { $0.dismissedPinnedMessageId = ($0.dismissedPinnedMessageId + ids).uniqueElements } }
    public func withUpdatedDismissedForceReplyId(_ id: MessageId?) -> ChatInterfaceState { updating { $0.dismissedForceReplyId = id } }
    public func updatedEditState(_ f: (ChatEditState?) -> ChatEditState?) -> ChatInterfaceState { updating { $0.editState = f($0.editState) } }
    public func withEditMessage(_ message: Message) -> ChatInterfaceState { updating { $0.editState = ChatEditState(message: message) } }
    public func withoutEditMessage() -> ChatInterfaceState { updating { $0.editState = nil; $0.suggestPost = $0.suggestPost.flatMap { $0.mode == .new ? $0 : nil } } }
    public func withUpdatedReplyMessageId(_ id: EngineMessageReplySubject?) -> ChatInterfaceState { updating { $0.replyMessageId = id; $0.replyMessage = $0.replyMessage?.id == id?.messageId ? $0.replyMessage : nil } }
    public func withUpdatedReplyMessage(_ message: Message?) -> ChatInterfaceState { updating { $0.replyMessage = message } }
    public func withUpdatedForwardMessages(_ messages: [Message]) -> ChatInterfaceState { updating { $0.forwardMessages = messages } }
    public func withoutForwardMessages() -> ChatInterfaceState { withUpdatedForwardMessageIds([]) }
    public var composerMessageIds: [MessageId?] { [replyMessageId?.messageId] + forwardMessageIds }
    public func withComposerMessages(_ messages: [MessageId: EngineMessage], kept: Set<MessageId>) -> ChatInterfaceState {
        let forwards = forwardMessageIds.filter(kept.contains), reply = replyMessageId.flatMap { kept.contains($0.messageId) ? $0 : nil }
        return withUpdatedReplyMessageId(reply).withUpdatedReplyMessage(reply.flatMap { messages[$0.messageId]?._asMessage() }).withUpdatedForwardMessageIds(forwards).withUpdatedForwardMessages(forwards.compactMap { messages[$0]?._asMessage() })
    }
    public func withUpdatedTimestamp(_ timestamp: Int32) -> ChatInterfaceState { updating { $0.timestamp = timestamp } }
    public func withUpdatedMessageActionsState(_ f: (ChatInterfaceMessageActionsState) -> ChatInterfaceMessageActionsState) -> ChatInterfaceState { updating { $0.messageActionsState = f($0.messageActionsState) } }
    public func withUpdatedHistoryScrollState(_ state: ChatInterfaceHistoryScrollState?) -> ChatInterfaceState { updating { $0.historyScrollState = state } }
    public func withUpdatedThemeEditing(_ editing: Bool) -> ChatInterfaceState { updating { $0.themeEditing = editing } }
    public func withRevealedSpoiler(_ messageId: MessageId) -> ChatInterfaceState { updating { $0.revealedSpoilers.insert(messageId) } }
    public func withUpdatedHideCaption(_ hideCaption: Bool) -> ChatInterfaceState { updating { $0.hideCaptions = hideCaption } }
    public func withUpdatedLinkBelowMessage(_ value: Bool) -> ChatInterfaceState { editState != nil ? updatedEditState { $0?.withUpdatedLinkBelowMessage(value) } : updating { $0.linkBelowMessage = value } }
    public func withUpdatedLargeMedia(_ value: Bool?) -> ChatInterfaceState { editState != nil ? updatedEditState { $0?.withUpdatedLargeMedia(value) } : updating { $0.largeMedia = value } }
    public func withUpdatedMessageEffect(_ effect: ChatInterfaceMessageEffect?) -> ChatInterfaceState { updating { $0.messageEffect = effect } }
    public func withRemovedEffectRect() -> ChatInterfaceState { updating { $0.messageEffect = $0.messageEffect.map { .init(effect: $0.effect, fromRect: nil) } } }
    public func withUpdatedSuggestPost(_ post: ChannelSuggestPost?) -> ChatInterfaceState { updating { $0.suggestPost = post } }

    public func withUpdatedForwardMessageIds(_ ids: [MessageId]) -> ChatInterfaceState {
        let keep = !ids.isEmpty && !forwardMessageIds.isEmpty
        return updating {
            $0.forwardMessageIds = ids
            if !keep {
                $0.hideSendersName = false
                $0.hideCaptions = false
                $0.tempSenderName = nil
            }
        }
    }

    public func withUpdatedEffectiveComposeDisableUrlPreview(_ disableUrlPreview: String?) -> ChatInterfaceState {
        editState != nil
            ? updatedEditState { $0?.withUpdatedDisableUrlPreview(disableUrlPreview) }
            : updating { $0.composeDisableUrlPreview = disableUrlPreview }
    }

    public func withUpdatedHideSendersName(_ hideSendersName: Bool, saveTempValue: Bool) -> ChatInterfaceState {
        updating {
            $0.hideSendersName = hideSendersName
            if saveTempValue { $0.tempSenderName = hideSendersName }
        }
    }
}
