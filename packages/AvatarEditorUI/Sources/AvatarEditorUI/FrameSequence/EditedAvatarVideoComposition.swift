import Foundation

struct EditedAvatarVideoGeometry {
    let size: CGSize
    let transform: AffineTransform

    init?(naturalSize: CGSize, transform: AffineTransform) {
        guard naturalSize.width.isFinite, naturalSize.height.isFinite, naturalSize.width > 0, naturalSize.height > 0, [transform.m11, transform.m12, transform.m21, transform.m22, transform.tX, transform.tY].allSatisfy({ $0.isFinite }) else { return nil }
        let corners = [CGPoint.zero, CGPoint(x: naturalSize.width, y: 0), CGPoint(x: 0, y: naturalSize.height), CGPoint(x: naturalSize.width, y: naturalSize.height)].map(transform.transform)
        guard corners.allSatisfy({ $0.x.isFinite && $0.y.isFinite }), let x = corners.map(\.x).min(), let y = corners.map(\.y).min(),
              let right = corners.map(\.x).max(), let bottom = corners.map(\.y).max() else { return nil }
        let size = CGSize(width: right - x, height: bottom - y)
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return nil }
        let determinant = transform.m11 * transform.m22 - transform.m12 * transform.m21
        guard determinant.isFinite, determinant != 0 else { return nil }
        self.size = size
        var normalized = transform
        normalized.translate(x: -x, y: -y)
        self.transform = normalized
    }

    func cropped(selection: CGRect, viewSize: CGSize) -> EditedAvatarVideoGeometry? {
        guard viewSize.width.isFinite, viewSize.height.isFinite, viewSize.width > 0, viewSize.height > 0, selection.origin.x.isFinite, selection.origin.y.isFinite, selection.width.isFinite, selection.height.isFinite, selection.width > 0, selection.height > 0 else { return nil }
        let scaleX = self.size.width / viewSize.width
        let scaleY = self.size.height / viewSize.height
        let rect = CGRect(x: selection.minX * scaleX, y: selection.minY * scaleY, width: selection.width * scaleX, height: selection.height * scaleY)
        guard rect.minX.isFinite, rect.minY.isFinite, rect.maxX.isFinite, rect.maxY.isFinite else { return nil }
        let x = max(0, rect.minX)
        let y = max(0, rect.minY)
        let side = min(min(rect.maxX, self.size.width) - x, min(rect.maxY, self.size.height) - y)
        guard side > 0 else { return nil }
        let outputSide = max(16, floor(side / 16) * 16)
        let scale = outputSide / side
        var transform = self.transform
        transform.translate(x: -x, y: -y)
        transform.scale(x: scale, y: scale)
        guard scale.isFinite, [transform.m11, transform.m12, transform.m21, transform.m22, transform.tX, transform.tY].allSatisfy({ $0.isFinite }) else { return nil }
        return EditedAvatarVideoGeometry(size: CGSize(width: outputSide, height: outputSide), transform: transform)
    }

    private init(size: CGSize, transform: AffineTransform) {
        self.size = size
        self.transform = transform
    }
}
