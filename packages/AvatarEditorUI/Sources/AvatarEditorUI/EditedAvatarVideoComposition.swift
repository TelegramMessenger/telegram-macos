import Foundation
import LoomGeometry

struct EditedAvatarVideoGeometry {
    let size: LoomSize
    let transform: LoomTransform

    init?(naturalSize: LoomSize, transform: LoomTransform) {
        guard naturalSize.width.isFinite, naturalSize.height.isFinite, naturalSize.width > 0, naturalSize.height > 0, [transform.a, transform.b, transform.c, transform.d, transform.tx, transform.ty].allSatisfy({ $0.isFinite }) else { return nil }
        let bounds = LoomRect(origin: .zero, size: naturalSize).applying(transform)
        guard bounds.minX.isFinite, bounds.minY.isFinite, bounds.maxX.isFinite, bounds.maxY.isFinite, bounds.width > 0, bounds.height > 0 else { return nil }
        let determinant = transform.a * transform.d - transform.b * transform.c
        guard determinant.isFinite, determinant != 0 else { return nil }
        self.size = bounds.size
        self.transform = transform.concatenating(LoomTransform(translationX: -bounds.minX, y: -bounds.minY))
    }

    func cropped(selection: LoomRect, viewSize: LoomSize) -> EditedAvatarVideoGeometry? {
        guard viewSize.width.isFinite, viewSize.height.isFinite, viewSize.width > 0, viewSize.height > 0, selection.origin.x.isFinite, selection.origin.y.isFinite, selection.width.isFinite, selection.height.isFinite, selection.width > 0, selection.height > 0 else { return nil }
        let scaleX = self.size.width / viewSize.width
        let scaleY = self.size.height / viewSize.height
        let rect = LoomRect(x: selection.minX * scaleX, y: selection.minY * scaleY, width: selection.width * scaleX, height: selection.height * scaleY)
        guard rect.minX.isFinite, rect.minY.isFinite, rect.maxX.isFinite, rect.maxY.isFinite else { return nil }
        let x = max(0, rect.minX)
        let y = max(0, rect.minY)
        let side = min(min(rect.maxX, self.size.width) - x, min(rect.maxY, self.size.height) - y)
        guard side > 0 else { return nil }
        let outputSide = max(16, floor(side / 16) * 16)
        let scale = outputSide / side
        let transform = self.transform.concatenating(LoomTransform(translationX: -x, y: -y)).concatenating(LoomTransform(scaleX: scale, y: scale))
        guard scale.isFinite, [transform.a, transform.b, transform.c, transform.d, transform.tx, transform.ty].allSatisfy({ $0.isFinite }) else { return nil }
        return EditedAvatarVideoGeometry(size: LoomSize(width: outputSide, height: outputSide), transform: transform)
    }

    private init(size: LoomSize, transform: LoomTransform) {
        self.size = size
        self.transform = transform
    }
}
