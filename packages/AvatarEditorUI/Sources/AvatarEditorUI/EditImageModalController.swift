import AppAnalytics
import Cocoa
import ImageCanvasUI
import InputDataUI
import SwiftSignalKit
import TelegramContext
import TGUIKit

public func EditImageModalController(
    _ path: URL,
    context: any AccountContextProtocol,
    defaultData: EditedImageData? = nil,
    settings: EditControllerSettings = .plain,
    doneString: String? = nil,
    confirm: ((Signal<URL, NoError>, @escaping () -> Void) -> Void)? = nil,
    canCutOut: Bool = false,
    allowsAnimation: Bool = false,
    decodedImage: CGImage,
    analyticsContext: AnalyticsContext? = nil,
    onResult: @escaping (URL, EditedImageData?) -> Void = { _, _ in },
    onCancelled: (() -> Void)? = nil,
    onClose: @escaping () -> Void = {}
) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let screen = EditImageLoomLibrary.make(
        path: path,
        context: context,
        defaultData: defaultData,
        settings: settings,
        doneString: doneString,
        confirm: confirm,
        canCutOut: canCutOut,
        allowsAnimation: allowsAnimation,
        decodedImage: decodedImage,
        analyticsContext: analyticsContext,
        onResult: onResult,
        onCancelled: onCancelled,
        onClose: onClose
    )
    return LoomScreens.make(
        .bundled(id: "avatar.editimage", bundle: .module),
        environment: environment,
        account: context,
        libraries: screen.libraries,
        media: screen.media,
        images: screen.images,
        modal: screen.modal,
        meta: screen.meta,
        onResult: screen.onResult,
        onClose: screen.onClose
    ) as? ModalViewController
}

public func loadEditImageModalController(
    _ path: URL,
    context: any AccountContextProtocol,
    defaultData: EditedImageData? = nil,
    settings: EditControllerSettings = .plain,
    doneString: String? = nil,
    confirm: ((Signal<URL, NoError>, @escaping () -> Void) -> Void)? = nil,
    canCutOut: Bool = false,
    allowsAnimation: Bool = false,
    analyticsContext: AnalyticsContext? = nil,
    onResult: @escaping (URL, EditedImageData?) -> Void = { _, _ in },
    onCancelled: (() -> Void)? = nil,
    onClose: @escaping () -> Void = {},
    completion: @escaping (ModalViewController?) -> Void
) {
    EditImageLoomLibrary.load(
        path,
        context: context,
        defaultData: defaultData,
        settings: settings,
        doneString: doneString,
        confirm: confirm,
        canCutOut: canCutOut,
        allowsAnimation: allowsAnimation,
        analyticsContext: analyticsContext,
        onResult: onResult,
        onCancelled: onCancelled,
        onClose: onClose,
        completion: completion
    )
}
