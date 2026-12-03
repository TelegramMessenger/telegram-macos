import TGUIKit
import TelegramCore
import TelegramContext
import InputDataUI
import LoomCore

public enum StarGift_Builder_Section : Int {
    case models = 0
    case backdrops = 1
    case symbols = 2
}

public func StarGift_ModelBuilderController(context: (any AccountContextProtocol), gift: StarGift, giftId: Int64, defaultMode: StarGift_Builder_Section = .models, onlyCraftedModels: Bool = false) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let bindings = StarGift_ModelBuilderLoomLibrary.make(context: context, gift: gift, giftId: giftId, defaultMode: defaultMode, onlyCraftedModels: onlyCraftedModels)
    return LoomScreens.make(
        .bundled(id: "stars.gift_model_builder", bundle: .module),
        environment: environment,
        account: context,
        libraries: bindings.libraries,
        layers: bindings.layers,
        images: bindings.images
    ) as? ModalViewController
}
