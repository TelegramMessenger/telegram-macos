import Cocoa
import InputDataUI
import LoomCore
import TGUIKit
import TelegramContext
import TelegramTheme

public func InviteLinkQrController(context: any AccountContextProtocol, link: String, isChannel: Bool) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let qr = InviteLinkQrLoomLibrary.make(context: context, link: link)
    return LoomScreens.make(
        .bundled(id: "invite.qr", bundle: .module),
        environment: environment,
        account: context,
        state: ["isChannel": .bool(isChannel)],
        libraries: qr.libraries,
        images: qr.images,
        onResult: qr.onResult
    ) as? ModalViewController
}
