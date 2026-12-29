import Foundation
import ChatHistoryModel
import OnDeviceSpeech
@preconcurrency import SwiftSignalKit
import TelegramCore
import TelegramMedia

enum LocalVoiceTranscriptionUpdate {
    case preview(LocalVoiceTranscript)
    case complete(LocalVoiceTranscript)
    case failed
}

private func voiceTranscriptionPath(engine: TelegramEngine, message: EngineMessage, file: TelegramMediaFile, localOnly: Bool) -> Signal<String?, NoError> {
    if let resource = file.resource as? LocalFileReferenceMediaResource {
        return .single(resource.localFilePath)
    }
    let resources = engine.resources
    let ready = resources.data(resource: EngineMediaResource(file.resource))
    |> take(1)
    |> map { $0.isComplete ? $0.storagePath : nil }
    if localOnly { return ready }
    let reference = FileMediaReference.message(message: MessageReference(message._asMessage()), media: file)
    let fetched = resources.fetch(reference: reference.resourceReference(file.resource), userLocation: .peer(message.id.peerId), userContentType: .init(file: file), statsCategory: file.isInstantVideo ? .video : .audio)
    return (fetched
    |> ignoreValues
    |> map { _ -> String? in }
    |> then(ready |> castError(EngineFetchResourceError.self))
    |> `catch` { _ in .single(nil) })
}

@available(macOS 10.15, *)
func locallyTranscribeVoiceMessage(account: Account, message: EngineMessage, file: TelegramMediaFile, localOnly: Bool) -> Signal<LocalVoiceTranscriptionUpdate, NoError> {
    let engine = TelegramEngine(account: account)
    return voiceTranscriptionPath(engine: engine, message: message, file: file, localOnly: localOnly)
    |> mapToSignal { path -> Signal<LocalVoiceTranscriptionUpdate, NoError> in
        guard let path else {
            return .single(.failed)
        }
        return Signal { subscriber in
            let cancelled = Atomic(value: false)
            let task = Task.detached(priority: .userInitiated) {
                var didFinish = false
                defer {
                    if !Task.isCancelled {
                        if !didFinish {
                            subscriber.putNext(.failed)
                        }
                        subscriber.putCompletion()
                    }
                }

                let models = SpeechModels.shared
                let languageWindow = VoiceTranscriptionPrefix(length: 45 * 16_000)
                async let decoded = VoiceTranscriptionDecoder.read(path: path, prefix: languageWindow)
                async let identified = identifyVoiceLanguage(models: models, window: languageWindow)
                guard let startingRoute = await models.startingRoute(account: account, peerId: message.id.peerId, allowFallback: true) else {
                    return
                }
                async let preloaded = models.loadIfInstalled(startingRoute)
                guard let pcm = await decoded, !Task.isCancelled else { return }

                var route = startingRoute
                if let verdict = await identified, verdict.speechSeconds >= 0.5 {
                    if let language = verdict.language(minimum: 0.60) {
                        route = models.route(for: language, current: route) ?? route
                    } else {
                        route = models.route(among: verdict.probabilities, current: route) ?? route
                    }
                }
                let preloadedRecognizer = route.modelKey == startingRoute.modelKey ? await preloaded : nil
                let loaded: SpeechRecognizer?
                if let preloadedRecognizer {
                    loaded = preloadedRecognizer
                } else {
                    loaded = await models.load(route, explicit: true)
                }
                guard !Task.isCancelled, let recognizer = loaded else {
                    return
                }

                let resourceId = file.resource.id.stringRepresentation
                let worker = DispatchQueue(label: "Telegram.Speech.VoiceMessage", qos: .userInitiated)
                let transcriptionRoute = route
                let transcript = await withCheckedContinuation { continuation in
                    worker.async {
                        continuation.resume(returning: transcribeVoicePCM(pcm, resourceId: resourceId, recognizer: recognizer, route: transcriptionRoute, cancelled: cancelled, preview: { subscriber.putNext(.preview($0)) }))
                    }
                }
                guard let transcript, !Task.isCancelled else { return }
                didFinish = true
                subscriber.putNext(.complete(transcript))
            }
            return ActionDisposable {
                _ = cancelled.swap(true)
                task.cancel()
            }
        }
    }
    |> mapToSignal { update -> Signal<LocalVoiceTranscriptionUpdate, NoError> in
        guard !localOnly, case let .complete(transcript) = update else {
            return .single(update)
        }
        guard let entry = EngineCodableEntry(transcript) else {
            return .single(.failed)
        }
        let messages = engine.messages
        let save = messages.storeLocallyDerivedData(messageId: message.id, key: LocalVoiceTranscript.derivedDataKey(resourceId: transcript.resourceId), value: entry)
        let index = file.isVoice && (message._asMessage().audioTranscription?.id ?? 0) == 0
        return (index ? save |> then(messages.storeLocallyTranscribedAudio(messageId: message.id, text: transcript.text, isFinal: true, error: nil)) : save)
        |> map { _ -> LocalVoiceTranscriptionUpdate in }
        |> then(.single(update))
    }
}

@available(macOS 10.15, *)
private func identifyVoiceLanguage(models: SpeechModels, window: VoiceTranscriptionPrefix) async -> SpeechLanguageVerdict? {
    guard let samples = await window.samples() else { return nil }
    return await models.languageID(samples, wait: true, explicit: true)
}

private func transcribeVoicePCM(_ pcm: [Float], resourceId: String, recognizer: SpeechRecognizer, route: SpeechRoute, cancelled: Atomic<Bool>, preview: (LocalVoiceTranscript) -> Void) -> LocalVoiceTranscript? {
    guard !cancelled.with({ $0 }) else { return nil }

    var text = ""
    var utf16Length = 0
    var timings: [LocalVoiceTranscript.TimedWord] = []
    let success = recognizer.transcribe(pcm, route: route) { words, _ in
        guard !cancelled.with({ $0 }) else { return false }
        let previousLength = utf16Length
        for word in words where !word.text.isEmpty {
            if utf16Length > 0, !word.join {
                text.append(" ")
                utf16Length += 1
            }
            let length = word.text.utf16.count
            let range = NSRange(location: utf16Length, length: length)
            text.append(word.text)
            utf16Length += length
            if word.start.isFinite, word.end.isFinite, word.start >= 0, word.end > word.start {
                timings.append(.init(range: range, start: word.start, end: word.end))
            }
        }
        if utf16Length != previousLength {
            preview(.init(resourceId: resourceId, text: text, words: []))
        }
        return true
    }

    guard success, !text.isEmpty else { return nil }
    return LocalVoiceTranscript(resourceId: resourceId, text: text, words: timings)
}
