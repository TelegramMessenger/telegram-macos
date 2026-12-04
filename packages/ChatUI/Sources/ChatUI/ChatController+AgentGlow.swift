import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import MessageUtils
import TelegramContext

extension ChatController {
    func beginAgentSend(resend: @escaping () -> Void) -> Bool {
        guard !agentSendBypass else {
            return false
        }
        if let pending = agentSend {
            agentSend = nil
            pending.disposable.dispose()
            pending.glow?.finish()
            return false
        }
        let presentation = chatInteraction.presentation
        let input = presentation.effectiveInput
        let editingId = presentation.interfaceState.editState?.message.id
        guard mode.customChatContents == nil, presentation.state == .normal, presentation.abilityToSend, !nextTransaction.isExutable, !chatInteraction.isPreparingForwardSend, chatInteraction.richTextDraft == nil, !input.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let marked = ChatAgentMarkup.encode(input), let hook = ChatAgentHooks.shared.transform, let signal = hook(chatInteraction.peerId, editingId == nil ? .send : .edit, marked) else {
            return false
        }
        let original = input.inputText
        agentSendToken += 1
        let token = agentSendToken
        let disposable = MetaDisposable()
        let glow = makeAgentGlow()
        glow?.show()
        agentSend = (token, disposable, glow)
        disposable.set((signal |> take(1) |> deliverOnMainQueue).start(next: { [weak self] text in
            guard let self, let pending = self.agentSend, pending.token == token else {
                return
            }
            self.agentSend = nil
            pending.glow?.finish()
            guard self.chatInteraction.presentation.effectiveInput.inputText == original, self.chatInteraction.presentation.interfaceState.editState?.message.id == editingId else {
                return
            }
            if text != marked, let updated = ChatAgentMarkup.decode(text, original: input) {
                self.chatInteraction.update({ $0.updatedInterfaceState({ $0.withUpdatedInputState(updated) }) })
                if editingId == nil {
                    self.agentGlowText = (updated.inputText.trimmingCharacters(in: .whitespacesAndNewlines), CACurrentMediaTime() + 4)
                }
            }
            self.agentSendBypass = true
            resend()
            self.agentSendBypass = false
        }))
        return true
    }

    func isOwnAgentMessage(_ message: Message) -> Bool {
        if message.id.peerId == context.peerId {
            return !message.effectivelyIncoming(context.peerId)
        }
        return !message.flags.contains(.Incoming)
    }

    func makeAgentGlow() -> ChatAgentGlow? {
        let input = genericView.inputView
        guard let host = input.layer, input.window != nil else {
            return nil
        }
        let target: NSView
        if let ghost = input.textGhost, !ghost.isHidden, ghost.frame.width > 0, ghost.window != nil {
            target = ghost
        } else {
            target = input.textFieldContainer
        }
        let rect = input.convert(target.bounds, from: target)
        guard rect.width > 0, rect.height > 0 else {
            return nil
        }
        let radius = (target as? LiquidGlassView)?.cornerRadius ?? min(18, rect.height / 2)
        return ChatAgentGlow(host: host, rect: rect, cornerRadius: radius)
    }

}
