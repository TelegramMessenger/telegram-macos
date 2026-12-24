import Foundation; import PlatformServices
import TelegramCore
import Postbox
import TelegramContext
import TelegramTheme
import TelegramUtils
import InlineStickerLayer
import InputDataUI
import LoomCore
import LoomUI

final class BotProfileWidgetTitleBar {
    private let avatars: any LoomPeerAvatarSource
    private let screen: LoomScreenController
    let slot: LoomDocumentModalView.HostedControl

    init?(context: any AccountContextProtocol, navigation: LoomView, openChat: @escaping () -> Void) {
        avatars = LoomPeerAvatars.make(account: context.account, fallback: nil, placeholderFont: { _ in .avatar(12) })
        guard let screen = LoomScreens.controller("peer.info.pill", context: context, native: ["images": avatars], onResult: { _ in openChat() }) as? LoomScreenController else { return nil }
        self.screen = screen
        screen.isEmbeddedPage = true
        screen.scrollElasticity = .none
        screen.pageExternalScroll = { _ in true }
        slot = LoomDocumentModalView.HostedControl(view: screen.view)
        (screen.view as? LoomHostView)?.isEventLess = true
        screen.loomView?.allowsHitTest = { [weak screen] point in
            guard let view = screen?.loomView, let pill = view.element(id: "pill") else { return false }
            return view.rect(of: pill).contains(point)
        }
        screen.loomView?.onHostLayout = { [weak screen, weak navigation] in
            screen?.set("backEdge", navigation?.frame(ofElement: "navigation.back").map { .double($0.maxX) } ?? .null)
            screen?.set("actionsEdge", navigation?.actionsLeadingEdge.map { .double($0) } ?? .null)
        }
    }

    func update(peerView: PeerView, addressStatus: String?, context: any AccountContextProtocol) {
        guard let peer = peerViewMainPeer(peerView) else { return }
        avatars.update([peer])
        let badge = PremiumStatusControl.controlSize(peer, false, left: false)
        let result = stringStatus(for: peerView, context: context)
        screen.handle("widget", [.string(String(peer.id.toInt64())), .string(result.title), .string(result.status),
            addressStatus.map(Value.string) ?? .null, badge.map { .list([.double($0.width), .double($0.height)]) } ?? .null])
    }
}
