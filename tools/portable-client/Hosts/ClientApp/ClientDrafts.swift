import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

struct ClientStoredDraft: Equatable {
    let text: String
    let entities: [MessageTextEntity]
    let reply: MessageId?
}

enum ClientDraftSync {
    static let pauseDelay: Double = 0.5

    static func normalized(text: String, entities: [MessageTextEntity] = [], reply: MessageId?) -> ClientStoredDraft? {
        guard !text.isEmpty || reply != nil else { return nil }
        return ClientStoredDraft(text: text, entities: text.isEmpty ? [] : entities, reply: reply)
    }

    static func decode(_ input: SynchronizeableChatInputState?) -> ClientStoredDraft? {
        guard let input else { return nil }
        return normalized(text: input.text, entities: input.entities, reply: input.replySubject?.messageId)
    }

    static func decode(_ state: StoredPeerChatInterfaceState?) -> ClientStoredDraft? {
        guard let state else { return nil }
        return decode(_internal_decodeStoredChatInterfaceState(state: state)?.synchronizeableInputState)
    }

    static func encode(_ draft: ClientStoredDraft?, timestamp: Int32) -> SynchronizeableChatInputState? {
        guard let draft, !draft.text.isEmpty || draft.reply != nil else { return nil }
        let subject = draft.reply.map { EngineMessageReplySubject(messageId: $0, quote: nil, innerSubject: nil) }
        return SynchronizeableChatInputState(
            replySubject: subject,
            text: draft.text,
            entities: draft.entities,
            timestamp: timestamp,
            textSelection: nil,
            messageEffectId: nil,
            suggestedPost: nil
        )
    }

    static func previewText(from state: StoredPeerChatInterfaceState?) -> String? {
        guard let draft = decode(state), !draft.text.isEmpty else { return nil }
        return draft.text.replacingOccurrences(of: "\n", with: " ")
    }

    static func chatListSpans(label: String, draftText: String) -> [Value] {
        [["text": .string(label + " "), "color": "draftLabel"], ["text": .string(draftText)]]
    }
}

final class ClientDraftStore {
    private let engine: TelegramEngine
    private var timer: ClientTimer?
    private var pending: (place: PeerAndThreadId, draft: ClientStoredDraft?)?
    private var writing: [PeerAndThreadId: DispatchSemaphore] = [:]
    private var saved: DispatchSemaphore?

    init(engine: TelegramEngine) {
        self.engine = engine
    }

    func hasChanges(_ place: PeerAndThreadId) -> Bool {
        pending?.place == place || writing[place] != nil
    }

    func schedule(place: PeerAndThreadId, draft: ClientStoredDraft?) {
        if pending?.place != place { flush() }
        pending = (place, draft)
        timer = ClientTimer(ClientDraftSync.pauseDelay, repeats: false) { [weak self] in self?.flush() }
    }

    func flush(place: PeerAndThreadId? = nil) {
        guard let current = pending, place == nil || current.place == place else { return }
        save(current.place, current.draft)
    }

    func finish(within limit: Double = 2) {
        flush()
        _ = saved?.wait(timeout: .now() + limit)
        saved = nil
    }

    func save(_ place: PeerAndThreadId, _ draft: ClientStoredDraft?) {
        if pending?.place == place { (timer, pending) = (nil, nil) }
        let done = DispatchSemaphore(value: 0)
        saved = done
        let writePending = writing.updateValue(done, forKey: place) != nil
        let inputState = ClientDraftSync.encode(draft, timestamp: Int32(Date().timeIntervalSince1970))
        let update = engine.peers.getOpaqueChatInterfaceState(peerId: place.peerId, threadId: place.threadId)
            |> mapToSignal { [engine] previous -> Signal<Never, NoError> in
                guard writePending || ClientDraftSync.decode(previous?.synchronizeableInputState) != draft else { return .complete() }
                return engine.peers.setOpaqueChatInterfaceState(
                    peerId: place.peerId,
                    threadId: place.threadId,
                    state: OpaqueChatInterfaceState(
                        opaqueData: previous?.opaqueData,
                        historyScrollMessageIndex: previous?.historyScrollMessageIndex,
                        mediaDraftState: previous?.mediaDraftState,
                        synchronizeableInputState: inputState
                    )
                )
            }
        let _ = (update |> beforeCompleted { done.signal() } |> deliverOnMainQueue).start(completed: { [weak self] in
            if self?.writing[place] === done { self?.writing[place] = nil }
        })
    }
}
