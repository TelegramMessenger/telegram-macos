import Foundation
import LoomApp; import LoomCore
import LoomUI

public final class BlankInkBackend: LoomInkBackend {
    public init() {}

    public func image(of picture: LoomVectorPicture) -> LoomPixelImage? {
        blank(width: Int((picture.size.width * picture.scale).rounded()), height: Int((picture.size.height * picture.scale).rounded()))
    }

    public func image(of scene: LoomInkScene, width: Int, height: Int, space: LoomColorSpace?, over previous: LoomPixelImage?) -> LoomPixelImage? {
        blank(width: width, height: height)
    }

    public func draw(_ scene: LoomInkScene, in context: LoomDrawingContext, dirtyRect: CGRect) -> Bool { false }

    private func blank(width: Int, height: Int) -> LoomPixelImage? {
        let width = max(1, width), height = max(1, height)
        return LoomPixelImage(width: width, height: height, bytesPerRow: width * 4, pixels: [UInt8](repeating: 0, count: width * height * 4))
    }
}
