import TGUIKit
import Postbox
import Localization
import TelegramContext
import InputDataUI
import LoomCore

public func Affiliate_PeerController(context: any AccountContextProtocol, peerId: PeerId, onlyDemo: Bool = false) -> ViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let config = AffiliateLoomLibrary.make(context: context, peerId: peerId, onlyDemo: onlyDemo)
    return LoomScreens.make(
        .bundled(id: "affiliate.programs", bundle: .module),
        environment: environment,
        account: context,
        title: onlyDemo ? L.affiliatePrograms.existingPrograms : nil,
        state: ["onlyDemo": .bool(onlyDemo)],
        libraries: config.libraries,
        media: AffiliateLoomLibrary.media,
        images: config.images,
        meta: onlyDemo ? ["analytics": .string("affiliate.programs.existing")] : [:]
    )
}
