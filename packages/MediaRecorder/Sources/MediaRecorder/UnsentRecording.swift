import ChatModeTypes
import Foundation
import SwiftSignalKit
import TelegramContext
import TelegramCore

public final class UnsentRecording {
    private static let all = Atomic<[UnsentRecording]>(value: [])
    private static let sending = DispatchGroup()

    private let recording: ChatRecordingState
    private let chat: ChatLocation
    private let context: any AccountContextProtocol
    private lazy var taken = recording.takenDraft()
    private var isPrepared = false
    private var isEnqueuing = false
    private var isSent = false
    private var place: EngineMediaResource.Id?

    init(_ recording: ChatRecordingState, in chat: ChatLocation, context: any AccountContextProtocol) {
        self.recording = recording
        self.chat = chat
        self.context = context
        _ = Self.all.modify { $0 + [self] }
    }

    public static func keepAll() -> (_ deadline: DispatchTime) -> Void {
        let stored = DispatchGroup()
        for recording in all.with({ $0 }) {
            stored.enter()
            recording.store(then: stored.leave)
        }
        return { deadline in
            _ = stored.wait(timeout: deadline)
            _ = sending.wait(timeout: deadline)
        }
    }

    func prepared(_ media: [MediaSenderContainer]) -> Signal<[MediaSenderContainer], NoError> {
        guard !media.isEmpty else { return .single(media) }
        isPrepared = true
        media.forEach { $0.enqueuing = enqueuing }
        return Signal { [self] subscriber in
            taken.ready.notify(queue: .main) {
                subscriber.putNext(media)
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
    }

    func finishedPreparing() {
        if !isPrepared { forget() }
    }

    private func enqueuing(_ message: Signal<[EngineMessage.Id?], NoError>) -> Signal<[EngineMessage.Id?], NoError> {
        Signal<Bool, NoError> { [self] subscriber in
            ChatRecordingState.storing.async { [self] in
                let begins = place == nil && !isEnqueuing
                if begins {
                    isEnqueuing = true
                    Self.sending.enter()
                }
                subscriber.putNext(begins)
                subscriber.putCompletion()
            }
            return EmptyDisposable
        } |> filter { $0 } |> deliverOnMainQueue |> mapToSignal { [self] _ in
            message |> beforeNext(finish) |> afterCompleted { self.finish([]) }
        }
    }

    private func finish(_ ids: [EngineMessage.Id?]) {
        ChatRecordingState.storing.async { [self] in
            guard isEnqueuing else { return }
            isEnqueuing = false
            isSent = ids.contains { $0 != nil }
            guard isSent else { return store(then: Self.sending.leave) }
            forget()
            guard let place else { return Self.sending.leave() }
            _ = context.engine.resources.removeCachedResources(ids: [place], force: true).start(completed: Self.sending.leave)
        }
    }

    private func forget() { _ = Self.all.modify { $0.filter { $0 !== self } } }

    private func store(then done: @escaping () -> Void) {
        taken.ready.notify(queue: ChatRecordingState.storing) { [self] in
            let draft = taken.draft.with { $0 }
            if !isSent, place == nil, let draft {
                place = ChatRecordingState.store(draft, in: chat, context: context)
            }
            if !isEnqueuing, place != nil || draft == nil { forget() }
            done()
        }
    }
}
