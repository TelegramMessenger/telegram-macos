import ChatInputText
import ChatModeTypes
import Foundation
import InAppSettings
import SwiftSignalKit
import TelegramContext
import TelegramCore

public struct SubmittedEdit {
    public struct Place: Equatable {
        let account: EnginePeer.Id, peer: EnginePeer.Id, thread: Int64?, mode: ChatMode?, contents: ChatCustomContentsKind?

        public init(account: EnginePeer.Id, location: ChatLocation, mode: ChatMode) {
            (self.account, peer, thread, contents) = (account, location.peerId, location.threadId, mode.customChatContents?.kind)
            switch mode {
            case .thread, .preview: self.mode = .history
            default: self.mode = contents == nil && mode.customChatLink == nil ? mode : nil
            }
        }

        public init(account: EnginePeer.Id, peer: EnginePeer.Id, thread: Int64?) { (self.account, self.peer, self.thread, mode, contents) = (account, peer, thread, .history, nil) }
    }

    public let edit: ChatEditState
    let number: Int, place: Place, composer: ChatInterfaceState
    var draftId: Int64?

    func with(_ edit: ChatEditState) -> SubmittedEdit { SubmittedEdit(edit: edit, number: number, place: place, composer: composer, draftId: draftId) }

    func fits(_ now: ChatInterfaceState) -> Bool {
        now.editState == nil && (now.suggestPost == nil || now.suggestPost == composer.draftOffer)
            && (now.inputState.inputText.isEmpty || now.inputState.inputText == composer.inputState.inputText)
            && (now.replyMessageId == nil || now.replyMessageId == composer.replyMessageId)
            && (now.forwardMessageIds.isEmpty || now.forwardMessageIds == composer.forwardMessageIds)
    }

    public func reopened(in state: ChatInterfaceState) -> ChatInterfaceState { state.updatedEditState { _ in edit } }

    public func resolveCaption(in manager: PendingUpdateMessageManager, send: @escaping (SubmittedEdit) -> Void) {
        guard edit.editMedia == .keep, edit.canEditMedia else { return send(self) }
        _ = (manager.updatingMessageMedia |> take(1)).startStandalone(next: { updates in
            guard case let .update(reference)? = updates[edit.message.id]?.media,
                  reference.media is TelegramMediaImage || reference.media is TelegramMediaFile else { return send(self) }
            send(with(edit.replacingMedia(reference)))
        })
    }
}

private struct UnsentEdits: Codable {
    static let limit = 20
    var edits: [UnsentEdit] = []
}

private struct UnsentEdit: Codable {
    let message: EngineMessage.Id, thread: Int64?, text: ChatTextInputState, hidesLinkOf: String?, isLinkBelow: Bool, isMediaLarge: Bool?, article: Data?
    let origin: String?, draftId: Int64?, previewURL: String?, preview: Data?

    func matches(_ submitted: SubmittedEdit) -> Bool {
        message == submitted.edit.message.id && draftId == submitted.draftId
    }
}

public final class RefusedEdits {
    private struct Key: Hashable { let account: EnginePeer.Id, message: EngineMessage.Id }
    private struct Latest {
        let number: Int
        weak var refusedMedia: EngineRawMedia?
        var automaticPreviewText: String?
    }

    public static let shared = RefusedEdits()

    private var waiting: [SubmittedEdit] = [], newest: [Key: Latest] = [:], number = 0, restored: Set<EnginePeer.Id> = []
    private let count = ValuePromise(0, ignoreRepeated: false)
    public var changes: Signal<Int, NoError> { count.get() }

    public init() {}

    public struct PendingMedia: Equatable {
        let reference: AnyMediaReference, preview: WebpagePreviewMessageAttribute
    }

    private var pending: [Key: PendingMedia] = [:]
    private let attachments = ValuePromise<[Key: PendingMedia]>([:])

    public func setPendingMedia(_ media: RequestEditMessageMedia, preview: WebpagePreviewMessageAttribute? = nil, automaticPreviewText: String? = nil, for submission: SubmittedEdit) {
        guard isNewest(submission) else { return }
        let key = Key(account: submission.place.account, message: submission.edit.message.id)
        newest[key]?.automaticPreviewText = automaticPreviewText
        if case let .update(reference) = media, let preview {
            pending[key] = PendingMedia(reference: reference, preview: preview)
        } else if pending.removeValue(forKey: key) == nil { return }
        attachments.set(pending)
    }

