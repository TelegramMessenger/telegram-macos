import ChatModeTypes
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

public struct SubmittedEdit {
    public struct Place: Equatable {
        let account: PeerId, peer: PeerId, thread: Int64?, mode: ChatMode

        public init(account: PeerId, location: ChatLocation, mode: ChatMode) {
            (self.account, peer, thread, self.mode) = (account, location.peerId, location.threadId, mode)
        }
    }

    let edit: ChatEditState, place: Place, composer: ChatInterfaceState

    public init(_ edit: ChatEditState, in place: Place, over composer: ChatInterfaceState) {
        (self.edit, self.place, self.composer) = (edit.withUpdatedLoadingState(.none), place, composer)
    }

    func fits(_ now: ChatInterfaceState) -> Bool {
        now.editState == nil && now.suggestPost == nil
            && (now.inputState.inputText.isEmpty || now.inputState.inputText == composer.inputState.inputText)
            && (now.replyMessageId == nil || now.replyMessageId == composer.replyMessageId)
            && (now.forwardMessageIds.isEmpty || now.forwardMessageIds == composer.forwardMessageIds)
    }

    func isOf(_ message: MessageId, _ account: PeerId) -> Bool { edit.message.id == message && place.account == account }
}

public final class RefusedEdits {
    public static let shared = RefusedEdits()

    private var waiting: [SubmittedEdit] = []
    private let count = ValuePromise(0, ignoreRepeated: false)
    public var changes: Signal<Int, NoError> { count.get() }

    public init() {}

    public func refuse(_ submitted: SubmittedEdit) -> Bool {
        let message = submitted.edit.message.id, account = submitted.place.account
        waiting.removeAll { $0.isOf(message, account) }
        waiting.append(submitted)
        count.set(waiting.count)
        return !waiting.contains { $0.isOf(message, account) }
    }

    public func next(in place: SubmittedEdit.Place, over composer: ChatInterfaceState) -> Message? {
        waiting.first { $0.place == place && $0.fits(composer) }?.edit.message
    }

    @discardableResult public func take(_ message: MessageId, account: PeerId) -> ChatEditState? {
        waiting.firstIndex { $0.isOf(message, account) }.map { waiting.remove(at: $0).edit }
    }
}
