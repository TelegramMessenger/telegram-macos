import ChatInputText
import ChatModeTypes
import Foundation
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
            switch mode {
            case .thread, .preview: self.mode = .history
            default: self.mode = contents == nil && mode.customChatLink == nil ? mode : nil
            }
        }

        public init(account: PeerId, peer: PeerId, thread: Int64?) { (self.account, self.peer, self.thread, mode, contents) = (account, peer, thread, .history, nil) }
    }

    public let edit: ChatEditState
    let number: Int, place: Place, composer: ChatInterfaceState

    func with(_ edit: ChatEditState) -> SubmittedEdit { SubmittedEdit(edit: edit, number: number, place: place, composer: composer) }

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
    let message: MessageId, thread: Int64?, text: ChatTextInputState, hidesLinkOf: String?, isLinkBelow: Bool, isMediaLarge: Bool?, article: Data?

    func composer(_ transaction: Transaction) -> ChatInterfaceState {
        let stored = thread.map { transaction.getPeerChatThreadInterfaceState(message.peerId, threadId: $0) } ?? transaction.getPeerChatInterfaceState(message.peerId)
        return ChatInterfaceState.parse(stored.flatMap(_internal_decodeStoredChatInterfaceState)) ?? .init()
    }

    func edit(_ transaction: Transaction) -> ChatEditState? {
        guard let message = transaction.getMessage(message) else { return nil }
        let page = article.map { InstantPage(decoder: PostboxDecoder(buffer: MemoryBuffer(data: $0))) }
        let edit = ChatEditState(message: message, state: text, disableUrlPreview: hidesLinkOf, linkBelowMessage: isLinkBelow, largeMedia: isMediaLarge, article: page)
        return edit.changesDraft || edit.changesArticle ? edit : nil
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
        waiting.removeAll { $0.place.account == place.account && $0.edit.message.id == edit.message.id && isNewest($0) }
        number += 1
        newest[Key(account: place.account, message: edit.message.id)] = number
        return SubmittedEdit(edit: edit, number: number, place: place, composer: composer)
    }

    public func refuse(_ refused: SubmittedEdit, stored: Message? = nil) -> Bool? {
        guard isNewest(refused) else { return nil }
        waiting.append(refused.with(refused.edit.rebased(on: stored)))
        count.set(waiting.count)
        return !waiting.contains { $0.number == refused.number }
    }

    public func putBack(_ refused: SubmittedEdit, as edit: ChatEditState, in postbox: Postbox) {
        waiting.insert(refused.with(edit), at: waiting.firstIndex { $0.number > refused.number } ?? waiting.endIndex)
        if isNewest(refused) { keep(refused.with(edit), in: postbox) }
    }

    public func next(in place: SubmittedEdit.Place, over composer: ChatInterfaceState) -> Message? {
        waiting.first { $0.place == place && $0.fits(composer) }.flatMap { refused($0.edit.message.id, account: place.account) }?.message
    }

    @discardableResult public func take(_ message: MessageId, account: PeerId) -> SubmittedEdit? {
        waiting.lastIndex { $0.edit.message.id == message && $0.place.account == account }.map { waiting.remove(at: $0) }
    }

    public func refused(_ message: MessageId, account: PeerId) -> ChatEditState? { waiting.last { $0.edit.message.id == message && $0.place.account == account }?.edit }

    private func isNewest(_ edit: SubmittedEdit) -> Bool { newest[Key(account: edit.place.account, message: edit.edit.message.id)] == edit.number }

    public func keep(_ submitted: SubmittedEdit, in postbox: Postbox) {
        guard submitted.place.mode == .history else { return }
        let edit = submitted.edit, article = edit.article.map { PostboxEncoder().encodeObjectToRawData($0).data }
        let unsent = UnsentEdit(message: edit.message.id, thread: submitted.place.thread, text: edit.inputState, hidesLinkOf: edit.disableUrlPreview,
                                isLinkBelow: edit.linkBelowMessage, isMediaLarge: edit.largeMedia, article: article)
        change(in: postbox) { ($0.filter { $0.message != unsent.message } + [unsent]).suffix(UnsentEdits.limit) }
    }

    public func forget(_ submitted: SubmittedEdit, in postbox: Postbox) {
        if isNewest(submitted) { change(in: postbox) { $0.filter { $0.message != submitted.edit.message.id } } }
    }

    public func drop(_ messages: [MessageId], account: PeerId, in postbox: Postbox) {
        waiting.removeAll { $0.place.account == account && messages.contains($0.edit.message.id) }
        messages.forEach { newest[Key(account: account, message: $0)] = nil }
        change(in: postbox) { $0.filter { !messages.contains($0.message) } }
    }

    private func change(in postbox: Postbox, _ change: @escaping ([UnsentEdit]) -> [UnsentEdit]) {
        _ = postbox.updateSetting(ApplicationSpecificPreferencesKeys.unsentEdits, default: UnsentEdits()) { UnsentEdits(edits: change($0.edits)) }.startStandalone()
    }

    public func restore(_ account: PeerId, from postbox: Postbox) {
        guard restored.insert(account).inserted else { return }
        let found = postbox.transaction { transaction -> [(UnsentEdit, ChatEditState, ChatInterfaceState)] in
            let stored = transaction.getPreferencesEntry(key: ApplicationSpecificPreferencesKeys.unsentEdits)?.get(UnsentEdits.self)?.edits ?? []
            let found = stored.compactMap { unsent in unsent.edit(transaction).map { (unsent, $0, unsent.composer(transaction)) } }
            if found.count < stored.count { transaction.setPreferencesEntry(key: ApplicationSpecificPreferencesKeys.unsentEdits, value: PreferencesEntry(UnsentEdits(edits: found.map(\.0)))) }
            return found
        }
        _ = (found |> deliverOnMainQueue).startStandalone(next: { [self] found in
            for (unsent, edit, composer) in found where newest[Key(account: account, message: unsent.message)] == nil {
                waiting.append(submit(edit, in: .init(account: account, peer: unsent.message.peerId, thread: unsent.thread), over: composer))
            }
            count.set(waiting.count)
        })
    }
}
