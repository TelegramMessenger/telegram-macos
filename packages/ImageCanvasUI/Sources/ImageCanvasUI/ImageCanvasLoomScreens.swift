import AppAnalytics
import Cocoa
import InputDataUI
import LoomCore
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramTheme

public struct EditImageCanvasStickerPick {
    public let image: CGImage
    public let fileId: Int64?
    public let animation: EditImageCanvasStickerAnimation?
    public init(image: CGImage, fileId: Int64?, animation: EditImageCanvasStickerAnimation? = nil) {
        self.image = image
        self.fileId = fileId
        self.animation = animation
    }
}

public enum EditImageCanvasStickerDrag {
    case moved(CGImage?, NSPoint)
    case preview(EditImageCanvasStickerPick)
    case ended
    case dropped(EditImageCanvasStickerPick, NSPoint)
}

public protocol EditImageCanvasStickerPicker: AnyObject {
    var visibilityChanged: ((Bool) -> Void)? { get set }
    func show(for control: Control, select: @escaping (EditImageCanvasStickerPick) -> Void, drag: @escaping (EditImageCanvasStickerDrag) -> Void)
    func close()
}

public extension AppAction where Input == Bool, Output == EditImageCanvasStickerPicker? {
    static var imageCanvasMakeStickerPicker: Self { .init("imageCanvas.makeStickerPicker") }
}

public enum ImageCanvasLoomScreens {
    public static func register() {
        LoomScreenRegistry.registerScreen("media.video_editor", bundle: .module) { environment, arguments in
            guard let url = arguments.native("url", as: URL.self) else {
                return nil
            }
            let context = arguments.native("context", as: (any AccountContextProtocol).self) ?? arguments.context
            let edited = arguments.native("edited", as: EditedVideoData.self)
            let analyticsContext = arguments.native("analyticsContext", as: AnalyticsContext.self)
            let onCancelled = arguments.native("onCancelled", as: (() -> Void).self)
            let completion = arguments.native("completion", as: ((URL, EditedVideoData?) -> Void).self) ?? { _, _ in }
            let screen = EditVideoEditorLoomLibrary.make(
                context: context,
                url: url,
                edited: edited,
                analyticsContext: analyticsContext,
                storyAttachment: arguments.native("storyAttachment", as: Bool.self) == true,
                onCancelled: onCancelled,
                completion: completion
            )
            return LoomScreenConfiguration(
                environment: EditImageCanvasLoomLibrary.environment(environment),
                libraries: screen.libraries,
                media: screen.media,
                images: screen.images,
                modal: screen.modal,
                presentation: TelegramThemeHooks.shared.darkAppearance(),
                meta: screen.meta,
                onClose: screen.onClose
            )
        }
        LoomScreenRegistry.registerScreen("media.video_crop", bundle: .module) { environment, arguments in
            guard let still = arguments.native("still", as: CGImage.self) else {
                return nil
            }
            let orientation = arguments.native("orientation", as: EditVideoOrientation.self) ?? .up
            let crop = arguments.native("crop", as: CGRect.self)
            let analyticsContext = arguments.native("analyticsContext", as: AnalyticsContext.self)
            let completion = arguments.native("completion", as: ((EditVideoOrientation, CGRect?) -> Void).self) ?? { _, _ in }
            let screen = EditVideoCropLoomLibrary.make(
                still: still,
                orientation: orientation,
                crop: crop,
                analyticsContext: analyticsContext,
                completion: completion
            )
            return LoomScreenConfiguration(
                environment: EditImageCanvasLoomLibrary.environment(environment),
                state: screen.state,
                images: screen.images,
                modal: screen.modal,
                presentation: TelegramThemeHooks.shared.darkAppearance(),
                meta: screen.meta,
                onResult: screen.onResult,
                onClose: screen.onClose
            )
        }
        LoomScreenRegistry.registerScreen("media.video_tools", bundle: .module) { environment, arguments in
            guard let still = arguments.native("still", as: CGImage.self),
                  let spec = arguments.native("spec", as: EditVideoRenderSpec.self) else {
                return nil
            }
            let analyticsContext = arguments.native("analyticsContext", as: AnalyticsContext.self)
            let completion = arguments.native("completion", as: (([EditVideoTool: Int], EditVideoTint) -> Void).self) ?? { _, _ in }
            let screen = EditVideoToolsLoomLibrary.make(
                still: still,
                spec: spec,
                analyticsContext: analyticsContext,
                completion: completion
            )
            return LoomScreenConfiguration(
                environment: EditImageCanvasLoomLibrary.environment(environment),
                state: screen.state,
                libraries: screen.libraries,
                media: screen.media,
                modal: screen.modal,
                presentation: TelegramThemeHooks.shared.darkAppearance(),
                meta: screen.meta,
                onResult: screen.onResult,
                onClose: screen.onClose
            )
        }
        LoomScreenRegistry.registerScreen("imagecanvas.editcontrols", bundle: .module) { environment, arguments in
            guard let settings = arguments.native("settings", as: EditControllerSettings.self),
                  let controlsArguments = arguments.native("arguments", as: EditImageControlsArguments.self),
                  let stateValue = arguments.native("stateValue", as: Signal<EditedImageData, NoError>.self) else {
                return nil
            }
            return LoomScreenConfiguration(
                environment: EditImageControlsLoomLibrary.environment(environment),
                libraries: EditImageControlsLoomLibrary.make(settings: settings, arguments: controlsArguments, stateValue: stateValue),
                onResult: { _ in controlsArguments.cancel() }
            )
        }
    }
}
