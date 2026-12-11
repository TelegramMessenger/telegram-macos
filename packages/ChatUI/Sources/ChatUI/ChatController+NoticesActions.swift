import TGUIKit
import InputDataUI

extension ChatController {
    func installNoticesActions() {
        let context = self.context
        let chatInteraction = self.chatInteraction
        chatInteraction.removeAd = { [weak self] opaqueId in
            self?.adMessages?.remove(opaqueId: opaqueId)
        }

        chatInteraction.dismissPeerStatusOptions = { [weak self] in
            if let strongSelf = self {
                let peerId = strongSelf.chatInteraction.peerId
                _ = context.engine.peers.dismissPeerStatusOptions(peerId: peerId).start()
            }
        }

        chatInteraction.markAdAction = { [weak self] opaqueId, media in
            self?.adMessages?.markAction(opaqueId: opaqueId, media: media)
        }

        chatInteraction.freezeAccountAlert = {
            LoomScreens.open("passkeys.frozenaccount", context: context, presentation: .modal)
        }

        chatInteraction.markAdAsSeen = { [weak self] opaqueId in
            self?.adMessages?.markAsSeen(opaqueId: opaqueId)
        }

        chatInteraction.showToaster = { [weak self] text in
            self?.genericView.showToaster(text: text, timeout: 3.0, animated: true)
        }

        chatInteraction.showRestrictionToast = { [weak self] text in
            guard let self else { return }
            showModalText(for: self.context.window, text: text)
        }

        chatInteraction.removeToaster = { [weak self] in
            self?.genericView.removeToaster(animated: true)
        }
    }
}
