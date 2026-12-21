import AppAnalytics
import Foundation
import CoreGraphics
import InputDataUI
import LoomUI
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
    func show(for control: LoomPresentationHost, select: @escaping (EditImageCanvasStickerPick) -> Void, drag: @escaping (EditImageCanvasStickerDrag) -> Void)
    func close()
}

public extension AppAction where Input == Bool, Output == EditImageCanvasStickerPicker? {
    static var imageCanvasMakeStickerPicker: Self { .init("imageCanvas.makeStickerPicker") }
}

public enum ImageCanvasLoomScreens {
    public static func register(paint: @escaping (LoomScreenArguments) -> (EditedImageData, EditImageCanvasOptions)? = { _ in nil }) {
        LoomScreenRegistry.registerScreen("imagecanvas.cutout", bundle: .module, requiresAccount: true, make: cutout)
        LoomScreenRegistry.registerScreen("avatar.editimage", bundle: .module, requiresAccount: true, make: photo)
        LoomScreenRegistry.registerScreen("media.image_canvas", bundle: .module) { _, args in drawing(args, paint: paint) }
        LoomScreenRegistry.registerScreen("media.video_editor", bundle: .module) { environment, arguments in
            guard let url = arguments.native("url", as: URL.self) else {
                return nil
            }
            let context = arguments.native("context", as: (any AccountContextProtocol).self) ?? arguments.context
            let edited = arguments.native("edited", as: EditedVideoData.self)
            let analyticsContext = arguments.native("analyticsContext", as: AnalyticsContext.self)
            let onCancelled = arguments.native("onCancelled", as: (() -> Void).self)
            let apply: ((URL, Any?) -> Void)? = arguments.native("apply")
            let completion = arguments.native("completion", as: ((URL, EditedVideoData?) -> Void).self) ?? { apply?($0, $1) }
            return EditVideoEditorSession.make(
                context: context,
                url: url,
                edited: edited,
                analyticsContext: analyticsContext,
                onCancelled: onCancelled,
                completion: completion
            ).withVideoEnvironment(environment)
        }
        LoomScreenRegistry.registerScreen("media.video_crop", bundle: .module) { environment, arguments in
            guard let still = arguments.native("still", as: CGImage.self) else {
                return nil
            }
            let orientation = arguments.native("orientation", as: EditVideoOrientation.self) ?? .up
            let crop = arguments.native("crop", as: CGRect.self)
            let analyticsContext = arguments.native("analyticsContext", as: AnalyticsContext.self)
            let completion = arguments.native("completion", as: ((EditVideoOrientation, CGRect?) -> Void).self) ?? { _, _ in }
            return EditVideoCropImages.make(
                still: still,
                orientation: orientation,
                crop: crop,
                analyticsContext: analyticsContext,
                size: arguments.native("size", as: CGSize.self),
                completion: completion
            ).withVideoEnvironment(environment)
        }
        LoomScreenRegistry.registerScreen("media.video_tools", bundle: .module) { environment, arguments in
            guard let still = arguments.native("still", as: CGImage.self),
                  let spec = arguments.native("spec", as: EditVideoRenderSpec.self) else {
                return nil
            }
            let analyticsContext = arguments.native("analyticsContext", as: AnalyticsContext.self)
            let completion = arguments.native("completion", as: (([EditVideoTool: Int], EditVideoTint) -> Void).self) ?? { _, _ in }
            return EditVideoToolsSession.make(
                still: still,
                spec: spec,
                analyticsContext: analyticsContext,
                size: arguments.native("size", as: CGSize.self),
                completion: completion
            ).withVideoEnvironment(environment)
        }
    }
}

private extension LoomScreenConfiguration {
    func withVideoEnvironment(_ environment: LoomUIEnvironment) -> Self {
        var screen = self
        screen.environment = EditImageCanvasLoomLibrary.environment(environment)
        screen.presentation = TelegramThemeHooks.shared.darkAppearance()
        return screen
    }
}
