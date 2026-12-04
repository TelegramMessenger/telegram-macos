import Cocoa
import TGUIKit
import TelegramContext
import InputDataUI
import LoomCore

public func StoryLinkPickerController(context: any AccountContextProtocol, existing: EditImageCanvasLink?, completion: @escaping (EditImageCanvasLink) -> Void) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let screen = StoryLinkLoomLibrary.make(context: context, existing: existing, completion: completion)
    return LoomScreens.make(.bundled(id: "media.story_link", bundle: .module), environment: environment, account: context, state: ["address": .string(existing?.url ?? ""), "label": .string(existing?.title ?? "")], libraries: screen.libraries, images: screen.images) as? ModalViewController
}
