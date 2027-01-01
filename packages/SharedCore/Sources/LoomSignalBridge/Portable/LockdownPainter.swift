import Foundation
import LoomApp
import LoomUI
import TelegramRust

final class LockdownPainter: SpriteProgram {
    struct Caption: SpriteMask {
        let picture: LoomPixelImage
        let pixels: [UInt8]
        let rect: CGRect

        init?(picture: LoomPixelImage, rect: CGRect) {
            guard let pixels = LoomBitmap.packedRows(picture) else { return nil }
            (self.picture, self.pixels, self.rect) = (picture, pixels, rect)
        }
    }

    static func track(_ values: [SIMD4<Float>], caption: Caption?, uniforms: SpriteUniforms) -> LoomPixelImage? {
        let (color, view, place, _) = uniforms, width = (view.x * view.z).rounded(), height = (view.y * view.z).rounded()
        guard values.count >= 242, 1 ... 8192 ~= width, 1 ... 8192 ~= height else { return nil }
        let sides = SIMD4(Float(caption?.picture.width ?? 0), Float(caption?.picture.height ?? 0), 0, 0)
        var input: [UInt8] = []
        for vector in [color, view, place, sides] + values.prefix(242) { for index in 0 ..< 4 { input.append(littleEndian: vector[index].bitPattern) } }
        input += caption?.pixels ?? []
        return LoomPixelImage.drawn(width: Int(width), height: Int(height)) { telegram_lockdown_track(0, input, input.count, &$0, $1) }
    }

    static func grains(_ instances: [Float], uniforms: SpriteUniforms) -> (image: LoomPixelImage, frame: CGRect)? {
        let (color, view, _, origin) = uniforms, points = CGFloat(view.z)
        guard let dust = telegram_lockdown_dust(0, [color.x, view.x, view.y, view.z, origin.x, origin.y], 24).object else { return nil }
        defer { _ = loom_bridge_free(dust) }
        guard let grains = telegram_lockdown_grains(dust, instances, instances.count * 4).object else { return nil }
        defer { _ = loom_bridge_free(grains) }
        var place = SIMD4<UInt32>()
        guard telegram_lockdown_grains_place(grains, [], 0, &place, 16) == TELEGRAM_RUST_DONE else { return nil }
        let frame = CGRect(x: CGFloat(place.x) / points, y: CGFloat(place.y) / points, width: CGFloat(place.z) / points, height: CGFloat(place.w) / points)
        return LoomPixelImage.drawn(width: Int(place.z), height: Int(place.w)) { telegram_lockdown_grains_draw(grains, [], 0, &$0, $1) }.map { ($0, frame) }
    }

    func mask(_ label: LoomCoreTextBackend.Label, rect: CGRect, scale: CGFloat) -> SpriteMask? {
        guard scale > 0, scale.isFinite, !rect.isEmpty, !rect.isInfinite else { return nil }
        return label.picture(size: rect.size, at: CGPoint(x: 0, y: rect.height - label.size.height), scale: scale).flatMap { Caption(picture: $0, rect: rect) }
    }

    func draw(on background: SpriteSurface, overlay: SpriteSurface, mask: SpriteMask?, values: [SIMD4<Float>], instances: [Float],
              uniforms: SpriteUniforms, overlayUniforms: () -> SpriteUniforms) -> (() -> LoomPixelImage?)? {
        guard let background = background as? PortableSurface, let overlay = overlay as? PortableSurface, let track = Self.track(values, caption: mask as? Caption, uniforms: uniforms) else { return nil }
        background.show(track, in: CGRect(origin: .zero, size: background.boundsSize))
        let grains = Self.grains(instances, uniforms: overlayUniforms())
        overlay.show(grains?.image, in: grains?.frame ?? .zero)
        return { track }
    }
}
