import Foundation

public enum PlatformPictureEffect {
    case colorControls(brightness: Double, contrast: Double, saturation: Double)
    case temperature(neutral: Double, target: Double)
    case highlightShadow(highlights: Double, shadows: Double)
    case polynomial(CGFloat, CGFloat, CGFloat, CGFloat)
    case encodeSRGB
    case decodeSRGB
    case colorCube(Data, dimension: Int)
    case toneCurve([Double])
    case blur(sigma: CGFloat)
    case dissolve(PlatformPicture, amount: CGFloat)
    case maximum(PlatformPicture)
    case masked(PlatformPicture, over: PlatformPicture, byAlpha: Bool = false)
}

public enum PlatformPictureArgument {
    case picture(PlatformPicture)
    case number(Double)
    case vector([CGFloat])
}

public protocol PlatformPicture: AnyObject {
    var extent: CGRect { get }
    func transformed(by transform: AffineTransform) -> PlatformPicture
    func resized(to size: CGSize) -> PlatformPicture
    func cropped(to rect: CGRect) -> PlatformPicture
    func composited(over base: PlatformPicture) -> PlatformPicture
    func applying(_ effect: PlatformPictureEffect) -> PlatformPicture
    func enhancer() -> PlatformPictureEnhancer?
}

public protocol PlatformPictureEnhancer: AnyObject {
    func enhance(_ picture: PlatformPicture) -> PlatformPicture
}

public protocol PlatformPictureProgram: AnyObject {
    func apply(in extent: CGRect, _ arguments: [PlatformPictureArgument]) -> PlatformPicture?
}

public protocol PlatformPictureRenderer: AnyObject {
    func image(_ picture: PlatformPicture, in rect: CGRect) -> PlatformImage?
    @discardableResult func draw(_ picture: PlatformPicture, into nativeBuffer: AnyObject) -> Bool
}

public protocol PlatformPictures: AnyObject {
    func picture(_ image: PlatformImage) -> PlatformPicture
    func color(_ color: PlatformColor) -> PlatformPicture
    func linearGradient(_ colors: (PlatformColor, PlatformColor), from start: CGPoint, to end: CGPoint) -> PlatformPicture
    func radialGradient(_ colors: (PlatformColor, PlatformColor), center: CGPoint, radii: (CGFloat, CGFloat)) -> PlatformPicture
    func roundedRect(_ rect: CGRect, radius: CGFloat, color: PlatformColor) -> PlatformPicture
    func program(_ source: String) -> PlatformPictureProgram?
    func renderer(managesColor: Bool) -> PlatformPictureRenderer
    func renderer(matching image: PlatformImage, blendsInLinearLight: Bool) -> PlatformPictureRenderer
}

final class HeadlessPictures: PlatformPictures {
    private final class Picture: PlatformPicture {
        let extent: CGRect

        init(_ extent: CGRect) { self.extent = extent }

        func transformed(by transform: AffineTransform) -> PlatformPicture {
            guard extent != .infinite else { return self }
            let corners = [(extent.minX, extent.minY), (extent.maxX, extent.minY), (extent.minX, extent.maxY), (extent.maxX, extent.maxY)].map { transform.transform(CGPoint(x: $0, y: $1)) }
            let (x, y) = (corners.map(\.x).sorted(), corners.map(\.y).sorted())
            return Picture(CGRect(x: x[0], y: y[0], width: x[3] - x[0], height: y[3] - y[0]))
        }

        func resized(to size: CGSize) -> PlatformPicture { Picture(CGRect(origin: .zero, size: size)) }
        func cropped(to rect: CGRect) -> PlatformPicture { Picture(extent.intersection(rect)) }
        func composited(over base: PlatformPicture) -> PlatformPicture { Picture(extent.union(base.extent)) }
        func applying(_ effect: PlatformPictureEffect) -> PlatformPicture { self }
        func enhancer() -> PlatformPictureEnhancer? { nil }
    }

    private final class Renderer: PlatformPictureRenderer {
        func image(_ picture: PlatformPicture, in rect: CGRect) -> PlatformImage? { nil }
        func draw(_ picture: PlatformPicture, into nativeBuffer: AnyObject) -> Bool { false }
    }

    func picture(_ image: PlatformImage) -> PlatformPicture { Picture(CGRect(x: 0, y: 0, width: image.width, height: image.height)) }
    func color(_ color: PlatformColor) -> PlatformPicture { Picture(.infinite) }
    func linearGradient(_ colors: (PlatformColor, PlatformColor), from start: CGPoint, to end: CGPoint) -> PlatformPicture { Picture(.infinite) }
    func radialGradient(_ colors: (PlatformColor, PlatformColor), center: CGPoint, radii: (CGFloat, CGFloat)) -> PlatformPicture { Picture(.infinite) }
    func roundedRect(_ rect: CGRect, radius: CGFloat, color: PlatformColor) -> PlatformPicture { Picture(rect) }
    func program(_ source: String) -> PlatformPictureProgram? { nil }
    func renderer(managesColor: Bool) -> PlatformPictureRenderer { Renderer() }
    func renderer(matching image: PlatformImage, blendsInLinearLight: Bool) -> PlatformPictureRenderer { Renderer() }
}
