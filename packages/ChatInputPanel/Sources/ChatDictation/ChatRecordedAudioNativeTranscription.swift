import Foundation
import SwiftSignalKit

package enum ChatRecordedAudioTranscriptionPolicy {
    package static func canTranscribe(nativeAvailable: Bool, isSecretChat: Bool) -> Bool { nativeAvailable || !isSecretChat }

    package static func showsRecorderButton(nativeAvailable: Bool, isPaused: Bool, isSecretChat: Bool) -> Bool { nativeAvailable || (isPaused && !isSecretChat) }

    package static func canUseServer(after error: ChatDictationError, isSecretChat: Bool) -> Bool {
        guard !isSecretChat else { return false }
        switch error {
        case .unsupportedLanguage, .unavailable, .failed: return true
        case .microphoneDenied, .speechDenied: return false
        }
    }
}

package func nativeRecordedAudioTranscription(makeEngine: @escaping (@escaping (Result<ChatDictationEngine, ChatDictationError>) -> Void) -> Void) -> Signal<String, ChatDictationError> {
    return Signal { subscriber in
        let session = ChatRecordedAudioNativeSession(subscriber: subscriber)
        session.start(makeEngine: makeEngine)
        return ActionDisposable {
            Queue.mainQueue().async { session.cancel() }
        }
    } |> runOn(Queue.mainQueue())
}

private final class ChatRecordedAudioNativeSession {
    private let subscriber: Subscriber<String, ChatDictationError>
    private var engine: ChatDictationEngine?
    private var text = ""
    private var finished = false

    init(subscriber: Subscriber<String, ChatDictationError>) { self.subscriber = subscriber }

    func start(makeEngine: (@escaping (Result<ChatDictationEngine, ChatDictationError>) -> Void) -> Void) {
        makeEngine { [weak self] result in
            guard let self, !self.finished else {
                if case let .success(engine) = result { engine.cancel() }
                return
            }
            switch result {
            case let .failure(error): self.finish(error)
            case let .success(engine):
                self.engine = engine
                engine.onTranscript = { [weak self] text in self?.text = text }
                engine.onFinish = { [weak self] error in self?.finish(error) }
                engine.start()
            }
        }
    }

    private func finish(_ error: ChatDictationError?) {
        guard !finished else { return }
        finished = true
        let text = self.text
        tearDown()
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            subscriber.putNext(text)
            subscriber.putCompletion()
        } else {
            subscriber.putError(error ?? .failed)
        }
    }

    func cancel() {
        guard !finished else { return }
        finished = true
        tearDown()
    }

    private func tearDown() {
        let engine = self.engine
        self.engine = nil
        engine?.onTranscript = nil
        engine?.onFinish = nil
        engine?.onLevel = nil
        engine?.cancel()
    }
}
