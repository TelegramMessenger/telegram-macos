import ChatInputText
import ChatModeTypes
import InAppSettings
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

public struct SubmittedEdit {
    public struct Place: Equatable {
        let account: PeerId, peer: PeerId, thread: Int64?, mode: ChatMode?, contents: ChatCustomContentsKind?

        public init(account: PeerId, location: ChatLocation, mode: ChatMode) {
            (self.account, peer, thread, contents) = (account, location.peerId, location.threadId, mode.customChatContents?.kind)
            self.mode = contents == nil && mode.customChatLink == nil ? mode : nil
        }

        init(account: PeerId, peer: PeerId, thread: Int64?) { (self.account, self.peer, self.thread, mode, contents) = (account, peer, thread, .history, nil) }
    }

    let number: Int, edit: ChatEditState, place: Place, composer: ChatInterfaceState

    func fits(_ now: ChatInterfaceState) -> Bool {
        now.editState == nil && now.suggestPost == nil
            && (now.inputState.inputText.isEmpty || now.inputState.inputText == composer.inputState.inputText)
            && (now.replyMessageId == nil || now.replyMessageId == composer.replyMessageId)
            && (now.forwardMessageIds.isEmpty || now.forwardMessageIds == composer.forwardMessageIds)
    }

    func isOf(_ message: MessageId, _ account: PeerId) -> Bool { edit.message.id == message && place.account == account }

    public func reopened(in state: ChatInterfaceState) -> ChatInterfaceState {
        let state = state.updatedEditState { _ in edit }.withUpdatedLinkBelowMessage(composer.linkBelowMessage)
        return composer.largeMedia.map(state.withUpdatedLargeMedia) ?? state
    }
}

private struct UnsentEdits: Codable {
    static let limit = 20
    var edits: [UnsentEdit] = []
}

private struct UnsentEdit: Codable {
    let message: MessageId, thread: Int64?, text: ChatTextInputState, hidesLinkOf: String?, isLinkBelow: Bool, isMediaLarge: Bool?

    var composer: ChatInterfaceState {
        let state = ChatInterfaceState().withUpdatedLinkBelowMessage(isLinkBelow)
        return isMediaLarge.map(state.withUpdatedLargeMedia) ?? state
    }

    func isShown(by message: Message) -> Bool {
        let shown = ChatEditState(message: message).inputState
        return shown.inputText == text.inputText && shown.messageTextEntities() == text.messageTextEntities()
    }
}

public final class RefusedEdits {
    private struct Key: Hashable { let account: PeerId, message: MessageId }

    public static let shared = RefusedEdits()

    private var waiting: [SubmittedEdit] = [], newest: [Key: Int] = [:], number = 0, restored: Set<PeerId> = []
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

    public func next(in place: SubmittedEdit.Place, over composer: ChatInterfaceState) -> Message? {
        waiting.first { $0.place == place && $0.fits(composer) }?.edit.message
    }

    @discardableResult public func take(_ message: MessageId, account: PeerId) -> SubmittedEdit? {
        waiting.firstIndex { $0.isOf(message, account) }.map { waiting.remove(at: $0) }
    }

    private func isNewest(_ edit: SubmittedEdit) -> Bool { newest[Key(account: edit.place.account, message: edit.edit.message.id)] == edit.number }

    public func keep(_ submitted: SubmittedEdit, in postbox: Postbox) {
        guard submitted.place.mode == .history else { return }
        let edit = submitted.edit, composer = submitted.composer
        let unsent = UnsentEdit(message: edit.message.id, thread: submitted.place.thread, text: edit.inputState, hidesLinkOf: edit.disableUrlPreview, isLinkBelow: composer.linkBelowMessage, isMediaLarge: composer.largeMedia)
        change(in: postbox) { ($0.filter { $0.message != unsent.message } + [unsent]).suffix(UnsentEdits.limit) }
    }

    public func forget(_ submitted: SubmittedEdit, in postbox: Postbox) {
        if isNewest(submitted) { forget(submitted.edit.message.id, in: postbox) }
    }

    public func forget(_ message: MessageId, in postbox: Postbox) { change(in: postbox) { $0.filter { $0.message != message } } }

    private func change(in postbox: Postbox, _ change: @escaping ([UnsentEdit]) -> [UnsentEdit]) {
        _ = postbox.updateSetting(ApplicationSpecificPreferencesKeys.unsentEdits, default: UnsentEdits()) { UnsentEdits(edits: change($0.edits)) }.startStandalone()
    }

    public func restore(_ account: PeerId, from postbox: Postbox) {
        guard restored.insert(account).inserted else { return }
        let found = postbox.transaction { transaction -> [(UnsentEdit, Message)] in
            let stored = transaction.getPreferencesEntry(key: ApplicationSpecificPreferencesKeys.unsentEdits)?.get(UnsentEdits.self)?.edits ?? []
            let found = stored.compactMap { edit in transaction.getMessage(edit.message).flatMap { edit.isShown(by: $0) ? nil : (edit, $0) } }
            if found.count < stored.count { transaction.setPreferencesEntry(key: ApplicationSpecificPreferencesKeys.unsentEdits, value: PreferencesEntry(UnsentEdits(edits: found.map(\.0)))) }
            return found
        }
        _ = (found |> deliverOnMainQueue).startStandalone(next: { [self] found in
            for (unsent, message) in found where newest[Key(account: account, message: message.id)] == nil {
                let place = SubmittedEdit.Place(account: account, peer: message.id.peerId, thread: unsent.thread)
                let edit = ChatEditState(message: message, state: unsent.text, disableUrlPreview: unsent.hidesLinkOf)
                waiting.append(submit(edit, in: place, over: unsent.composer))
            }
            count.set(waiting.count)
        })
    }
}
