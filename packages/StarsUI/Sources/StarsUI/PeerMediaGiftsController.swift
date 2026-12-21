import CoreGraphics
import InputDataUI
import Postbox
import TelegramContext
import TelegramCore
import LoomAppKit

public class PeerMediaGiftsExternalArguments {
    public let setAlbum: (Int32) -> Void
    public let setProfileColors: (CGColor?, CGColor?) -> Void
    public let menuItems: () -> [ContextMenuItem]

    public init(setAlbum: @escaping (Int32) -> Void, setProfileColors: @escaping (CGColor?, CGColor?) -> Void = { _, _ in }, menuItems: @escaping () -> [ContextMenuItem] = { [] }) {
        self.setAlbum = setAlbum
        self.setProfileColors = setProfileColors
        self.menuItems = menuItems
    }
}

public func PeerMediaGiftsController(context: any AccountContextProtocol, peerId: PeerId, starGiftsProfile: ProfileGiftsContext? = nil, isEmbeddedInProfile: Bool = false, externalArguments: ((PeerMediaGiftsExternalArguments) -> Void)? = nil) -> LoomScreenHost? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let made = GiftAlbumAssets(context: context, peerId: peerId, profile: starGiftsProfile, embedded: isEmbeddedInProfile)
    externalArguments?(made.external)
    guard let screen = LoomScreens.make(.bundled(id: "stars.peer_gifts", bundle: .module), environment: environment, account: context,
                                        state: ["peerId": .string(String(peerId.toInt64()))], layers: made.giftCards.layers, images: made.giftCards.images) as? LoomScreenController else { return nil }
    _ = screen.hostObject("giftAlbums") { made }
    screen.isEmbeddedPage = true
    screen.scrollElasticity = .none
    return screen
}