    public func awaitsPreview(_ message: EngineRawMessage, account: EnginePeer.Id) -> Bool {
        newest[Key(account: account, message: message.id)]?.automaticPreviewText == message.text
    }

    public func includingPendingMedia(_ edit: ChatEditState, account: EnginePeer.Id) -> ChatEditState {
        guard edit.editMedia == .keep, edit.canEditMedia, let replacement = newest[Key(account: account, message: edit.message.id)]?.refusedMedia,
              replacement === edit.message.media.first else { return edit }
        return edit.replacingMedia(.standalone(media: replacement))
    }

    public func previews(account: EnginePeer.Id, peer: EnginePeer.Id) -> Signal<[EngineMessage.Id: PendingMedia], NoError> {
        attachments.get() |> map { all in
            all.reduce(into: [:]) { result, pair in
                let (key, item) = pair
                if key.account == account, key.message.peerId == peer { result[key.message] = item }
            }
        } |> distinctUntilChanged
    }

    public func submit(_ edit: ChatEditState, in place: SubmittedEdit.Place, over composer: ChatInterfaceState) -> SubmittedEdit {
        waiting.removeAll { $0.place.account == place.account && $0.edit.message.id == edit.message.id && isNewest($0) }
        number += 1
        newest[Key(account: place.account, message: edit.message.id)] = Latest(number: number)
        return SubmittedEdit(edit: edit.withUpdatedLoadingState(.none), number: number, place: place, composer: composer)
    }

    public func refuse(_ refused: SubmittedEdit, stored: EngineRawMessage? = nil) -> Bool? {
        guard isNewest(refused) else { return nil }
        if case let .update(reference) = refused.edit.editMedia {
            newest[Key(account: refused.place.account, message: refused.edit.message.id)]?.refusedMedia = reference.media
        }
        waiting.append(refused.with(refused.edit.rebased(on: stored)))
        count.set(waiting.count)
        return !waiting.contains { $0.number == refused.number }
    }

    public func putBack(_ refused: SubmittedEdit, as edit: ChatEditState, in engine: TelegramEngine) {
        var returned = refused.with(edit)
        let replacesSubmission = isNewest(refused)
        if returned.draftId == nil, !replacesSubmission || edit != refused.edit { returned.draftId = .random(in: 1 ... .max) }
        waiting.insert(returned, at: waiting.firstIndex { $0.number > refused.number } ?? waiting.endIndex)
        store(returned, replacing: replacesSubmission ? refused : returned, in: engine)
    }

    public func next(in place: SubmittedEdit.Place, over composer: ChatInterfaceState) -> EngineRawMessage? {
        for (index, item) in waiting.enumerated() where item.place == place && item.fits(composer) {
            if last(item.edit.message.id, place.account) == index { return item.edit.message }
        }
        return nil
    }

    private func last(_ id: EngineMessage.Id, _ account: EnginePeer.Id) -> Int? {
        waiting.lastIndex { $0.edit.message.id == id && $0.place.account == account }
    }

    @discardableResult public func take(_ message: EngineMessage.Id, account: EnginePeer.Id) -> SubmittedEdit? {
        last(message, account).map { waiting.remove(at: $0) }
    }

    public func refused(_ message: EngineMessage.Id, account: EnginePeer.Id) -> ChatEditState? { last(message, account).map { waiting[$0].edit } }

    private func isNewest(_ edit: SubmittedEdit) -> Bool { edit.draftId == nil && newest[Key(account: edit.place.account, message: edit.edit.message.id)]?.number == edit.number }

    public func keep(_ submitted: SubmittedEdit, in engine: TelegramEngine) {
        store(submitted, replacing: submitted, in: engine)
    }

