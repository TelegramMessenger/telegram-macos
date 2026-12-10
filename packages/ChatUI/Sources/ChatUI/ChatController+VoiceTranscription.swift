import TelegramCore
import Postbox
import SwiftSignalKit
import ChatHistoryModel

extension ChatController {
    @available(macOS 10.15, *)
    func transcribeVoiceMessageLocally(_ message: Message, file: TelegramMediaFile) {
        let id = message.id
        let resourceId = file.resource.id.stringRepresentation
        let current = uiState.with { $0.localVoiceTranscriptions[id] }
        func setState(_ transcription: LocalVoiceTranscriptionState) {
            updateState { state in
                var state = state
                state.localVoiceTranscriptions[id] = transcription
                return state
            }
        }

        if let current, current.resourceId == resourceId {
            switch current {
            case .loading, .running:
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
        if let transcript = LocalVoiceTranscript.stored(in: message, resourceId: resourceId) {
            setState(.revealed(transcript))
            return
        }

        setState(.loading(resourceId))
        let request = MetaDisposable()
        localVoiceTranscriptionRequests[id] = request
        request.set((locallyTranscribeVoiceMessage(account: context.account, message: message, file: file, localOnly: mode.customChatContents?.kind.isAIAssistant == true)
        |> deliverOnMainQueue).start(next: { [weak self, weak request] update in
            guard let self, let request, self.localVoiceTranscriptionRequests[id] === request else { return }
            self.updateState { state in
                var state = state
                switch update {
                case let .preview(transcript):
                    state.localVoiceTranscriptions[id] = .running(transcript)
                case let .complete(transcript):
                    state.localVoiceTranscriptions[id] = .revealed(transcript)
                case .failed:
                    state.localVoiceTranscriptions[id] = .failed(resourceId)
                }
                return state
            }
        }, completed: { [weak self, weak request] in
            guard let self, let request, self.localVoiceTranscriptionRequests[id] === request else { return }
            self.localVoiceTranscriptionRequests.removeValue(forKey: id)?.dispose()
            self.updateState { state in
                switch state.localVoiceTranscriptions[id] {
                case .loading, .running:
                    var state = state
                    state.localVoiceTranscriptions[id] = .failed(resourceId)
                    return state
                default:
                    return state
                }
            }
        }))
    }
}
