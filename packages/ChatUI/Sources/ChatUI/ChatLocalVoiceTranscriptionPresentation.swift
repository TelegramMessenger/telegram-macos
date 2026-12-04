import Cocoa
import ChatHistoryModel
import InputTextView
import Localization
import MessageUtils
import Postbox
import TelegramTheme
import TGUIKit

extension ChatMediaVoiceLayoutParameters.TranscribeData {
    static func local(_ message: Message, entry: ChatHistoryEntry, interaction: ChatInteraction, theme: TelegramPresentationTheme,
                      grayText: NSColor, incoming: Bool, bubbled: Bool) -> ChatMediaVoiceLayoutParameters.TranscribeData {
        let state: ChatMediaVoiceLayoutParameters.TranscribeState
        let transcript: LocalVoiceTranscript?
        let pending: Bool
        switch entry.additionalData.localVoiceTranscription {
        case .loading:
            state = .state(.loading)
            transcript = nil
            pending = true
        case let .running(current):
            state = .state(.revealed(true))
            transcript = current
            pending = true
        case let .revealed(current):
            state = .state(.revealed(true))
            transcript = current
            pending = false
        case .collapsed:
            state = .state(.collapsed(true))
            transcript = nil
            pending = false
        case .failed:
            state = .state(.revealed(false))
            transcript = nil
            pending = false
        case nil:
            let resourceId = LocalVoiceTranscript.voiceFile(in: message)?.resource.id.stringRepresentation
            let stored = resourceId.map { LocalVoiceTranscript.hasStored(in: message, resourceId: $0) } == true
            state = stored ? .state(.collapsed(true)) : .possible
            transcript = nil
            pending = false
        }

        let background = (incoming || !bubbled ? theme.colors.accent : theme.chat.grayText(false, true)).withAlphaComponent(0.1)
        let failed: Bool
        if case .state(.revealed(false)) = state { failed = true } else { failed = false }
        let color = failed ? grayText : theme.chat.textColor(incoming, bubbled)
        let visible = failed ? L.chat.voiceTransribeError : transcript?.text
        let text = visible.map { value in
            let caption: NSAttributedString = .initialize(string: value, color: color, font: .normal(theme.fontSize))
            let mayItems = !message.isCopyProtected(cachedData: interaction.presentation.cachedData)
            return FoldingTextLayout.make(caption, context: interaction.interactionContext, revealed: Set(), takeLayout: { [weak interaction] attributed in
                let layout = TextViewLayout(attributed, alignment: .left, selectText: theme.chat.selectText(incoming, bubbled), strokeLinks: theme.chat.strokeLinks(incoming, bubbled), alwaysStaticItems: true, disableTooltips: false, mayItems: mayItems)
                if let interaction { restrictCopying(layout.interactions, message: message, layout: layout, chatInteraction: interaction) }
                return layout
            })
        }
        return .init(state: state, text: text, isPending: pending, fontColor: color, backgroundColor: background, timedWords: transcript?.words ?? [])
    }
}
