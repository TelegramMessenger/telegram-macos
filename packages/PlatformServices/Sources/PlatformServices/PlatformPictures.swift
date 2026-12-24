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
    case vignetteAndGrain(vignette: Double, grain: Double)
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
    func picture(ofNative source: AnyObject) -> PlatformPicture?
    func color(_ color: PlatformColor) -> PlatformPicture
    func linearGradient(_ colors: (PlatformColor, PlatformColor), from start: CGPoint, to end: CGPoint) -> PlatformPicture
    func radialGradient(_ colors: (PlatformColor, PlatformColor), center: CGPoint, radii: (CGFloat, CGFloat)) -> PlatformPicture
    func roundedRect(_ rect: CGRect, radius: CGFloat, color: PlatformColor) -> PlatformPicture
    func program(_ source: String) -> PlatformPictureProgram?
    func renderer(managesColor: Bool, keepsIntermediates: Bool) -> PlatformPictureRenderer
    func renderer(matching image: PlatformImage, blendsInLinearLight: Bool) -> PlatformPictureRenderer
}

public extension PlatformPictures {
    func renderer(managesColor: Bool) -> PlatformPictureRenderer { renderer(managesColor: managesColor, keepsIntermediates: true) }
}
