import Foundation

public struct MediaDecodeFramePlan {
    public enum Format { case bgra, videoRangeNV12, other }

    public enum Conversion: Equatable {
        case bgra
        case transfer
        case orientedNV12(rotated: Bool, resample: Bool)
    }

    public let conversion: Conversion
    public let transferSize: CGSize

    public init?(width: Int, height: Int, output: CGSize, format: Format, a: Double, b: Double, c: Double, d: Double) {
        guard MediaDecodeLimits.validDimensions(width: width, height: height),
              a.isFinite, b.isFinite, c.isFinite, d.isFinite, (a != 0 || b != 0 || c != 0 || d != 0),
              output.width.rounded() == output.width, output.height.rounded() == output.height,
              (1 ... CGFloat(MediaDecodeLimits.maximumPictureSide)).contains(output.width),
              (1 ... CGFloat(MediaDecodeLimits.maximumPictureSide)).contains(output.height) else { return nil }
        let source = CGSize(width: CGFloat(width), height: CGFloat(height))
        let rotated = a == 0 && d == 0
        if format == .videoRangeNV12 && (rotated || (b == 0 && c == 0)) {
            transferSize = rotated ? CGSize(width: output.height, height: output.width) : output
            conversion = .orientedNV12(rotated: rotated, resample: transferSize.width == source.width && transferSize.height == source.height)
        } else {
            transferSize = source
            conversion = format == .bgra ? .bgra : .transfer
        }
    }

    public static func fit(_ bounds: CGSize, within maximum: CGSize) -> (scale: CGFloat, size: CGSize)? {
        guard bounds.width.isFinite, bounds.height.isFinite, bounds.width > 0, bounds.height > 0,
              maximum.width.isFinite, maximum.height.isFinite, maximum.width > 0, maximum.height > 0 else { return nil }
        let scale = min(1, maximum.width / bounds.width, maximum.height / bounds.height)
        guard scale > 0 else { return nil }
        var width = max(1, bounds.width.rounded(.towardZero))
        var height = max(1, bounds.height.rounded(.towardZero))
        if scale < 1 {
            if bounds.width / maximum.width >= bounds.height / maximum.height {
                width = max(1, min(bounds.width, maximum.width).rounded(.towardZero))
                height = (width / CGFloat(Float(bounds.width / bounds.height))).rounded(.towardZero)
            } else {
                height = max(1, min(bounds.height, maximum.height).rounded(.towardZero))
                width = (height / CGFloat(Float(bounds.height / bounds.width))).rounded(.towardZero)
            }
        }
        guard width < CGFloat(Int.max), height < CGFloat(Int.max) else { return nil }
        return (scale, CGSize(width: max(1, width), height: max(1, height)))
    }
}
