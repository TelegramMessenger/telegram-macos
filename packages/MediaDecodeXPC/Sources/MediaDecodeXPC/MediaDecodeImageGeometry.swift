import Foundation
import PlatformServices

extension MediaDecodeImages {
    public static func validatedSourceSize(_ size: CGSize) -> CGSize? {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
              size.width <= 131072, size.height <= 131072 else { return nil }
        return size
    }

    public static func preparedImage(_ source: PlatformPicture, transform: AffineTransform, aspect: Double, maximumSize: CGSize, allowUpscaling: Bool = false) -> PlatformPicture? {
        var image = source.transformed(by: AffineTransform(scaleByX: CGFloat(aspect), byY: 1)).transformed(by: transform)
        let extent = image.extent
        guard !extent.isInfinite, !extent.isNull, extent.width > 0, extent.height > 0 else { return nil }
        image = image.transformed(by: AffineTransform(translationByX: -extent.minX, byY: -extent.minY))
        let scale = min(allowUpscaling ? CGFloat.greatestFiniteMagnitude : 1, maximumSize.width / extent.width, maximumSize.height / extent.height)
        guard scale.isFinite, scale > 0 else { return nil }
        return image.transformed(by: AffineTransform(scale: scale))
    }

    public static func preparedImage(_ source: PlatformPicture, info: MediaDecodeInfo, maximumSize: CGSize, allowUpscaling: Bool = false) -> PlatformPicture? {
        let shown = info.displayTransform
        return preparedImage(source, transform: AffineTransform(m11: shown.a, m12: shown.b, m21: shown.c, m22: shown.d, tX: shown.tx, tY: shown.ty), aspect: info.sampleAspectRatio, maximumSize: maximumSize, allowUpscaling: allowUpscaling)
    }
}
