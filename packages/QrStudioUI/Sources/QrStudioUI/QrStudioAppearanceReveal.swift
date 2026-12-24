import Foundation
import LoomCore
import LoomUI

struct QrStudioAppearanceReveal {
    let center: CGPoint
    let size: CGSize
    let startTime: Double
    let ring = LoomEffects.gradientLayer(scale: 1)

    func install(over content: QrStudioBackgroundContent) {
        let plan = qrStudioMotion("reveal", [.double(center.x), .double(center.y)], [.double(size.width), .double(size.height)], .double(startTime))
        if #available(macOS 10.14, *) {
            let mask = LoomEffects.gradientLayer(scale: 1)
            for (layer, key) in [(mask, "mask"), (ring, "ring")] {
                guard case let .record(spec)? = plan[key], let point = spec["center"]?.asList, point.count == 2 else { continue }
                layer.type = .radial
                layer.frame = CGRect(origin: .zero, size: size)
                layer.colors = spec["colors"]?.asList?.map { LoomColor.loomSRGB(red: 1, green: 1, blue: 1, alpha: $0.asDouble ?? 0) }
                layer.startPoint = CGPoint(x: point[0].asDouble ?? 0, y: point[1].asDouble ?? 0)
                LoomHostedKeyframes.run(.record(spec), on: layer, key: "reveal")
            }
            ring.opacity = 0
            ring.compositingFilter = "plusL"
            content.layer.superlayer?.insertSublayer(ring, above: content.layer)
            content.layer.mask = mask
            return
        }
        guard case let .record(disc)? = plan["disc"], let side = disc["side"]?.asDouble else { return }
        let mask = SimpleLayer()
        mask.contents = qrStudioRevealDiscImage
        mask.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        mask.position = center
        LoomHostedKeyframes.run(.record(disc), on: mask, key: "reveal")
        content.layer.mask = mask
    }
}
