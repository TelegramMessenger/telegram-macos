import Foundation
import LoomCore
import LoomUI
import PlatformServices

public typealias TextureEffectFrame = (width: UInt32, height: UInt32, time: Float)
public typealias SpriteUniforms = (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)

public struct LayerContent {
    public let make: ((CGSize) -> LoomHostLayer)?
    public init(_ make: @escaping (CGSize) -> LoomHostLayer) { self.make = make }
    public init() { make = nil }
}

public protocol ImageSurface: LoomHostedLayer {
    func setImage(_ image: LoomPixelImage?, scale: CGFloat)
}

public protocol SpriteSurface: LoomHostedLayer {
    var boundsSize: CGSize { get }
    func updateDrawableSize(scale: CGFloat)
    func setOpacity(_ value: Float)
    func setHidden(_ hidden: Bool)
    func setBackdropImage(_ image: LoomPixelImage, scale: CGFloat)
    func fadeOut(duration: Double, key: String, reduceMotion: Bool)
    func cancelFade(key: String)
    func point(_ point: CGPoint, in other: SpriteSurface) -> CGPoint
}

public protocol SpriteMask {
    var rect: CGRect { get }
}

public protocol SpriteProgram: AnyObject {
    func mask(_ label: LoomCoreTextBackend.Label, rect: CGRect, scale: CGFloat) -> SpriteMask?
    func draw(on background: SpriteSurface, overlay: SpriteSurface, mask: SpriteMask?, values: [SIMD4<Float>], instances: [Float],
              uniforms: SpriteUniforms, overlayUniforms: () -> SpriteUniforms) -> (() -> LoomPixelImage?)?
}

#if os(macOS)
public protocol LayerMount: AnyObject {
    var slot: LoomLayerSlot { get }
    var attached: Bool { get }
    var bounds: CGRect { get }
    var frame: CGRect { get set }
    func place(in container: LoomHostLayer?)
    func tint(_ color: PlatformColor, amount: CGFloat) -> SIMD4<Float>
    func interaction(accepts: @escaping (CGPoint) -> Bool, begin: @escaping (CGPoint) -> Bool, move: @escaping (CGPoint, Bool) -> Bool,
                     cancel: @escaping () -> Void, zoom: @escaping (Bool, Bool, CGFloat) -> Bool)
}
#endif
