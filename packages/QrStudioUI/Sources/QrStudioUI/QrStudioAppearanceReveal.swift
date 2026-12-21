import Foundation
import QuartzCore
import LoomCore
import LoomUI

struct QrStudioAppearanceReveal {
    let center: CGPoint
    let size: CGSize
    let startTime: CFTimeInterval

    @available(macOS 10.14, *)
    private func radial(_ layer: CAGradientLayer, _ value: Value?) {
        guard case let .record(spec)? = value, let point = spec["center"]?.asList, point.count == 2 else { return }
        layer.type = .radial
        layer.frame = CGRect(origin: .zero, size: size)
        layer.colors = spec["colors"]?.asList?.map { CGColor(gray: 1, alpha: $0.asDouble ?? 0) }
        layer.startPoint = CGPoint(x: point[0].asDouble ?? 0, y: point[1].asDouble ?? 0)
        LoomHostedKeyframes.run(.record(spec), on: layer, key: "reveal")
    }

    func install(ring: CAGradientLayer, above content: CALayer, in parent: CALayer) -> CALayer? {
        let plan = qrStudioMotion("reveal", [.double(center.x), .double(center.y)], [.double(size.width), .double(size.height)], .double(startTime))
        if #available(macOS 10.14, *) {
            let mask = CAGradientLayer()
            radial(mask, plan["mask"])
            radial(ring, plan["ring"])
            ring.opacity = 0
            ring.compositingFilter = "plusL"
            parent.insertSublayer(ring, above: content)
            return mask
        }
        guard case let .record(disc)? = plan["disc"], let side = disc["side"]?.asDouble else { return nil }
        let mask = CALayer()
        mask.contents = qrStudioRevealDiscImage
        mask.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        mask.position = center
        LoomHostedKeyframes.run(.record(disc), on: mask, key: "reveal")
        return mask
    }
}