    private func store(_ submitted: SubmittedEdit, replacing previous: SubmittedEdit, in engine: TelegramEngine) {
        guard submitted.place.mode == .history || submitted.place.mode == .pinned else { return }
        let edit = submitted.edit, article = edit.article.map { EnginePostboxEncoder().encodeObjectToRawData($0).data }
        let unsent = UnsentEdit(message: edit.message.id, thread: submitted.place.thread, text: edit.inputState, hidesLinkOf: edit.disableUrlPreview,
                                isLinkBelow: edit.linkBelowMessage, isMediaLarge: edit.largeMedia, article: article, origin: edit.origin.rawValue, draftId: submitted.draftId,
                                previewURL: edit.preview?.0, preview: edit.preview.map { EnginePostboxEncoder().encodeObjectToRawData($0.1).data })
        change(in: engine) { ($0.filter { !$0.matches(previous) } + [unsent]).suffix(UnsentEdits.limit) }
    }

    public func forget(_ submitted: SubmittedEdit, in engine: TelegramEngine) {
        if submitted.draftId != nil || isNewest(submitted) { change(in: engine) { $0.filter { !$0.matches(submitted) } } }
    }

    public func forget(_ message: EngineMessage.Id, in engine: TelegramEngine) { change(in: engine) { $0.filter { $0.message != message } } }

    private func change(in engine: TelegramEngine, _ change: @escaping ([UnsentEdit]) -> [UnsentEdit]) {
        _ = engine.preferences.update(id: ApplicationSpecificPreferencesKeys.unsentEdits) { entry in
            EnginePreferencesEntry(UnsentEdits(edits: change(entry?.get(UnsentEdits.self)?.edits ?? [])))
        }.startStandalone()
    }

    public typealias Restored = (edit: ChatEditState, thread: Int64?, composer: ChatInterfaceState)
    public typealias Restore = (EnginePreferencesEntry?, (EngineMessage.Id) -> EngineRawMessage?, (EngineMessage.Id, Int64?) -> OpaqueChatInterfaceState?) -> (EnginePreferencesEntry?, [Restored])

    public func restore(_ account: EnginePeer.Id, from read: (EngineRawValueBoxKey, @escaping Restore) -> Signal<[Restored], NoError>) {
        guard restored.insert(account).inserted else { return }
        let found = read(ApplicationSpecificPreferencesKeys.unsentEdits) { entry, message, composer in
            let stored = entry?.get(UnsentEdits.self)?.edits ?? []
            var kept = UnsentEdits()
            let edits = stored.compactMap { unsent -> Restored? in
                guard let original = message(unsent.message) else { return nil }
                let page = unsent.article.map { InstantPage(decoder: EnginePostboxDecoder(buffer: EngineMemoryBuffer(data: $0))) }
                let preview = unsent.previewURL.flatMap { url in
                    unsent.preview.map { (url, TelegramMediaWebpage(decoder: EnginePostboxDecoder(buffer: EngineMemoryBuffer(data: $0)))) }
                }
                let edit = ChatEditState(message: original, state: unsent.text, disableUrlPreview: unsent.hidesLinkOf, linkBelowMessage: unsent.isLinkBelow, largeMedia: unsent.isMediaLarge,
                                         article: page, origin: unsent.origin.flatMap(ChatEditState.Origin.init(rawValue:)) ?? .field, preview: preview)
                guard edit.changesDraft || edit.changesArticle else { return nil }
                edit.restoredDraftId = unsent.draftId
                kept.edits.append(unsent)
                return (edit, unsent.thread, ChatInterfaceState.parse(composer(unsent.message, unsent.thread)) ?? .init())
            }
            return (edits.count < stored.count ? EnginePreferencesEntry(kept) : nil, edits)
        }
        _ = (found |> deliverOnMainQueue).startStandalone(next: { [self] found in
            for (edit, thread, composer) in found {
                let place = SubmittedEdit.Place(account: account, peer: edit.message.id.peerId, thread: thread)
                if let draftId = edit.restoredDraftId {
                    let index = waiting.firstIndex { $0.draftId == nil } ?? waiting.endIndex
                    waiting.insert(SubmittedEdit(edit: edit, number: 0, place: place, composer: composer, draftId: draftId), at: index)
                } else if newest[Key(account: account, message: edit.message.id)] == nil {
                    waiting.append(submit(edit, in: place, over: composer))
                }
            }
            count.set(waiting.count)
        })
    }
}
