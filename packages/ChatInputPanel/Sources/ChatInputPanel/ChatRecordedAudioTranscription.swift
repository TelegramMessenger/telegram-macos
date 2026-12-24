import AppAnalytics
import Foundation
import InputDataUI
import LoomCore; import PlatformServices
import SwiftSignalKit
import TelegramCallsCore
import TelegramCore
import TelegramUtils

public enum ChatRecordedAudioTranscriptionError: Error, Equatable {
    case native(ChatDictationError)
    case server(AudioFileTranscriptionError)
}

struct ChatTranscriptionNotice: Equatable {
    let kind: String
    var seconds = 0

    init(_ error: ChatRecordedAudioTranscriptionError) {
        switch error {
        case let .native(error): kind = (error == .failed ? .unavailable : error).rawValue
        case .server(.premiumRequired): kind = "premiumRequired"
        case let .server(.limitExceeded(delay)): (kind, seconds) = ("limitExceeded", Int(delay))
        case .server(.tooBig): kind = "tooBig"
        case .server(.tooLong): kind = "tooLong"
        case .server(.invalidAudio), .server(.inputFileInvalid): kind = "invalidAudio"
        case .server: kind = "failed"
        }
    }

    var prompt: Value { ChatInputRootPlanner.shared.resolve("transcriptionNotice", [.string(kind), .int(seconds)], document: nil, cache: false)["prompt"] ?? .null }

    func show(for window: PlatformWindow, analyticsContext: AnalyticsContext) {
        let presentation = analyticsContext.beginPresentation()
        LoomAsk.present(for: window, spec: prompt, appName: appName, images: nil) { [kind] answer in
            if case let .record(answer) = answer, answer["button"] == .string("third") { openSystemSettings(kind == "microphoneDenied" ? .microphone : .speechRecognition) }
            presentation.end()
        }
    }
}

func finalRecordedAudioTranscript(_ signal: Signal<AudioFileTranscription, AudioFileTranscriptionError>, timeout: Double = 120) -> Signal<String, AudioFileTranscriptionError> {
    return signal
    |> filter { !$0.isPending }
    |> take(1)
    |> map { $0.text }
    |> SwiftSignalKit.timeout(timeout, queue: Queue.concurrentDefaultQueue(), alternate: .fail(.timedOut))
}

private func requireRecordedAudioText<E>(_ signal: Signal<String, E>, emptyError: E) -> Signal<String, E> {
    return Signal { subscriber in
        let hasText = Atomic(value: false)
        return signal.start(next: { text in
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return subscriber.putError(emptyError) }
            _ = hasText.swap(true)
            subscriber.putNext(text)
        }, error: subscriber.putError, completed: {
            if hasText.with({ $0 }) {
                subscriber.putCompletion()
            } else {
                subscriber.putError(emptyError)
            }
        })
    }
}

func transcribeRecordedAudio(native: (() -> Signal<String, ChatDictationError>)?, server: @escaping () -> Signal<String, AudioFileTranscriptionError>, isSecretChat: Bool) -> Signal<String, ChatRecordedAudioTranscriptionError> {
    return deferred {
        let serverResult: () -> Signal<String, ChatRecordedAudioTranscriptionError> = {
            return requireRecordedAudioText(server(), emptyError: .failed)
            |> mapError { ChatRecordedAudioTranscriptionError.server($0) }
        }
        guard let native else { return isSecretChat ? .fail(.native(.unavailable)) : serverResult() }
        return requireRecordedAudioText(native(), emptyError: .failed)
        |> mapError { ChatRecordedAudioTranscriptionError.native($0) }
        |> `catch` { error -> Signal<String, ChatRecordedAudioTranscriptionError> in
            guard case let .native(nativeError) = error,
                  ChatRecordedAudioTranscriptionPolicy.canUseServer(after: nativeError, isSecretChat: isSecretChat) else {
                return .fail(error)
            }
            return serverResult()
        }
    }
}

func deliverRecordedAudioTranscription(_ signal: Signal<String, ChatRecordedAudioTranscriptionError>, cancelled: @escaping () -> Void) -> Signal<String, ChatRecordedAudioTranscriptionError> {
    return Signal { subscriber in
        let terminal = Atomic(value: false)
        let disposable = (signal |> deliverOnMainQueue).start(next: { text in
            _ = terminal.swap(true)
            subscriber.putNext(text)
        }, error: { error in
            _ = terminal.swap(true)
            subscriber.putError(error)
        }, completed: {
            _ = terminal.swap(true)
            subscriber.putCompletion()
        })
        return ActionDisposable {
            disposable.dispose()
            if !terminal.swap(true) { Queue.mainQueue().async(cancelled) }
        }
    }
}
