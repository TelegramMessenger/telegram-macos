import Colors
import ChatCore
import ChatHistoryModel
import TelegramCore
import TelegramTheme

extension ChatMediaVoiceLayoutParameters.TranscribeData {
    struct LocalState {
        let state: ChatMediaVoiceLayoutParameters.TranscribeState
        let transcript: LocalVoiceTranscript?
        let pending: Bool
    }

    static func localState(_ message: EngineMessage, entry: ChatHistoryEntry) -> LocalState {
        switch entry.additionalData.localVoiceTranscription {
        case let .loading(resourceId):
            let text = LocalVoiceTranscript.finishedCloud(in: message._asMessage(), resourceId: resourceId)
            return .init(state: .state(text == nil ? .loading : .revealed(true)), transcript: text, pending: true)
        case let .running(current):
            return .init(state: .state(.revealed(true)), transcript: current, pending: true)
        case let .revealed(current), let .preview(current):
            return .init(state: .state(.revealed(true)), transcript: current, pending: false)
        case let .collapsed(current):
            let match = entry.additionalData.highlightFoundText != nil
            return .init(state: .state(match ? .revealed(true) : .collapsed(true)), transcript: match ? current : nil, pending: false)
        case .failed:
            return .init(state: .state(.revealed(false)), transcript: nil, pending: false)
        case nil:
            guard let file = LocalVoiceTranscript.voiceFile(in: message._asMessage()),
                  let text = LocalVoiceTranscript.stored(in: message._asMessage(), resourceId: file.resource.id.stringRepresentation)
                    ?? LocalVoiceTranscript.finishedCloud(in: message._asMessage(), resourceId: file.resource.id.stringRepresentation) else {
                return .init(state: .possible, transcript: nil, pending: false)
            }
            return .init(state: .state(file.isVoice ? .revealed(true) : .collapsed(true)), transcript: file.isVoice ? text : nil, pending: false)
        }
    }

    static func local(_ message: EngineMessage, entry: ChatHistoryEntry, interaction: ChatInteraction, theme: TelegramPresentationTheme,
                      grayText: PlatformColor, incoming: Bool, bubbled: Bool) -> ChatMediaVoiceLayoutParameters.TranscribeData {
        let query = entry.additionalData.highlightFoundText?.query
        let local = localState(message, entry: entry)
        let state = local.state
        let transcript = local.transcript
        let preview: Bool
        switch entry.additionalData.localVoiceTranscription {
        case .preview: preview = true
        case nil: preview = query == nil
        default: preview = false
        }
        let background = (incoming || !bubbled ? theme.colors.accent : theme.chat.bubble(false, true).grayText).withAlphaComponent(0.1)
        let failed: Bool
        if case .state(.revealed(false)) = state { failed = true } else { failed = false }
        let color = failed ? grayText : theme.chat.bubble(incoming, bubbled).text
        let translation = entry.additionalData.transcribeTranslate.flatMap { $0.isEmpty ? nil : $0 }
        let visible = failed ? L.chat.voiceTransribeError : transcript.map { translation ?? $0.text }
        let text = visible.map {
            ChatCompactAttachmentItem.transcript($0, color: color, message: message._asMessage(), interaction: interaction, presentation: theme,
                                                 incoming: incoming, bubbled: bubbled, query: query)
        }
        return .init(state: state, transcript: text, isPending: local.pending, isTranslateLoading: entry.additionalData.transcribeTranslateLoading,
                     fontColor: color, backgroundColor: background, timedWords: translation == nil ? transcript?.words ?? [] : [], preview: preview)
    }
}
