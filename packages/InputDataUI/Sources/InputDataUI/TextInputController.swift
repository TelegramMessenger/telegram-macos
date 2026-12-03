import Cocoa
import TGUIKit
import TelegramContext
import Localization
import LoomCore

public func TextInputController(context: any AccountContextProtocol, title: String, placeholder: String, initialText: String = "", okTitle: String = translate(key: "Modal.OK", []), limit: Int32 = 255, callback: @escaping (String) -> Void) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    return LoomScreens.make(.bundled(id: "input.text", bundle: .module), environment: environment, account: context, title: title, buttonTitle: okTitle, state: ["text": .string(initialText), "placeholder": .string(placeholder), "limit": .int(Int(limit))], onResult: { callback($0.asString ?? "") }) as? ModalViewController
}
