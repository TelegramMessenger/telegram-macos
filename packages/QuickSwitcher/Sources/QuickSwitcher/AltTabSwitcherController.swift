import Cocoa
import TGUIKit
import Postbox
import TelegramContext
import InputDataUI
import LoomCore

public func AltTabSwitcherController(context: any AccountContextProtocol, data: AltTabSwitcherData) -> (controller: ModalViewController, switcher: AltTabSwitcher)? {
    guard !data.isEmpty, let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let switcher = AltTabSwitcher()
    guard let controller = makeAltTabSwitcherScreen(context: context, environment: environment, peers: data.peers, switcher: switcher) else { return nil }
    return (controller, switcher)
}

func makeAltTabSwitcherScreen(context: any AccountContextProtocol, environment: LoomUIEnvironment, peers: [Peer], switcher: AltTabSwitcher) -> ModalViewController? {
    let session = AltTabSwitcherLoomLibrary.make(context: context, peers: peers, switcher: switcher)
    let size = AltTabSwitcherLoomLibrary.size(peers.count)
    let controller = LoomScreens.make(
        .bundled(id: "chat.switcher", bundle: .module),
        environment: environment,
        account: context,
        libraries: session.libraries,
        images: session.images,
        meta: ["width": .double(Double(size.width)), "height": .double(Double(size.height))]
    ) as? ModalViewController
    switcher.controller = controller
    return controller
}
