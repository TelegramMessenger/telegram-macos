import ChatModeTypes
import Foundation
import SwiftSignalKit
import TelegramContext
import TelegramCore

public final class UnsentRecording {
    private typealias Outcome = (isSent: Bool, place: EngineMediaResource.Id?)
    private static let removing = DispatchGroup()
    private static var all: [UnsentRecording] = []

    private let recording: ChatRecordingState
    private let chat: ChatLocation
    private let context: any AccountContextProtocol
    private let enqueued = DispatchSemaphore(value: 0)
    private let outcome = Atomic<Outcome>(value: (false, nil))
    private lazy var taken = recording.takenDraft()
    private var isPrepared = false
    private var isEnqueuing = false

    init(_ recording: ChatRecordingState, in chat: ChatLocation, context: any AccountContextProtocol) {
        self.recording = recording
        self.chat = chat
        self.context = context
        Self.all.append(self)
    }

    public static func readAll() { all.forEach { _ = $0.taken } }

    public static func keepAll(until deadline: DispatchTime) -> () -> Void {
        let unsent = all
        all = []
        unsent.forEach { $0.keep(until: deadline) }
        return {
            for recording in unsent where recording.isEnqueuing { _ = recording.enqueued.wait(timeout: deadline) }
            _ = removing.wait(timeout: deadline)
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
        Signal<Void, NoError>.single(()) |> deliverOnMainQueue |> filter { [self] in
            isEnqueuing = Self.all.contains { $0 === self }
            return isEnqueuing
        } |> mapToSignal { message } |> beforeNext(finish)
    }

    private func finish(_ ids: [EngineMessage.Id?]) {
        let isSent = ids.contains { $0 != nil }
        if isSent { removeIfStored(outcome.modify { (true, $0.place) }) }
        enqueued.signal()
        Queue.mainQueue().async { [self] in
            guard Self.all.contains(where: { $0 === self }) else { return }
            forget()
            if !isSent { store() }
        }
    }

    private func forget() { Self.all.removeAll { $0 === self } }

    private func keep(until deadline: DispatchTime) {
        guard !outcome.with({ $0.isSent }) else { return }
        _ = taken.ready.wait(timeout: deadline)
        store()
    }

    private func store() {
        guard let draft = taken.draft.with({ $0 }) else { return }
        let place = ChatRecordingState.store(draft, in: chat, context: context)
        removeIfStored(outcome.modify { ($0.isSent, place) })
    }

    private func removeIfStored(_ outcome: Outcome) {
        guard outcome.isSent, let place = outcome.place else { return }
        Self.removing.enter()
        _ = context.engine.resources.removeCachedResources(ids: [place], force: true).start(completed: Self.removing.leave)
    }
}
