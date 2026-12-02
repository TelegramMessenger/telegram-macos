import InputDataUI
import LoomCore
import Postbox
import ShortPeerRow
import TGUIKit
import TelegramContext
import TelegramCore

public func BoostReassignController(context: any AccountContextProtocol, peer: Peer, boosts: [MyBoostStatus.Boost]) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let screen = BoostReassignLoomLibrary.make(context: context, peer: peer, boosts: boosts)
    return makeBoostReassignModal(context: context, environment: environment, libraries: screen.libraries, images: screen.images)
}

func makeBoostReassignModal(id: String = "boost.reassign", context: any AccountContextProtocol, environment: LoomUIEnvironment, state: [String: Value] = [:], libraries: LoomLibraries, images: LoomPeerAvatars) -> ModalViewController? {
    LoomScreens.make(.bundled(id: id, bundle: .module), environment: environment, account: context,
                     state: state, libraries: libraries, images: images) as? ModalViewController
}
