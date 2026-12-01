import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import PollResultsUI
import ChatUI
import LocalAgent

func installPollResultsUIHooks() {
    var hooks = PollResultsHooks(
        openPeerInfo: { context, peerId in
        guard let context = context as? AccountContext else {
            return
        }
        PeerInfoController.push(navigation: context.bindings.rootNavigation(), context: context, peerId: peerId) },
        makeStickersPicker: { context, peerId, interaction, invokeSticker in
            guard let context = context as? AccountContext, let chatInteraction = interaction as? ChatInteraction else {
                return ViewController()
            }
            let stickersController = NStickersViewController(context)
            stickersController.mode = .intro
            let stickerInteractions = EntertainmentInteractions(.stickers, peerId: peerId)
            stickerInteractions.sendSticker = { [weak stickersController] file, _, _, _ in
                invokeSticker(file)
                stickersController?.closePopover()
            }
            stickersController.update(with: stickerInteractions, chatInteraction: chatInteraction)
            return stickersController
        },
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
    PollResultsHooks.install(hooks)
}

