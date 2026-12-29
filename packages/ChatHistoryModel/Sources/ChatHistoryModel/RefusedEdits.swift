import ChatInputText
import ChatModeTypes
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

    let number: Int, edit: ChatEditState, place: Place, composer: ChatInterfaceState

    func fits(_ now: ChatInterfaceState) -> Bool {
        now.editState == nil && (now.suggestPost == nil || now.suggestPost == composer.draftOffer)
            && (now.inputState.inputText.isEmpty || now.inputState.inputText == composer.inputState.inputText)
            && (now.replyMessageId == nil || now.replyMessageId == composer.replyMessageId)
            && (now.forwardMessageIds.isEmpty || now.forwardMessageIds == composer.forwardMessageIds)
    }

    public func reopened(in state: ChatInterfaceState) -> ChatInterfaceState { state.updatedEditState { _ in edit } }
}

private struct UnsentEdits: Codable {
    static let limit = 20
    var edits: [UnsentEdit] = []
}

private struct UnsentEdit: Codable {
    let message: EngineMessage.Id, thread: Int64?, text: ChatTextInputState, hidesLinkOf: String?, isLinkBelow: Bool, isMediaLarge: Bool?
}

public final class RefusedEdits {
    private struct Key: Hashable { let account: EnginePeer.Id, message: EngineMessage.Id }

    public static let shared = RefusedEdits()

    private var waiting: [SubmittedEdit] = [], newest: [Key: Int] = [:], number = 0, restored: Set<EnginePeer.Id> = []
    private let count = ValuePromise(0, ignoreRepeated: false)
    public var changes: Signal<Int, NoError> { count.get() }

    public init() {}

    public func submit(_ edit: ChatEditState, in place: SubmittedEdit.Place, over composer: ChatInterfaceState) -> SubmittedEdit {
        take(edit.message.id, account: place.account)
        number += 1
        newest[Key(account: place.account, message: edit.message.id)] = number
        return SubmittedEdit(number: number, edit: edit.withUpdatedLoadingState(.none), place: place, composer: composer)
    }

    public func refuse(_ refused: SubmittedEdit) -> Bool? {
        guard isNewest(refused) else { return nil }
        waiting.append(refused)
        count.set(waiting.count)
        return !waiting.contains { $0.number == refused.number }
    }

    public func next(in place: SubmittedEdit.Place, over composer: ChatInterfaceState) -> EngineRawMessage? {
        waiting.first { $0.place == place && $0.fits(composer) }?.edit.message
    }

    @discardableResult public func take(_ message: EngineMessage.Id, account: EnginePeer.Id) -> SubmittedEdit? {
        waiting.firstIndex { $0.edit.message.id == message && $0.place.account == account }.map { waiting.remove(at: $0) }
    }

    private func isNewest(_ edit: SubmittedEdit) -> Bool { newest[Key(account: edit.place.account, message: edit.edit.message.id)] == edit.number }

    public func keep(_ submitted: SubmittedEdit, in engine: TelegramEngine) {
        guard submitted.place.mode == .history else { return }
        let edit = submitted.edit
        let unsent = UnsentEdit(message: edit.message.id, thread: submitted.place.thread, text: edit.inputState, hidesLinkOf: edit.disableUrlPreview, isLinkBelow: edit.linkBelowMessage, isMediaLarge: edit.largeMedia)
        change(in: engine) { ($0.filter { $0.message != unsent.message } + [unsent]).suffix(UnsentEdits.limit) }
    }

    public func forget(_ submitted: SubmittedEdit, in engine: TelegramEngine) {
        if isNewest(submitted) { forget(submitted.edit.message.id, in: engine) }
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
                let edit = ChatEditState(message: original, state: unsent.text, disableUrlPreview: unsent.hidesLinkOf, linkBelowMessage: unsent.isLinkBelow, largeMedia: unsent.isMediaLarge)
                guard edit.changesDraft else { return nil }
                kept.edits.append(unsent)
                return (edit, unsent.thread, ChatInterfaceState.parse(composer(unsent.message, unsent.thread)) ?? .init())
            }
            return (edits.count < stored.count ? EnginePreferencesEntry(kept) : nil, edits)
        }
        _ = (found |> deliverOnMainQueue).startStandalone(next: { [self] found in
            for (edit, thread, composer) in found where newest[Key(account: account, message: edit.message.id)] == nil {
                waiting.append(submit(edit, in: .init(account: account, peer: edit.message.id.peerId, thread: thread), over: composer))
            }
            count.set(waiting.count)
        })
    }
}
