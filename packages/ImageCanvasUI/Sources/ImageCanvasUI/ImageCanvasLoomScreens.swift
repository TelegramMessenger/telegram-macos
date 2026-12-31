import Foundation
import LoomApp
import InputDataUI
import TelegramContext

public struct EditImageCanvasStickerPick {
    public let image: LoomPixelImage
    public let fileId: Int64?
    public let animation: EditImageCanvasStickerAnimation?
    public init(image: LoomPixelImage, fileId: Int64?, animation: EditImageCanvasStickerAnimation? = nil) {
        self.image = image
        self.fileId = fileId
        self.animation = animation
    }
}

public enum EditImageCanvasStickerDrag {
    case moved(LoomPixelImage?, NSPoint)
    case preview(EditImageCanvasStickerPick)
    case ended
    case dropped(EditImageCanvasStickerPick, NSPoint)
}

public protocol EditImageCanvasStickerPicker: AnyObject {
    var visibilityChanged: ((Bool) -> Void)? { get set }
    func show(for control: LoomPresentationHost, select: @escaping (EditImageCanvasStickerPick) -> Void, drag: @escaping (EditImageCanvasStickerDrag) -> Void)
    func close()
}

public extension AppAction {
    static var imageCanvasMakeStickerPicker: AppAction<Bool, EditImageCanvasStickerPicker?> { .init("imageCanvas.makeStickerPicker") }
}
