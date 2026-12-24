import Colors
import Foundation
import LoomAppKit
import LoomCore
import LoomUI
import PlatformServices

public typealias TextureEffectFrame = (width: UInt32, height: UInt32, time: Float)

public func textureEffect(vertex: String, fragment: String, images: [String], opacity: Float, frame: @escaping (Double, Double, Double, Double) -> TextureEffectFrame?) -> LoomHostedLayer? {
    LoomTextureEffectLayer(vertex: vertex, fragment: fragment, images: images, opacity: opacity, frame: frame)
}

public protocol ImageSurface: LoomHostedLayer {
    func setImage(_ image: LoomPixelImage?, scale: CGFloat)
}

extension LoomHostedImageLayer: ImageSurface {}

public func imageSurface(onResize: @escaping (CGSize) -> Void) -> ImageSurface { LoomHostedImageLayer(onResize: onResize) }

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

extension LoomHostedMetalLayer: SpriteSurface {
    public func point(_ point: CGPoint, in other: SpriteSurface) -> CGPoint { (other as? LoomHostedMetalLayer).map { convert(point, to: $0) } ?? point }
}

public protocol SpriteMask {
    var rect: CGRect { get }
}

extension LoomHostedSpritePipeline.Mask: SpriteMask {}

public typealias SpriteUniforms = (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)

public protocol SpriteProgram: AnyObject {
    func mask(_ label: LoomCoreTextBackend.Label, rect: CGRect, scale: CGFloat) -> SpriteMask?
    func draw(on background: SpriteSurface, overlay: SpriteSurface, mask: SpriteMask?, values: [SIMD4<Float>], instances: [Float],
              uniforms: SpriteUniforms, overlayUniforms: () -> SpriteUniforms) -> (() -> LoomPixelImage?)?
}

extension LoomHostedSpritePipeline: SpriteProgram {
    public func mask(_ label: LoomCoreTextBackend.Label, rect: CGRect, scale: CGFloat) -> SpriteMask? {
        mask(rect: rect, scale: scale) { label.draw(in: CGRect(origin: .zero, size: rect.size), context: $0) }
    }

    public func draw(on background: SpriteSurface, overlay: SpriteSurface, mask: SpriteMask?, values: [SIMD4<Float>], instances: [Float],
                     uniforms: SpriteUniforms, overlayUniforms: () -> SpriteUniforms) -> (() -> LoomPixelImage?)? {
        guard let background = background as? LoomHostedMetalLayer, let overlay = overlay as? LoomHostedMetalLayer else { return nil }
        return present(on: background, overlay: overlay, mask: mask as? Mask, values: values, instances: instances, uniforms: uniforms, overlayUniforms: overlayUniforms)
    }
}

public func spriteProgram(_ name: String) -> SpriteProgram? { LoomHostedSpritePipeline(name: name) }

public func spriteSurface(_ program: SpriteProgram?, framebufferOnly: Bool = true, hasBackdrop: Bool = false, onResize: @escaping (CGSize) -> Void) -> SpriteSurface {
    LoomHostedMetalLayer(sprites: program as? LoomHostedSpritePipeline, framebufferOnly: framebufferOnly, hasBackdrop: hasBackdrop, onResize: onResize)
}

public typealias LayerContent = LoomAppKit.LoomSizedLayer.Content
public func sizedLayer(_ layer: LoomHostLayer, resize: @escaping (CGSize) -> Void) -> LoomHostedLayer { LoomSizedLayer(layer: layer, resize: resize) }

public protocol ParticleStage: LoomHostedLayer {
    var onLayout: ((CGSize) -> Void)? { get set }
    var onFinish: () -> Void { get set }
    func overlay(in window: PlatformWindow) -> CGSize?
    func add(size: CGSize, position: CGPoint, color: LoomColor?, mask: LoomPixelImage?, content: LayerContent?)
    func updateSprite(_ index: Int, position: CGPoint, rotation: Float, scale: CGFloat, opacity: Float)
    func play(firstStep: Double?, advance: @escaping (Double) -> Bool)
    func stop()
}

extension LoomParticleHost: ParticleStage {}

public func particleStage() -> ParticleStage { LoomParticleHost() }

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

extension LoomLayerMount: LayerMount {}

public func layerMount(_ layer: LoomHostLayer, frame: CGRect) -> LayerMount { LoomLayerMount(layer: layer, frame: frame) }
