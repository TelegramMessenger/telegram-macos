import Foundation
import Strings
import SwiftSignalKit
import TelegramCore
import ChatInputText
import ChatModeTypes

public struct ChatInterfaceSelectionState: Equatable {
    public let selectedIds: Set<EngineMessage.Id>
    public let lastSelectedId: EngineMessage.Id?

    public init(selectedIds: Set<EngineMessage.Id>, lastSelectedId: EngineMessage.Id?) {
        self.selectedIds = selectedIds
        self.lastSelectedId = lastSelectedId
    }

    public func withUpdatedSelectedIds(_ ids: Set<EngineMessage.Id>) -> ChatInterfaceSelectionState {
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

private typealias MessageIdKeys = (peer: StringCodingKey, namespace: StringCodingKey, id: StringCodingKey)

private func decodeMessageId(from c: KeyedDecodingContainer<StringCodingKey>, keys: MessageIdKeys) throws -> EngineMessage.Id {
    EngineMessage.Id(peerId: EnginePeer.Id(try c.decode(Int64.self, forKey: keys.peer)),
                     namespace: try c.decode(Int32.self, forKey: keys.namespace), id: try c.decode(Int32.self, forKey: keys.id))
}

private func encodeMessageId(_ id: EngineMessage.Id?, to c: inout KeyedEncodingContainer<StringCodingKey>, keys: MessageIdKeys) throws {
    guard let id else {
        for key in [keys.peer, keys.namespace, keys.id] { try c.encodeNil(forKey: key) }
        return
    }
    try c.encode(id.peerId.toInt64(), forKey: keys.peer)
    try c.encode(id.namespace, forKey: keys.namespace)
    try c.encode(id.id, forKey: keys.id)
}

public struct ChatInterfaceMessageActionsState: Codable, Equatable {
    private static let closedKeyboardKeys: MessageIdKeys = ("cb.p", "cb.n", "cb.i")
    private static let processedReplyKeys: MessageIdKeys = ("pb.p", "pb.n", "pb.i")

    public let closedButtonKeyboardMessageId: EngineMessage.Id?
    public let processedSetupReplyMessageId: EngineMessage.Id?

    public var isEmpty: Bool { closedButtonKeyboardMessageId == nil && processedSetupReplyMessageId == nil }

    public init(closedButtonKeyboardMessageId: EngineMessage.Id? = nil, processedSetupReplyMessageId: EngineMessage.Id? = nil) {
        self.closedButtonKeyboardMessageId = closedButtonKeyboardMessageId
        self.processedSetupReplyMessageId = processedSetupReplyMessageId
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        closedButtonKeyboardMessageId = try? decodeMessageId(from: container, keys: Self.closedKeyboardKeys)
        processedSetupReplyMessageId = try? decodeMessageId(from: container, keys: Self.processedReplyKeys)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        try encodeMessageId(closedButtonKeyboardMessageId, to: &container, keys: Self.closedKeyboardKeys)
        try encodeMessageId(processedSetupReplyMessageId, to: &container, keys: Self.processedReplyKeys)
    }

    public func withUpdatedClosedButtonKeyboardMessageId(_ id: EngineMessage.Id?) -> ChatInterfaceMessageActionsState {
        ChatInterfaceMessageActionsState(closedButtonKeyboardMessageId: id, processedSetupReplyMessageId: processedSetupReplyMessageId)
    }

    public func withUpdatedProcessedSetupReplyMessageId(_ id: EngineMessage.Id?) -> ChatInterfaceMessageActionsState {
        ChatInterfaceMessageActionsState(closedButtonKeyboardMessageId: closedButtonKeyboardMessageId, processedSetupReplyMessageId: id)
    }
}

public struct ChatInterfaceHistoryScrollState: Codable, Equatable {
    public let messageIndex: EngineMessage.Index
    public let relativeOffset: Double

    public init(messageIndex: EngineMessage.Index, relativeOffset: Double) {
        self.messageIndex = messageIndex
        self.relativeOffset = relativeOffset
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        let messageId = try decodeMessageId(from: container, keys: ("m.p", "m.n", "m.i"))
        self.messageIndex = EngineMessage.Index(id: messageId, timestamp: try container.decode(Int32.self, forKey: "m.t"))
        self.relativeOffset = try container.decode(Double.self, forKey: "ro")
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        try container.encode(messageIndex.timestamp, forKey: "m.t")
        try encodeMessageId(messageIndex.id, to: &container, keys: ("m.p", "m.n", "m.i"))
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
    public enum Origin: String { case field, editor }
    let origin: Origin
    var restoredDraftId: Int64?
    public var usesArticleEditor: Bool { origin == .editor || article != nil }
    public let inputState: ChatTextInputState
    public let originalMedia: EngineRawMedia?
    public let message: EngineRawMessage
    public let editMedia: RequestEditMessageMedia
    public let loadingState: EditStateLoading
    public let editedData: OpaqueEditedImageData?
    public let invertMedia: Bool
    public let addedMedia: Bool
    public let disableUrlPreview: String?
    public let linkBelowMessage: Bool
    public let largeMedia: Bool?
    public let article: InstantPage?
    public let preview: (String, TelegramMediaWebpage)?

    public init(message: EngineRawMessage, originalMedia: EngineRawMedia? = nil, state: ChatTextInputState? = nil, loadingState: EditStateLoading = .none, editMedia: RequestEditMessageMedia = .keep, editedData: OpaqueEditedImageData? = nil, invertMedia: Bool? = nil, addedMedia: Bool = false, disableUrlPreview: String? = nil, linkBelowMessage: Bool? = nil, largeMedia: Bool? = nil, article: InstantPage? = nil, origin: Origin = .field, preview: (String, TelegramMediaWebpage)? = nil) {
        self.origin = origin
        self.preview = article == nil && preview?.0 != disableUrlPreview ? preview : nil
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
            let input = Updated_ChatTextInputState(string: message.text, attributes: attributes)
            self.inputState = (origin == .editor ? input : input.fencingPreBlocks).textInputState()
        }
        self.invertMedia = invertMedia ?? message.invertMedia
        self.loadingState = loadingState
        self.editMedia = editMedia
        self.editedData = editedData
        self.addedMedia = addedMedia
        self.disableUrlPreview = disableUrlPreview
        self.linkBelowMessage = linkBelowMessage ?? !(message.webpagePreviewAttribute?.leadingPreview ?? false)
        self.largeMedia = largeMedia ?? message.webpagePreviewAttribute?.forceLargeMedia
        self.article = article
    }

    public var hasNewText: Bool { !inputState.inputText.isEmpty && changesText }

    var changesArticle: Bool { article != message.richText.map { $0.fullInstantPage ?? $0.instantPage } }

    var changesText: Bool {
        if article != nil { return changesArticle }
        let sent = ChatEditState(message: message, origin: origin).inputState
        return sent.inputText != inputState.inputText || sent.messageTextEntities() != inputState.messageTextEntities()
    }

    public var canEditMedia: Bool {
        message.pendingProcessingAttribute == nil && (message.media.first is TelegramMediaImage || (message.media.first as? TelegramMediaFile)?.isVoice == false)
    }
    public var takesNewMedia: Bool { message.pendingProcessingAttribute == nil && message.media.allSatisfy { $0 is TelegramMediaWebpage } }

    private func copy(message: EngineRawMessage? = nil, originalMedia: EngineRawMedia?? = nil, state: ChatTextInputState? = nil, loadingState: EditStateLoading? = nil, editMedia: RequestEditMessageMedia? = nil, editedData: OpaqueEditedImageData?? = nil, invertMedia: Bool? = nil, addedMedia: Bool? = nil, disableUrlPreview: String?? = nil, linkBelowMessage: Bool? = nil, largeMedia: Bool?? = nil, article: InstantPage?? = nil, origin: Origin? = nil, preview: (String, TelegramMediaWebpage)?? = nil) -> ChatEditState {
        ChatEditState(
            message: message ?? self.message, originalMedia: originalMedia ?? self.originalMedia,
            state: state ?? self.inputState, loadingState: loadingState ?? self.loadingState,
            editMedia: editMedia ?? self.editMedia, editedData: editedData ?? self.editedData,
            invertMedia: invertMedia ?? self.invertMedia, addedMedia: addedMedia ?? self.addedMedia,
            disableUrlPreview: disableUrlPreview ?? self.disableUrlPreview,
            linkBelowMessage: linkBelowMessage ?? self.linkBelowMessage, largeMedia: largeMedia ?? self.largeMedia,
            article: article ?? self.article, origin: origin ?? self.origin, preview: preview ?? self.preview
        )
    }

    private var changesPreview: Bool {
        let look = message.webpagePreviewAttribute
        if linkBelowMessage == (look?.leadingPreview ?? false) || largeMedia != look?.forceLargeMedia { return true }
        guard let (_, page) = preview else { return disableUrlPreview != nil && message.media.contains { $0 is TelegramMediaWebpage } }
        let original = message.anyMedia as? TelegramMediaWebpage
        return page.webpageId != original?.webpageId || page.content.url != original?.content.url
    }
    var changesDraft: Bool { changesText || changesPreview }
    public var changesLook: Bool { editMedia != .keep || invertMedia != message.invertMedia || changesPreview }
    public var hasUnsavedChanges: Bool { changesText || changesLook }

    public func withUpdatedMedia(_ media: EngineRawMedia, editedData: OpaqueEditedImageData? = nil) -> ChatEditState {
        if media === originalMedia, self.editedData == nil, editedData == nil { return self }
        return copy(
            message: message.withUpdatedMedia([media] + message.media.filter { $0 is TelegramMediaWebpage }).withUpdatedStableVersion(stableVersion: message.stableVersion + 1),
            originalMedia: editedData == nil ? media : originalMedia,
            editMedia: .update(AnyMediaReference.standalone(media: media)),
            editedData: .some(editedData), addedMedia: takesNewMedia || addedMedia
        )
    }

    public func withoutAddedMedia() -> ChatEditState {
        ChatEditState(message: message.withUpdatedMedia(message.media.filter { $0 is TelegramMediaWebpage }), state: inputState, disableUrlPreview: disableUrlPreview, linkBelowMessage: linkBelowMessage, largeMedia: largeMedia, article: article, origin: origin, preview: preview)
    }

    public func withUpdatedLoadingState(_ loadingState: EditStateLoading) -> ChatEditState { copy(loadingState: loadingState) }
    public func withPreview(_ preview: (String, TelegramMediaWebpage)?) -> ChatEditState { copy(preview: .some(preview)) }
    func replacingMedia(_ reference: AnyMediaReference) -> ChatEditState {
        copy(message: message.withUpdatedMedia([reference.media]), originalMedia: reference.media, editMedia: .update(reference))
    }
    func rebased(on message: EngineRawMessage?) -> ChatEditState { editMedia == .keep ? copy(message: message) : self }
    public func withUpdated(state: ChatTextInputState) -> ChatEditState { copy(state: state, article: .some(nil), origin: .field) }
    public func withUpdated(state: ChatTextInputState, article: InstantPage?, preview: (String, TelegramMediaWebpage)? = nil) -> ChatEditState {
        copy(state: state, article: .some(article), origin: .editor, preview: .some(preview))
    }
    public func withUpdatedDisableUrlPreview(_ disableUrlPreview: String?) -> ChatEditState { copy(disableUrlPreview: .some(disableUrlPreview), preview: disableUrlPreview == nil ? nil : .some(nil)) }
    public func withUpdatedLinkBelowMessage(_ value: Bool) -> ChatEditState { copy(linkBelowMessage: value) }
    public func withUpdatedLargeMedia(_ value: Bool?) -> ChatEditState { copy(largeMedia: .some(value)) }
    public func withUpdatedInvertMedia(_ invertMedia: Bool) -> ChatEditState { copy(invertMedia: invertMedia) }

    public func isValueEqual(to rhs: ChatEditState) -> Bool {
        inputState.selectionRange == rhs.inputState.selectionRange && hasSameDraft(as: rhs)
            && preview?.0 == rhs.preview?.0 && preview?.1 == rhs.preview?.1
    }

    fileprivate func hasSameDraft(as rhs: ChatEditState) -> Bool {
        origin == rhs.origin && message.id == rhs.message.id && message.stableId == rhs.message.stableId && inputState.hasSameContent(as: rhs.inputState)
            && loadingState == rhs.loadingState && article == rhs.article && editMedia == rhs.editMedia && editedData == rhs.editedData
            && invertMedia == rhs.invertMedia && addedMedia == rhs.addedMedia && disableUrlPreview == rhs.disableUrlPreview
            && linkBelowMessage == rhs.linkBelowMessage && largeMedia == rhs.largeMedia
    }
}

public enum ChatUnfinishedEdits {
    private struct Owner { weak var value: AnyObject? }
    private struct Kept {
        var edit: SubmittedEdit
        weak var account: Account?
        var owners: [Owner]
    }
    private static let all = Atomic<[Kept]>(value: [])

    public static func keep(_ state: ChatEditState?, in place: SubmittedEdit.Place, of engine: TelegramEngine, owner: AnyObject, onlyPreview: Bool = false) {
        var removed: SubmittedEdit?
        _ = all.modify { entries in
            var shared: Kept?
            var kept = entries.compactMap { entry -> Kept? in
                guard let account = entry.account else { return nil }
                guard entry.edit.place == place, account.postbox === engine.account.postbox else { return entry }
                let isOwned = entry.owners.contains { $0.value === owner }
                var current = entry
                current.owners.removeAll { $0.value == nil || $0.value === owner }
                if let state, isOwned || !onlyPreview, entry.edit.edit.hasSameDraft(as: state) {
                    current.edit = entry.edit.with(state)
                    shared = current
                    return nil
                }
                guard state == nil || current.owners.isEmpty, isOwned else { return current }
                removed = entry.edit
                return nil
            }
            if let state, shared != nil || !onlyPreview {
                var current = shared ?? Kept(edit: SubmittedEdit(edit: state, number: 0, place: place, composer: .init()), account: engine.account, owners: [])
                current.owners.append(Owner(value: owner))
                kept.append(current)
            }
            return kept
        }
        if let removed, removed.draftId != nil { RefusedEdits.shared.forget(removed, in: engine) }
    }

    static func state(in place: SubmittedEdit.Place?, of engine: TelegramEngine?) -> ChatEditState? {
        all.with { $0.last { $0.edit.place == place && $0.account?.postbox === engine?.account.postbox }?.edit.edit }
    }

    public static func store() {
        let entries = all.modify { entries in
            var result = entries
            for index in result.indices where result[index].edit.draftId == nil && result[index].edit.edit.changesDraft {
                result[index].edit.draftId = .random(in: 1 ... .max)
            }
            return result
        }
        for kept in entries where kept.edit.draftId != nil {
            if let account = kept.account { RefusedEdits.shared.keep(kept.edit, in: TelegramEngine(account: account)) }
        }
    }
}

public struct ChatInterfaceState: Codable, ValueEquatable {
    public struct ChannelSuggestPost: Equatable {
        public enum Mode: Equatable {
            case new
            case suggest(EngineMessage.Id)
            case edit(EngineMessage.Id)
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
            SuggestedPostMessageAttribute(amount: amount?.amount == .zero ? nil : amount, timestamp: date, state: nil)
        }
    }

    public private(set) var historyScrollState: ChatInterfaceHistoryScrollState?
    public private(set) var editState: ChatEditState?
    public private(set) var timestamp: Int32 = 0
    public private(set) var inputState = ChatTextInputState()
    public private(set) var replyMessageId: EngineMessageReplySubject?
    public private(set) var replyMessage: EngineRawMessage?
    public private(set) var themeEditing = false
    public private(set) var forwardMessageIds: [EngineMessage.Id] = []
    private var replyAboveForward = false
    public var forwardIdsForSending: [EngineMessage.Id] {
        replyAboveForward || editState != nil || suggestPost != nil ? [] : forwardMessageIds
    }
    public private(set) var forwardOptions = ChatForwardOptions()
    public var hideSendersName: Bool { forwardOptions.hideNames }
    public var hideCaptions: Bool { forwardOptions.hideCaptions }
    public var tempSenderName: Bool? { forwardOptions.chosenNames }
    public private(set) var suggestPost: ChannelSuggestPost?
    private var offerUnderEdit: ChannelSuggestPost?
    public private(set) var linkBelowMessage = true
    public private(set) var largeMedia: Bool?
    public private(set) var forwardMessages: [EngineRawMessage] = []
    public private(set) var dismissedPinnedMessageId: [EngineMessage.Id] = []
    public private(set) var composeDisableUrlPreview: String?
    public private(set) var dismissedForceReplyId: EngineMessage.Id?
    public private(set) var revealedSpoilers: Set<EngineMessage.Id> = []
    public private(set) var messageActionsState = ChatInterfaceMessageActionsState()
    public private(set) var messageEffect: ChatInterfaceMessageEffect?

    public var suggestsEdit: Bool { suggestPost.map { $0.mode != .new } == true }
    public var draftOffer: ChannelSuggestPost? { suggestPost?.mode == .new ? suggestPost : offerUnderEdit }
    public var historyScrollMessageIndex: EngineMessage.Index? { historyScrollState?.messageIndex }
    public var effectiveComposeDisableUrlPreview: String? { editState != nil ? editState?.disableUrlPreview : composeDisableUrlPreview }
    public var effectiveLinkBelowMessage: Bool { editState?.linkBelowMessage ?? linkBelowMessage }
    public var effectiveLargeMedia: Bool? { editState != nil ? editState?.largeMedia : largeMedia }

    public func isValueEqual(to rhs: ChatInterfaceState) -> Bool {
        historyScrollState == rhs.historyScrollState && editState == rhs.editState && timestamp == rhs.timestamp
            && inputState == rhs.inputState && replyMessageId == rhs.replyMessageId && forwardMessageIds == rhs.forwardMessageIds
            && replyAboveForward == rhs.replyAboveForward
            && dismissedPinnedMessageId == rhs.dismissedPinnedMessageId && composeDisableUrlPreview == rhs.composeDisableUrlPreview
            && dismissedForceReplyId == rhs.dismissedForceReplyId && messageActionsState == rhs.messageActionsState
            && isEqualMessageList(lhs: forwardMessages, rhs: rhs.forwardMessages) && forwardOptions == rhs.forwardOptions
            && themeEditing == rhs.themeEditing && revealedSpoilers == rhs.revealedSpoilers
            && linkBelowMessage == rhs.linkBelowMessage && largeMedia == rhs.largeMedia
            && messageEffect == rhs.messageEffect && suggestPost == rhs.suggestPost
    }

    public static func parse(_ state: OpaqueChatInterfaceState?, in place: SubmittedEdit.Place? = nil, of engine: TelegramEngine? = nil) -> ChatInterfaceState? {
        let edit = ChatUnfinishedEdits.state(in: place, of: engine)
        guard state != nil || edit != nil else { return nil }
        return (state?.opaqueData.flatMap { try? EngineDecoder.decode(ChatInterfaceState.self, from: $0) } ?? ChatInterfaceState()).withUpdatedSynchronizeableInputState(state?.synchronizeableInputState).updatedEditState { _ in edit }
    }

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: StringCodingKey.self)
        timestamp = (try? c.decode(Int32.self, forKey: "ts")) ?? 0
        inputState = (try? c.decode(ChatTextInputState.self, forKey: "is")) ?? ChatTextInputState()
        replyMessageId = try c.decodeIfPresent(EngineMessageReplySubject.self, forKey: "reply")
        forwardMessageIds = try c.decodeIfPresent(Data.self, forKey: "fm").map(EngineMessage.Id.decodeArrayFromData) ?? []
        messageActionsState = try c.decodeIfPresent(ChatInterfaceMessageActionsState.self, forKey: "as") ?? ChatInterfaceMessageActionsState()
        dismissedPinnedMessageId = try c.decodeIfPresent(Data.self, forKey: "dpl").map(EngineMessage.Id.decodeArrayFromData) ?? []
        composeDisableUrlPreview = try c.decodeIfPresent(String.self, forKey: "dup")
        historyScrollState = try c.decodeIfPresent(ChatInterfaceHistoryScrollState.self, forKey: "hss")
        dismissedForceReplyId = try c.decodeIfPresent(EngineMessage.Id.self, forKey: "dismissed_force_reply")
        replyAboveForward = try c.decodeIfPresent(Bool.self, forKey: "f.reply") ?? false
        forwardOptions.hideNames = try c.decodeIfPresent(Bool.self, forKey: "f.sn") ?? false
        forwardOptions.hideCaptions = try c.decodeIfPresent(Bool.self, forKey: "f.hc") ?? false
        messageEffect = try c.decodeIfPresent(ChatInterfaceMessageEffect.self, forKey: "me")
        linkBelowMessage = try c.decodeIfPresent(Bool.self, forKey: "l.bm") ?? true
        largeMedia = try c.decodeIfPresent(Bool.self, forKey: "l.lm")
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: StringCodingKey.self)
        try c.encode(timestamp, forKey: "ts")
        try c.encode(inputState, forKey: "is")
        try c.encodeIfPresent(replyMessageId, forKey: "reply")
        try c.encode(EngineMessage.Id.encodeArrayToData(forwardMessageIds), forKey: "fm")
        if replyAboveForward { try c.encode(true, forKey: "f.reply") }
        try c.encode(hideCaptions, forKey: "f.hc")
        try c.encode(hideSendersName, forKey: "f.sn")
        if messageActionsState.isEmpty { try c.encodeNil(forKey: "as") } else { try c.encode(messageActionsState, forKey: "as") }
        try c.encode(EngineMessage.Id.encodeArrayToData(dismissedPinnedMessageId), forKey: "dpl")
        if let composeDisableUrlPreview { try c.encode(composeDisableUrlPreview, forKey: "dup") } else { try c.encodeNil(forKey: "dup") }
        if let historyScrollState { try c.encode(historyScrollState, forKey: "hss") } else { try c.encodeNil(forKey: "hss") }
        try c.encodeIfPresent(dismissedForceReplyId, forKey: "dismissed_force_reply")
        try c.encodeIfPresent(messageEffect, forKey: "me")
        try c.encode(linkBelowMessage, forKey: "l.bm")
        try c.encodeIfPresent(largeMedia, forKey: "l.lm")
    }

    public var synchronizeableInputState: SynchronizeableChatInputState? {
        guard !inputState.inputText.allSatisfy(\.isWhitespace) || replyMessageId != nil else { return nil }
        return SynchronizeableChatInputState(
            replySubject: replyMessageId, text: inputState.inputText, entities: inputState.messageTextEntities(),
            timestamp: timestamp, textSelection: inputState.selectionRange, messageEffectId: messageEffect?.effect.id,
            suggestedPost: draftOffer.map { .init(price: $0.amount, timestamp: $0.date) }
        )
    }

    public func withUpdatedSynchronizeableInputState(_ state: SynchronizeableChatInputState?) -> ChatInterfaceState {
        guard let state else { return withUpdatedInputState(.init()).withUpdatedReplyMessageId(nil).withUpdatedSuggestPost(nil) }
        let selectRange = state.textSelection ?? state.text.length ..< state.text.length
        let updatedInput: ChatTextInputState
        if inputState.inputText == state.text && inputState.messageTextEntities() == state.entities {
            updatedInput = inputState.withUpdatedRange(selectRange)
        } else {
            let restored = ChatTextInputState(inputText: state.text, selectionRange: selectRange, attributes: chatTextAttributes(from: TextEntitiesMessageAttribute(entities: state.entities)))
            updatedInput = restored.textInputState().excludingAnalytics.textInputState()
        }
        return withUpdatedInputState(updatedInput).withUpdatedReplyMessageId(state.replySubject).withUpdatedTimestamp(state.timestamp)
            .withUpdatedSuggestPost(state.suggestedPost.map { .init(amount: $0.price, date: $0.timestamp, mode: .new) })
    }

    private func updating(_ modify: (inout Self) -> Void) -> Self {
        var copy = self
        modify(&copy)
        return copy
    }

    public func withUpdatedInputState(_ inputState: ChatTextInputState) -> ChatInterfaceState {
        editState != nil ? updatedEditState { $0?.withUpdated(state: inputState) } : updating { $0.inputState = inputState }
    }

    public func withUpdatedDraft(_ draft: ChatTextInputState?) -> ChatInterfaceState { updating { $0.inputState = draft ?? $0.inputState } }
    public func withAddedDismissedPinnedIds(_ ids: [EngineMessage.Id]) -> ChatInterfaceState { updating { $0.dismissedPinnedMessageId = ($0.dismissedPinnedMessageId + ids).uniqueElements } }
    public func withUpdatedDismissedForceReplyId(_ id: EngineMessage.Id?) -> ChatInterfaceState { updating { $0.dismissedForceReplyId = id } }
    public func updatedEditState(_ f: (ChatEditState?) -> ChatEditState?) -> ChatInterfaceState { updating { $0.editState = f($0.editState) } }
    public func withEditMessage(_ message: EngineRawMessage) -> ChatInterfaceState { updating { $0.editState = ChatEditState(message: message) } }
    public func withoutEditMessage() -> ChatInterfaceState { updating { $0.editState = nil }.withUpdatedSuggestPost(draftOffer) }
    public func withUpdatedReplyMessageId(_ id: EngineMessageReplySubject?) -> ChatInterfaceState {
        updating {
            if id != replyMessageId { $0.replyAboveForward = id != nil && !forwardMessageIds.isEmpty }
            $0.replyMessageId = id
            if $0.replyMessage?.id != id?.messageId { $0.replyMessage = nil }
        }
    }
    public func withUpdatedReplyMessage(_ message: EngineRawMessage?) -> ChatInterfaceState { updating { $0.replyMessage = message } }
    public func withUpdatedForwardMessages(_ messages: [EngineRawMessage]) -> ChatInterfaceState { updating { $0.forwardMessages = messages } }
    public func withoutForwardMessages() -> ChatInterfaceState { withUpdatedForwardMessageIds([]) }
    public var composerMessageIds: [EngineMessage.Id?] { [replyMessageId?.messageId] + forwardMessageIds }
    public func withComposerMessages(_ messages: [EngineMessage.Id: EngineMessage], kept: Set<EngineMessage.Id>) -> ChatInterfaceState {
        let forwards = forwardMessageIds.filter(kept.contains), reply = replyMessageId.flatMap { kept.contains($0.messageId) ? $0 : nil }
        return withUpdatedReplyMessageId(reply).withUpdatedReplyMessage(reply.flatMap { messages[$0.messageId]?._asMessage() }).withUpdatedForwardMessageIds(forwards).withUpdatedForwardMessages(forwards.compactMap { messages[$0]?._asMessage() })
    }
    public func withUpdatedTimestamp(_ timestamp: Int32) -> ChatInterfaceState { updating { $0.timestamp = timestamp } }
    public func withUpdatedMessageActionsState(_ f: (ChatInterfaceMessageActionsState) -> ChatInterfaceMessageActionsState) -> ChatInterfaceState { updating { $0.messageActionsState = f($0.messageActionsState) } }
    public func withUpdatedHistoryScrollState(_ state: ChatInterfaceHistoryScrollState?) -> ChatInterfaceState { updating { $0.historyScrollState = state } }
    public func withUpdatedThemeEditing(_ editing: Bool) -> ChatInterfaceState { updating { $0.themeEditing = editing } }
    public func withRevealedSpoiler(_ messageId: EngineMessage.Id) -> ChatInterfaceState { updating { $0.revealedSpoilers.insert(messageId) } }
    public func withUpdatedHideCaption(_ hideCaption: Bool) -> ChatInterfaceState { updating { $0.forwardOptions.hideCaptions = hideCaption } }
    public func withUpdatedLinkBelowMessage(_ value: Bool) -> ChatInterfaceState { editState != nil ? updatedEditState { $0?.withUpdatedLinkBelowMessage(value) } : updating { $0.linkBelowMessage = value } }
    public func withUpdatedLargeMedia(_ value: Bool?) -> ChatInterfaceState { editState != nil ? updatedEditState { $0?.withUpdatedLargeMedia(value) } : updating { $0.largeMedia = value } }
    public func withUpdatedMessageEffect(_ effect: ChatInterfaceMessageEffect?) -> ChatInterfaceState { updating { $0.messageEffect = effect } }
    public func withRemovedEffectRect() -> ChatInterfaceState { updating { $0.messageEffect = $0.messageEffect.map { .init(effect: $0.effect, fromRect: nil) } } }
    public func withUpdatedSuggestPost(_ post: ChannelSuggestPost?) -> ChatInterfaceState {
        updating {
            let offer = $0.offerUnderEdit
            $0.offerUnderEdit = post == nil || post?.mode == .new ? nil : $0.draftOffer
            $0.suggestPost = post ?? offer
        }
    }

    public func withUpdatedForwardMessageIds(_ ids: [EngineMessage.Id], options: ChatForwardOptions? = nil) -> ChatInterfaceState {
        let keep = !ids.isEmpty && !forwardMessageIds.isEmpty
        return updating {
            if ids != forwardMessageIds {
                $0.replyAboveForward = replyAboveForward && keep && Set(ids).isSubset(of: forwardMessageIds)
                $0.forwardMessages = []
            }
            $0.forwardMessageIds = ids
            $0.forwardOptions = options ?? (keep ? $0.forwardOptions : .init())
        }
    }

    public func withUpdatedEffectiveComposeDisableUrlPreview(_ disableUrlPreview: String?) -> ChatInterfaceState {
        editState != nil ? updatedEditState { $0?.withUpdatedDisableUrlPreview(disableUrlPreview) } : updating { $0.composeDisableUrlPreview = disableUrlPreview }
    }

    public func withUpdatedHideSendersName(_ hideSendersName: Bool, saveTempValue: Bool) -> ChatInterfaceState {
        updating {
            $0.forwardOptions.hideNames = hideSendersName
            if saveTempValue { $0.forwardOptions.chosenNames = hideSendersName }
        }
    }
}
