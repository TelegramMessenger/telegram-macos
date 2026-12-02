import AppKit
import InputDataUI
import TelegramContext
import TGUIKit

@available(macOS 14.0, *)
public func EditImageCutoutLoomController(
    context: any AccountContextProtocol,
    window: Window,
    image: CGImage,
    allowsWholeImage: Bool = false,
    doneMenu: ((URL, CGSize, @escaping () -> Void) -> [ContextMenuItem])? = nil,
    completion: @escaping (URL, CGSize) -> Void,
    closeHandler: @escaping () -> Void = {},
    onPresented: (() -> Void)? = nil,
    onCancelled: (() -> Void)? = nil,
    onOutputPrepared: ((Bool) -> Void)? = nil,
    onPreparationFailed: (() -> Void)? = nil
) -> LoomModalController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let screen = EditImageCutoutLoomLibrary.make(
        image: image, window: window, allowsWholeImage: allowsWholeImage, doneMenu: doneMenu,
        completion: completion, closeHandler: closeHandler, onPresented: onPresented, onCancelled: onCancelled,
        onOutputPrepared: onOutputPrepared, onPreparationFailed: onPreparationFailed
    )
    return LoomScreens.make(
        .bundled(id: "imagecanvas.cutout", bundle: .module),
        environment: EditImageCanvasLoomLibrary.environment(environment),
        account: context,
        state: screen.state,
        libraries: screen.libraries,
        images: screen.images,
        meta: screen.meta,
        onResult: screen.onResult,
        onClose: screen.onClose
    ) as? LoomModalController
}
