import Foundation
import InputDataUI
import SwiftSignalKit
import TelegramContext
import TelegramCore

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
        guard mode.customChatContents == nil, presentation.state == .normal, presentation.abilityToSend, nextTransaction.with({ $0 == nil }), !chatInteraction.isPreparingForwardSend, chatInteraction.richTextDraft == nil, !input.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let marked = ChatAgentMarkup.encode(input), let hook = ChatAgentHooks.transformInAccount, let signal = hook(context.peerId.toInt64(), chatInteraction.peerId, editingId == nil ? .send : .edit, marked) else {
            return false
        }
        let original = input.inputText
        agentSendToken += 1
        let token = agentSendToken
        let disposable = MetaDisposable()
        let glow = makeAgentGlow()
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
                    self.agentGlowText = (updated.inputText.trimmingCharacters(in: .whitespacesAndNewlines), ProcessInfo.processInfo.systemUptime + 4)
                }
            }
            self.agentSendBypass = true
            resend()
            self.agentSendBypass = false
        }))
        return true
    }

    func isOwnAgentMessage(_ message: EngineMessage) -> Bool {
        if message.id.peerId == context.peerId {
            return !message.effectivelyIncoming(context.peerId)
        }
        return !message.flags.contains(.Incoming)
    }

    func makeAgentGlow() -> ChatAgentGlow? {
        let input = genericView.inputView
        guard input.view.window != nil, let environment = (context as? LoomUIContextProviding)?.loomUI else {
            return nil
        }
        let (rect, radius) = input.textFieldShape
        guard rect.width > 0, rect.height > 0 else { return nil }
        return ChatAgentGlow(host: input.view, rect: rect, cornerRadius: radius, environment: environment)
    }

}
