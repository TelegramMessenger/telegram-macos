import AppWiring
import PollResultsUI
import ChatUI

func installPollResultsUIHooks() {
    var hooks = pollResultsHooks()
    hooks.agentRewrite = { account, peerId, text in return agentTextTransform(peerId, .beforePollSend, text, account: account) }
    hooks.agentGlow = { host, rect, radius in
        let glow = ChatAgentGlow(host: host, rect: rect, cornerRadius: radius, environment: telegramLoomUI)
        return { glow?.finish() }
    }
    PollResultsHooks.install(hooks)
}
