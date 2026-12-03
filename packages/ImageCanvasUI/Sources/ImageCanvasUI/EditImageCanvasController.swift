import Cocoa
import InputDataUI
import LoomCore
import TelegramContext
import TelegramTheme
import TGUIKit

public func EditImageCanvasController(
    image: CGImage,
    actions: [EditImageDrawTouch],
    entities: [EditImageCanvasEntity] = [],
    context: (any AccountContextProtocol)? = nil,
    updatedImage: @escaping ([EditImageDrawTouch], [EditImageCanvasEntity]) -> Void,
    closeHandler: @escaping () -> Void,
    alone: Bool = false,
    options: EditImageCanvasOptions = EditImageCanvasOptions()
) -> ModalViewController? {
    guard let base = InputDataUIHooks.shared.loomEnvironment(TelegramThemeHooks.shared.darkAppearance()) else { return nil }
    var resolvedOptions = options
    resolvedOptions.alone = resolvedOptions.alone || alone
    resolvedOptions.embeddedInStory = false
    let screen = EditImageCanvasLoomLibrary.make(
        image: image,
        actions: actions,
        entities: entities,
        context: context,
        updatedImage: updatedImage,
        closeHandler: closeHandler,
        options: resolvedOptions
    )
    return LoomScreens.make(
        .bundled(id: "media.image_canvas", bundle: .module),
        environment: EditImageCanvasLoomLibrary.environment(base),
        account: context,
        libraries: screen.libraries,
        media: screen.media,
        modal: screen.modal,
        presentation: TelegramThemeHooks.shared.darkAppearance(),
        meta: screen.meta,
        onClose: screen.onClose
    ) as? ModalViewController
}

public func EditImageCanvasStoryController(
    image: CGImage,
    actions: [EditImageDrawTouch],
    entities: [EditImageCanvasEntity] = [],
    context: (any AccountContextProtocol)? = nil,
    updatedImage: @escaping ([EditImageDrawTouch], [EditImageCanvasEntity]) -> Void,
    closeHandler: @escaping () -> Void,
    options: EditImageCanvasOptions
) -> ViewController? {
    guard let base = InputDataUIHooks.shared.loomEnvironment(TelegramThemeHooks.shared.darkAppearance()) else { return nil }
    var resolvedOptions = options
    resolvedOptions.embeddedInStory = true
    let screen = EditImageCanvasLoomLibrary.make(
        image: image,
        actions: actions,
        entities: entities,
        context: context,
        updatedImage: updatedImage,
        closeHandler: closeHandler,
        options: resolvedOptions
    )
    let controller = LoomScreens.make(
        .bundled(id: "media.image_canvas", bundle: .module),
        environment: EditImageCanvasLoomLibrary.environment(base),
        account: context,
        libraries: screen.libraries,
        media: screen.media,
        presentation: TelegramThemeHooks.shared.darkAppearance(),
        meta: screen.meta,
        onClose: screen.onClose
    )
    (controller as? LoomScreenController)?.isEmbeddedPage = true
    return controller
}
