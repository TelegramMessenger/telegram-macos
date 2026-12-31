import Foundation
import LoomApp
import LoomUI
import TelegramCore

public struct StickerFrame {
    public let fileId: EngineMedia.Id
    public let image: LoomPixelImage
    public let screenFrame: CGRect

    public init(fileId: EngineMedia.Id, image: LoomPixelImage, screenFrame: CGRect) {
        self.fileId = fileId
        self.image = image
        self.screenFrame = screenFrame
    }
}

public struct StickerFrameSource {
    public let view: LoomHost
    public let rowY: CGFloat?
    public let collect: () -> [StickerFrame]
    public let revealDidStart: () -> Void

    public init(view: LoomHost, rowY: CGFloat?, collect: @escaping () -> [StickerFrame], revealDidStart: @escaping () -> Void) {
        self.view = view
        self.rowY = rowY
        self.collect = collect
        self.revealDidStart = revealDidStart
    }
}
