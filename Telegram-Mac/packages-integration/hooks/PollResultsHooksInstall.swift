import PollResultsUI
import FeatureScreensUI
import ChatUI
import LocalAgent
import ChatHistoryModel

func installPollResultsUIHooks() {
    var hooks = PollResultsHooks(
        generateMedia: { container, account, isSecretRelated in
            return Sender.generateMedia(for: container, account: account, isSecretRelated: isSecretRelated)
        }
    )
    hooks.pollComposer = { context, input in
        guard let context = context as? AccountContext else { return nil }
        return context.loomAppData.pollComposer(peerId: input.peerId, preset: input.preset, attachments: input.attachments,
            prepared: input.prepared, start: input.start, progress: input.progress, uploaded: input.uploaded,
            remove: input.remove, rewrite: input.rewrite, cancelRewrite: input.cancelRewrite, send: input.send, addOption: input.addOption)
    }
    hooks.agentRewrite = { account, peerId, text in return agentTextTransform(peerId, .beforePollSend, text, account: account) }
    hooks.agentGlow = { host, rect, radius in
        let glow = ChatAgentGlow(layer: host, rect: rect, cornerRadius: radius, environment: telegramLoomUI)
        return { glow?.finish() }
    }
    hooks.makeEmojiPicker = { context, onCustomEmoji, onEmoji in
        AppEmojiPicker(context, ignorePremium: true, analyticsScreen: .appEmojiPicker, sendEmoji: { string, _ in
            onEmoji(string)
        }, sendAnimatedEmoji: { sticker, _, _, _, _ in
            onCustomEmoji(sticker.file._parse())
        })?.controller
    }
    PollResultsHooks.install(hooks)
}
