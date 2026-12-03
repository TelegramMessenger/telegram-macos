import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import PollResultsUI
import LocationUI
import ChatUI
import LocalAgent
import ChatHistoryModel

func installPollResultsUIHooks() {
    var hooks = PollResultsHooks(
        generateMedia: { container, account, isSecretRelated in
            return Sender.generateMedia(for: container, account: account, isSecretRelated: isSecretRelated)
        }
    )
    hooks.agentRewrite = { peerId, text in
        return agentTextTransform(peerId, .beforePollSend, text)
    }
    hooks.agentGlow = { host, rect, radius in
        let glow = ChatAgentGlow(host: host, rect: rect, cornerRadius: radius)
        glow.show()
        return {
            glow.finish()
        }
    }
    hooks.makeLocationPickerModal = { interaction, selectCallback in
        guard let locationInteraction = interaction as? any LocationChatInteraction else { return nil }
        return LocationModalController(locationInteraction, destination: .select, selectCallback: selectCallback)
    }
    PollResultsHooks.install(hooks)
}

