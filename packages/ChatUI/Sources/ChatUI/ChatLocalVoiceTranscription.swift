import Foundation
import ChatHistoryModel
import OnDeviceSpeech
import Postbox
@preconcurrency import SwiftSignalKit
import TelegramCore
import VoiceOpusReader

enum LocalVoiceTranscriptionUpdate {
    case preview(LocalVoiceTranscript)
    case complete(LocalVoiceTranscript)
    case failed
}

func decodeVoiceTranscriptionPCM(path: String, isCancelled: () -> Bool) -> [Float]? {
    guard let reader = voice_opus_open(path) else {
        return nil
    }
    defer { voice_opus_close(reader) }

    var stereo = [Float](repeating: 0, count: 11_520)
    var pcm: [Float] = []
    var sum: Float = 0
    var pendingFrames = 0
    while !isCancelled() {
        let frames = stereo.withUnsafeMutableBufferPointer { buffer in
            Int(voice_opus_read_stereo(reader, buffer.baseAddress, Int32(buffer.count)))
        }
        guard frames >= 0, frames <= stereo.count / 2 else {
            return nil
        }
        if frames == 0 {
            return pcm.isEmpty ? nil : pcm
        }
        for index in 0 ..< frames {
            sum += stereo[index * 2] + stereo[index * 2 + 1]
            pendingFrames += 1
            if pendingFrames == 3 {
                pcm.append(min(1, max(-1, sum / 6)))
                sum = 0
                pendingFrames = 0
            }
        }
    }
    return nil
}

private func voiceTranscriptionPath(account: Account, message: Message, file: TelegramMediaFile) -> Signal<String?, NoError> {
    if let resource = file.resource as? LocalFileReferenceMediaResource {
        return .single(resource.localFilePath)
    }
    let mediaBox = account.postbox.mediaBox
    let reference = FileMediaReference.message(message: MessageReference(message), media: file)
    let ready = mediaBox.resourceData(file.resource)
    |> take(1)
    |> map { $0.complete ? $0.storagePath : nil }
    let fetched = fetchedMediaResource(mediaBox: mediaBox, userLocation: .peer(message.id.peerId), userContentType: .init(file: file), reference: reference.resourceReference(file.resource), statsCategory: .audio)
    return (fetched
    |> ignoreValues
    |> map { _ -> String? in }
    |> then(ready |> castError(FetchResourceError.self))
    |> `catch` { _ in .single(nil) })
}

@available(macOS 10.15, *)
func locallyTranscribeVoiceMessage(account: Account, message: Message, file: TelegramMediaFile) -> Signal<LocalVoiceTranscriptionUpdate, NoError> {
    return voiceTranscriptionPath(account: account, message: message, file: file)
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

                let pcm = { () -> [Float]? in
                    guard !Task.isCancelled, let lease = MediaBoxContent.lease(path: path, fileName: "voice.ogg") else {
                        return nil
                    }
                    defer { lease.release() }
                    return decodeVoiceTranscriptionPCM(path: lease.path, isCancelled: { Task.isCancelled })
                }()
                guard let pcm, !Task.isCancelled else { return }

                let models = SpeechModels.shared
                async let identified = models.languageID(Array(pcm.prefix(90 * 16_000)), wait: true, explicit: true)
                guard var route = await models.startingRoute(account: account, peerId: message.id.peerId, allowFallback: true) else {
                    return
                }
                if let verdict = await identified, verdict.speechSeconds >= 0.5 {
                    if let language = verdict.language(minimum: 0.60) {
                        route = models.route(for: language, current: route) ?? route
                    } else {
                        route = models.route(among: verdict.probabilities, current: route) ?? route
                    }
                }
                guard !Task.isCancelled, let recognizer = await models.load(route, explicit: true), !Task.isCancelled else {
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
        guard case let .complete(transcript) = update else {
            return .single(update)
        }
        guard let entry = CodableEntry(transcript) else {
            return .single(.failed)
        }
        return TelegramEngine(account: account).messages.updateLocallyDerivedData(messageId: message.id, update: { data in
            var data = data
            data[LocalVoiceTranscript.derivedDataKey(resourceId: transcript.resourceId)] = entry
            return data
        })
        |> map { _ -> LocalVoiceTranscriptionUpdate in }
        |> then(.single(update))
    }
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
