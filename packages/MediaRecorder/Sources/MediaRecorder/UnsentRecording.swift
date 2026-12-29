import ChatModeTypes
import Foundation
import SwiftSignalKit
import TelegramContext
import TelegramCore

public final class UnsentRecording {
    private typealias Outcome = (isSent: Bool, place: EngineMediaResource.Id?)
    private static let longestWait: TimeInterval = 0.7
    private static var all: [UnsentRecording] = []

    private let recording: ChatRecordingState
    private let chat: ChatLocation
    private let context: any AccountContextProtocol
    private let enqueued = DispatchSemaphore(value: 0)
    private let outcome = Atomic<Outcome>(value: (false, nil))
    private let draft = Atomic<ChatRecordingState.Draft?>(value: nil)
    private lazy var drafted: DispatchGroup = {
        let drafted = DispatchGroup()
        drafted.enter()
        recording.takeDraft { [draft] in
            _ = draft.swap($0)
            drafted.leave()
        }
        return drafted
    }()
    private var isPrepared = false
    private var isEnqueuing = false

    init(_ recording: ChatRecordingState, in chat: ChatLocation, context: any AccountContextProtocol) {
        self.recording = recording
        self.chat = chat
        self.context = context
        Self.all.append(self)
    }

    public static func keepAll(until deadline: DispatchTime) {
        let unsent = all, confirmation = min(deadline, .now() + longestWait)
        all = []
        unsent.forEach { $0.keep(until: deadline, confirmedBy: confirmation) }
    }

    func prepared(_ media: [MediaSenderContainer]) -> Signal<[MediaSenderContainer], NoError> {
        guard !media.isEmpty else { return .single(media) }
        isPrepared = true
        media.forEach { $0.enqueuing = enqueuing }
        return Signal { [self] subscriber in
            drafted.notify(queue: .main) {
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

    private func keep(until deadline: DispatchTime, confirmedBy confirmation: DispatchTime) {
        if isEnqueuing, enqueued.wait(timeout: confirmation) == .success, outcome.with({ $0.isSent }) { return }
        _ = drafted.wait(timeout: deadline)
        store()
    }

    private func store() {
        guard let draft = draft.with({ $0 }) else { return }
        let place = ChatRecordingState.store(draft, in: chat, context: context)
        removeIfStored(outcome.modify { ($0.isSent, place) })
    }

    private func removeIfStored(_ outcome: Outcome) {
        if outcome.isSent, let place = outcome.place { _ = context.engine.resources.removeCachedResources(ids: [place], force: true).start() }
    }
}
