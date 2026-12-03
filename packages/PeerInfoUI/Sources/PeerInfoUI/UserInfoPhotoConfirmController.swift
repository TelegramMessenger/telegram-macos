import Foundation
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import InputDataUI
import Localization

func UserInfoPhotoConfirmController(context: any AccountContextProtocol, peerId: PeerId, thumb: Signal<URL, NoError>, type: UserInfoArgumentsSetPhotoType, confirm apply: @escaping () -> Void) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    return LoomScreens.make(
        .bundled(id: "peerinfo.photoconfirm", bundle: .module),
        environment: environment,
        account: context,
        title: type == .set ? L.userInfo.setPhotoTitle : L.userInfo.suggestTitle,
        buttonTitle: type == .set ? L.userInfo.setPhotoConfirmOK : L.userInfo.suggestConfirmOK,
        state: ["setPhoto": .bool(type == .set)],
        libraries: PeerInfoPhotoLoomLibrary.make(context: context, peerId: peerId, thumbnail: thumb),
        onResult: { _ in apply() }
    ) as? ModalViewController
}
