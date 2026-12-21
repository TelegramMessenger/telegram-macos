import TelegramCore
import Postbox
import SwiftSignalKit
import ChatHistoryModel

extension ChatController {
    @available(macOS 10.15, *)
    func transcribeVoiceMessageLocally(_ message: Message, file: TelegramMediaFile, expand: Bool) {
        let id = message.id
        let resourceId = file.resource.id.stringRepresentation
        let current = uiState.with { $0.localVoiceTranscriptions[id] }
        func setState(_ transcription: LocalVoiceTranscriptionState) {
            mutateState { state in
                state.localVoiceTranscriptions[id] = transcription
            }
        }

        if let current, current.resourceId == resourceId {
            switch current {
            case .loading, .running:
                return
            case let .preview(transcript):
                setState(expand ? .revealed(transcript) : .collapsed(transcript))
                return
            case let .revealed(transcript):
                setState(.collapsed(transcript))
                return
            case let .collapsed(transcript):
                setState(.revealed(transcript))
                return
            case .failed:
                break
            }
        }
        localVoiceTranscriptionRequests.removeValue(forKey: id)?.dispose()
        let fallback = LocalVoiceTranscript.finishedCloud(in: message, resourceId: resourceId)
        if let stored = LocalVoiceTranscript.stored(in: message, resourceId: resourceId) ?? (file.isVoice ? fallback : nil) {
            setState(expand || file.isInstantVideo ? .revealed(stored) : .collapsed(stored))
            return
        }
        let failed: LocalVoiceTranscriptionState = fallback.map(LocalVoiceTranscriptionState.revealed) ?? .failed(resourceId)
        guard (file.duration ?? 0) <= LocalVoiceTranscript.maximumDuration else {
            setState(failed)
            return
        }

        setState(.loading(resourceId))
        let request = MetaDisposable()
        localVoiceTranscriptionRequests[id] = request
        request.set((locallyTranscribeVoiceMessage(account: context.account, message: message, file: file, localOnly: mode.customChatContents?.kind.isAIAssistant == true)
        |> deliverOnMainQueue).start(next: { [weak self, weak request] update in
            guard let self, let request, self.localVoiceTranscriptionRequests[id] === request else { return }
            self.mutateState { state in
                switch update {
                case let .preview(transcript):
                    guard fallback == nil else { return }
                    state.localVoiceTranscriptions[id] = .running(transcript)
                case let .complete(transcript):
                    state.localVoiceTranscriptions[id] = .revealed(transcript)
                case .failed:
                    state.localVoiceTranscriptions[id] = failed
                }
            }
        }, completed: { [weak self, weak request] in
            guard let self, let request, self.localVoiceTranscriptionRequests[id] === request else { return }
            self.localVoiceTranscriptionRequests.removeValue(forKey: id)?.dispose()
            self.mutateState { state in
                switch state.localVoiceTranscriptions[id] {
                case .loading, .running:
                    state.localVoiceTranscriptions[id] = failed
                default:
                    break
                }
            }
        }))
    }
}
