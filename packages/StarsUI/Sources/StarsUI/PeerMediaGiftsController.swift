import Cocoa
import InputDataUI
import LoomCore
import Postbox
import TelegramContext
import TelegramCore
import TGUIKit

public class PeerMediaGiftsExternalArguments {
    public let setAlbum: (Int32) -> Void
    public let setProfileColors: (NSColor?, NSColor?) -> Void
    public let menuItems: () -> [ContextMenuItem]

    public init(setAlbum: @escaping (Int32) -> Void, setProfileColors: @escaping (NSColor?, NSColor?) -> Void = { _, _ in }, menuItems: @escaping () -> [ContextMenuItem] = { [] }) {
        self.setAlbum = setAlbum
        self.setProfileColors = setProfileColors
        self.menuItems = menuItems
    }
}

public func PeerMediaGiftsController(context: any AccountContextProtocol, peerId: PeerId, starGiftsProfile: ProfileGiftsContext? = nil, isEmbeddedInProfile: Bool = false, externalArguments: ((PeerMediaGiftsExternalArguments) -> Void)? = nil) -> ViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let made = PeerMediaGiftsLoomLibrary.make(context: context, peerId: peerId, starGiftsProfile: starGiftsProfile, isEmbeddedInProfile: isEmbeddedInProfile)
    externalArguments?(made.external)
    guard let screen = LoomScreens.make(.bundled(id: "stars.peer_gifts", bundle: .module), environment: environment, account: context, libraries: made.libraries, layers: made.layers, images: made.images, hostTextRegistry: made.hostTextRegistry) as? LoomScreenController else {
        return nil
    }
    screen.isEmbeddedPage = true
    screen.scrollElasticity = .none
    return screen
}
