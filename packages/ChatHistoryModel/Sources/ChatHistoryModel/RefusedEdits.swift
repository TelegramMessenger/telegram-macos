import ChatModeTypes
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

public final class RefusedEdits {
    private struct Key: Hashable { let account: PeerId, message: MessageId }

    public static let shared = RefusedEdits()

    private var waiting: [SubmittedEdit] = [], newest: [Key: Int] = [:], number = 0
    private let count = ValuePromise(0, ignoreRepeated: false)
    public var changes: Signal<Int, NoError> { count.get() }

    public init() {}

    public func submit(_ edit: ChatEditState, in place: SubmittedEdit.Place, over composer: ChatInterfaceState) -> SubmittedEdit {
        take(edit.message.id, account: place.account)
        number += 1
        newest[Key(account: place.account, message: edit.message.id)] = number
        return SubmittedEdit(number: number, edit: edit.withUpdatedLoadingState(.none), place: place, composer: composer)
    }

    public func keep(_ refused: SubmittedEdit) -> Bool {
        guard newest[Key(account: refused.place.account, message: refused.edit.message.id)] == refused.number else { return false }
        waiting.append(refused)
        return true
    }

    public func offer(_ refused: SubmittedEdit) -> Bool {
        count.set(waiting.count)
        return !waiting.contains { $0.number == refused.number }
    }

    public func next(in place: SubmittedEdit.Place, over composer: ChatInterfaceState) -> Message? {
        waiting.first { $0.place == place && $0.fits(composer) }?.edit.message
    }

    @discardableResult public func take(_ message: MessageId, account: PeerId) -> SubmittedEdit? {
        waiting.firstIndex { $0.isOf(message, account) }.map { waiting.remove(at: $0) }
    }
}
