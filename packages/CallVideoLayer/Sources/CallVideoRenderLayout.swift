import Foundation

struct CallVideoRenderSizes: Equatable {
    let video: CallVideoFrame.Plane
    let backdrop: CallVideoFrame.Plane
}

struct CallVideoRenderLayout {
    private let resolution: CGSize
    private let bounds: CGSize
    private let scale: CGFloat
    let fitted: CGSize
    let video: CGSize
    let blur: CGSize

    init(resolution: CGSize, bounds: CGSize, scale: CGFloat, fit: (CGSize) -> CGSize) {
        self.resolution = resolution
        self.bounds = bounds
        self.scale = scale
        fitted = fit(bounds.width > 0 && bounds.height > 0 ? bounds : CGSize(width: 300, height: 300))
        let scaled = CGSize(width: fitted.width * scale, height: fitted.height * scale)
        video = scaled.width > resolution.width ? resolution : scaled
        let longest = max(video.width, video.height)
        blur = longest > 256 ? CGSize(width: video.width * 256 / longest, height: video.height * 256 / longest) : video
    }

    func matches(resolution: CGSize, bounds: CGSize, scale: CGFloat) -> Bool {
        self.resolution == resolution && self.bounds == bounds && self.scale == scale
    }

    var sizes: CallVideoRenderSizes {
        func pixels(_ size: CGSize) -> CallVideoFrame.Plane { .init(width: max(1, Int(size.width)), height: max(1, Int(size.height))) }
        return CallVideoRenderSizes(video: pixels(video), backdrop: pixels(blur))
    }

    static func textureInset(width: Int, height: Int, inset: Int) -> SIMD2<Float> {
        func fraction(_ length: Int) -> Float { Float(inset) / Float(max(1, length + inset * 2)) }
        return SIMD2(fraction(width), fraction(height))
    }

    var coversBounds: Bool { Self.covers(bounds, fitted: fitted) }

    static func covers(_ bounds: CGSize, fitted: CGSize) -> Bool {
        bounds.width > 0 && bounds.height > 0 && bounds.width - fitted.width < 1 && bounds.height - fitted.height < 1
    }
}

enum CallWindowGeometry {
    static func fits(_ size: CGSize) -> Bool { size.width <= 200 && size.height <= 120 }

    static func local(_ rect: CGRect, in screen: CGRect) -> [Double] {
        [Double(rect.minX - screen.minX), Double(screen.maxY - rect.maxY), Double(rect.width), Double(rect.height)]
    }
}
