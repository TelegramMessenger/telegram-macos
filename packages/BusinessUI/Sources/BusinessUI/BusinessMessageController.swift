import InputDataUI
import TelegramContext
import TGUIKit

public func BusinessMessageController(context: any AccountContextProtocol, type: BusinessMessageType) -> ViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let (libraries, images) = BusinessMessageLoomLibrary.make(context: context, type: type)
    return LoomScreens.make(
        .bundled(id: "business.message", bundle: .module),
        environment: environment,
        account: context,
        title: type.title,
        state: ["kind": .string(type.rawValue)],
        libraries: libraries,
        images: images,
        meta: ["analytics": .string(type.analytics.rawValue)]
    )
}
