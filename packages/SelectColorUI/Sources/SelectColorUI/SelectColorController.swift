import TGUIKit
import TelegramCore
import Postbox
import TelegramContext
import InputDataUI
import LoomCore

public final class SelectColorCallback {
    public var getState: (() -> (PeerColor?, Int64?))? = nil
    public var validate: (() -> Void)? = nil
    public init() {}
}

public enum SelectColorControllerDestination {
    case all
    case profile
    case name
}

public class SelectColorControllerCollectData {
    var connector: (() -> SelectColorState)?
    var _buyAndApply: ((StarGift.UniqueGift) -> Void)?

    func getData() -> SelectColorState? {
        return connector?()
    }
    func buyAndApply(_ gift: StarGift.UniqueGift) {
        _buyAndApply?(gift)
    }
}

public func SelectColorController(context: any AccountContextProtocol, peer: Peer, callback: SelectColorCallback? = nil, destination: SelectColorControllerDestination = .profile, dataCollector: SelectColorControllerCollectData? = nil) -> ViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let screen = SelectColorLoomLibrary.make(context: context, environment: environment, peer: peer, callback: callback, destination: destination, dataCollector: dataCollector)
    return LoomScreens.make(
        .bundled(id: "settings.selectcolor", bundle: .module),
        environment: screen.environment,
        account: context,
        libraries: screen.libraries,
        media: screen.media,
        mediaMeasure: screen.mediaMeasure,
        layers: screen.layers,
        images: screen.images,
        hostTextRegistry: screen.hostTextRegistry,
        meta: screen.meta
    )
}
