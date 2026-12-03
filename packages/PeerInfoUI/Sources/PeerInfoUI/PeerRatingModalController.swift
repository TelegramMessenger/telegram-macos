import Cocoa
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme

private final class PeerRatingLoomModal: LoomModalController {
    private let ratingState: (NSColor) -> Value

    init(screen: LoomScreenController, interactions: ModalInteractions?, size: NSSize, ratingState: @escaping (NSColor) -> Value) {
        self.ratingState = ratingState
        super.init(screen, modalInteractions: interactions, size: size)
    }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        screen.set("rating", ratingState(theme.colors.underSelectedColor))
        super.updateLocalizationAndTheme(theme: theme)
    }
}

public func PeerRatingModalController(context: any AccountContextProtocol, peer: Peer, rating: TelegramStarRating, pendingRating: TelegramStarPendingRating?) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let badgeText = LoomHostText(limit: 1, keepsTextForRegistration: true)
    let badgeArt = PeerRatingBadgeArt()
    let peer = EnginePeer(peer)
    let own = context.peerId == peer.id
    let ratingState: (NSColor) -> Value = { ink in
        PeerRatingLoomLibrary.state(peer: peer, own: own, rating: rating, pendingRating: pendingRating,
                                    badgeInk: ink, badgeText: badgeText, badgeArt: badgeArt)
    }
    return LoomScreens.make(.bundled(id: "peerinfo.rating", bundle: .module), environment: environment, account: context,
                            state: ["rating": ratingState(theme.colors.underSelectedColor)],
                            layers: badgeArt.makeLayer, images: PeerRatingLoomLibrary.makeImages(), hostTextRegistry: badgeText,
                            modal: { screen, interactions, size in
                                PeerRatingLoomModal(screen: screen, interactions: interactions, size: size, ratingState: ratingState)
                            }) as? ModalViewController
}
