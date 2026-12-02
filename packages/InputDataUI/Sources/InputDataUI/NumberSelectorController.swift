import TGUIKit
import TelegramContext
import LoomCore

public func NumberSelectorController(context: any AccountContextProtocol, base: Int?, title: String, placeholder: String, okTitle: String, updated: @escaping (Int?) -> Void) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    return LoomScreens.make(
        .bundled(id: "input.number", bundle: .module),
        environment: environment,
        account: context,
        title: title,
        buttonTitle: okTitle,
        state: ["placeholder": .string(placeholder), "base": base.map(Value.int) ?? .null],
        onResult: { updated($0.asInt) }
    ) as? ModalViewController
}
