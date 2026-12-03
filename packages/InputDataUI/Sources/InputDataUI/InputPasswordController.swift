import SwiftSignalKit
import TelegramContext
import LoomCore

public enum InputPasswordValueError {
    case generic
    case wrong
    case custom(String)
}

public func InputPasswordController(context: any AccountContextProtocol, title: String, desc: String, checker: @escaping (String) -> Signal<Never, InputPasswordValueError>) -> LoomModalController? {
    guard let modal = LoomScreens.controller(
        "input.password",
        context: context,
        state: ["description": .string(desc)],
        native: ["checker": checker]
    ) as? LoomModalController else { return nil }
    modal.screen.titleText = title
    InputPasswordLoomLibrary.clearOnDisappear(modal.screen)
    return modal
}

public func pushInputPasswordController(in modal: LoomModalController, context: any AccountContextProtocol, title: String, desc: String, checker: @escaping (String) -> Signal<Never, InputPasswordValueError>) {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI,
          let screen = LoomScreens.make(.bundled(id: "input.password", bundle: .module), environment: environment, account: context, title: title, state: ["description": .string(desc)], libraries: InputPasswordLoomLibrary.make(context: context, checker: checker), meta: ["presentation": .string("push")]) as? LoomScreenController else { return }
    InputPasswordLoomLibrary.push(screen, in: modal)
}
