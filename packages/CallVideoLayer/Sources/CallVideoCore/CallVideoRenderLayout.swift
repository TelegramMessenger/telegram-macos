import Foundation

public struct CallVideoRenderLayout {
    private let resolution: CGSize
    private let bounds: CGSize
    private let scale: CGFloat
    public let fitted: CGSize
    public let video: CGSize
    public let blur: CGSize

    public init(resolution: CGSize, bounds: CGSize, scale: CGFloat, fit: (CGSize) -> CGSize) {
        self.resolution = resolution
        self.bounds = bounds
        self.scale = scale
        fitted = fit(bounds.width > 0 && bounds.height > 0 ? bounds : CGSize(width: 300, height: 300))
        let scaled = CGSize(width: fitted.width * scale, height: fitted.height * scale)
        video = scaled.width > resolution.width ? resolution : scaled
        let longest = max(video.width, video.height)
        blur = longest > 256 ? CGSize(width: video.width * 256 / longest, height: video.height * 256 / longest) : video
    }

    public func matches(resolution: CGSize, bounds: CGSize, scale: CGFloat) -> Bool {
        CallWindowGeometry.same(self.resolution, resolution) && CallWindowGeometry.same(self.bounds, bounds) && self.scale == scale
    }

    public static func textureInset(width: Int, height: Int, inset: Int) -> SIMD2<Float> {
        func fraction(_ length: Int) -> Float { Float(inset) / Float(max(1, length + inset * 2)) }
        return SIMD2(fraction(width), fraction(height))
    }

    public var coversBounds: Bool { Self.covers(bounds, fitted: fitted) }

    public static func covers(_ bounds: CGSize, fitted: CGSize) -> Bool {
        bounds.width > 0 && bounds.height > 0 && bounds.width - fitted.width < 1 && bounds.height - fitted.height < 1
    }
}

public enum CallWindowGeometry {
    public static func same(_ lhs: CGSize, _ rhs: CGSize) -> Bool { lhs.width == rhs.width && lhs.height == rhs.height }
    public static func fits(_ size: CGSize) -> Bool { size.width <= 200 && size.height <= 120 }

    public static func centred(_ size: CGSize, in visible: CGRect, floor: (CGFloat) -> CGFloat) -> CGRect {
        CGRect(origin: CGPoint(x: floor(visible.origin.x + (visible.size.width - size.width) / 2), y: floor(visible.origin.y + (visible.size.height - size.height) / 2)), size: size)
    }

    public static func centred(_ size: CGSize, in screen: CGRect, backingScale: CGFloat) -> CGRect {
        let relative = centred(size, in: CGRect(x: 0, y: 0, width: screen.width, height: screen.height)) { backingScale > 0 ? floor($0 * backingScale) / backingScale : $0 }
        return CGRect(origin: CGPoint(x: screen.minX + relative.origin.x, y: screen.minY + relative.origin.y), size: size)
    }

    public static func local(_ rect: CGRect, in screen: CGRect) -> [Double] {
        [Double(rect.origin.x - screen.origin.x), Double(screen.origin.y + screen.size.height - rect.origin.y - rect.size.height), Double(rect.size.width), Double(rect.size.height)]
    }
}
