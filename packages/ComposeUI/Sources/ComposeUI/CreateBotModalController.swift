import Postbox
import TGUIKit
import TelegramContext
import InputDataUI

public func CreateBotModalController(context: any AccountContextProtocol, managerUsername: String, botUsername: String, botTitle: String?, openAutomatically: Bool = true, viaDeeplink: Bool = false, completion: @escaping (PeerId?) -> Void = { _ in }) -> ModalViewController? {
    guard let provider = context as? LoomUIContextProviding else { return nil }
    let (libraries, images) = CreateBotLoomLibrary.make(context: context, managerUsername: managerUsername, viaDeeplink: viaDeeplink, fallback: provider.loomImages)
    let environment = InputDataUIHooks.shared.hostingInputSuffixText(provider.loomUI, "bot_username")
    return LoomScreens.make(
        .bundled(id: "compose.createbot", bundle: .module),
        environment: environment,
        account: context,
        state: [
            "managerUsername": .string(managerUsername),
            "botName": .string(botTitle ?? ""),
            "botUsername": .string(botUsername),
            "openAutomatically": .bool(openAutomatically),
        ],
        libraries: libraries,
        images: images,
        onResult: { completion($0.asString.flatMap(Int64.init).map { PeerId($0) }) }
    ) as? ModalViewController
}
