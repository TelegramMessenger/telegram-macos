import Foundation

struct EditedAvatarVideoGeometry {
    let size: CGSize
    let transform: AffineTransform

    init?(naturalSize: CGSize, transform: AffineTransform) {
        guard naturalSize.width.isFinite, naturalSize.height.isFinite, naturalSize.width > 0, naturalSize.height > 0, [transform.m11, transform.m12, transform.m21, transform.m22, transform.tX, transform.tY].allSatisfy({ $0.isFinite }) else { return nil }
        let corners = [CGPoint(x: 0, y: 0), CGPoint(x: naturalSize.width, y: 0), CGPoint(x: 0, y: naturalSize.height), CGPoint(x: naturalSize.width, y: naturalSize.height)].map { transform.transform($0) }
        guard corners.allSatisfy({ $0.x.isFinite && $0.y.isFinite }), let x = corners.map(\.x).min(), let y = corners.map(\.y).min(),
              let right = corners.map(\.x).max(), let bottom = corners.map(\.y).max() else { return nil }
        let size = CGSize(width: right - x, height: bottom - y)
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return nil }
        let determinant = transform.m11 * transform.m22 - transform.m12 * transform.m21
        guard determinant.isFinite, determinant != 0 else { return nil }
        self.size = size
        var normalized = transform
        normalized.append(AffineTransform(translationByX: -x, byY: -y))
        self.transform = normalized
    }

    func cropped(selection: CGRect, viewSize: CGSize) -> EditedAvatarVideoGeometry? {
        guard viewSize.width.isFinite, viewSize.height.isFinite, viewSize.width > 0, viewSize.height > 0, selection.origin.x.isFinite, selection.origin.y.isFinite, selection.size.width.isFinite, selection.size.height.isFinite, selection.size.width > 0, selection.size.height > 0 else { return nil }
        let scaleX = self.size.width / viewSize.width
        let scaleY = self.size.height / viewSize.height
        let left = selection.origin.x * scaleX
        let top = selection.origin.y * scaleY
        let right = left + selection.size.width * scaleX
        let bottom = top + selection.size.height * scaleY
        guard left.isFinite, top.isFinite, right.isFinite, bottom.isFinite else { return nil }
        let x = max(0, left)
        let y = max(0, top)
        let side = min(min(right, self.size.width) - x, min(bottom, self.size.height) - y)
        guard side > 0 else { return nil }
        let outputSide = max(16, floor(side / 16) * 16)
        let scale = outputSide / side
        var transform = self.transform
        transform.append(AffineTransform(translationByX: -x, byY: -y))
        transform.append(AffineTransform(scaleByX: scale, byY: scale))
        guard scale.isFinite, [transform.m11, transform.m12, transform.m21, transform.m22, transform.tX, transform.tY].allSatisfy({ $0.isFinite }) else { return nil }
        return EditedAvatarVideoGeometry(size: CGSize(width: outputSide, height: outputSide), transform: transform)
    }

    private init(size: CGSize, transform: AffineTransform) {
        self.size = size
        self.transform = transform
    }
}
