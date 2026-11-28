import Foundation
import QuartzCore
import CoreGraphics

public final class LegacyBubbleLayer: CALayer {
    private let film = CAGradientLayer()
    private let filmMask = CAShapeLayer()
    private let sheen = CAGradientLayer()
    private let sheenMask = CAShapeLayer()
    private let rim = CAShapeLayer()
    private let glint = CAGradientLayer()
    private let glintSmall = CAGradientLayer()
    private var avatars: [CALayer] = []
    private(set) var physics: LegacyBubblePhysics?

    override init() {
        super.init()
        masksToBounds = false
        film.type = .radial
        film.colors = [CGColor(red: 1, green: 1, blue: 1, alpha: 0.02), CGColor(red: 0.78, green: 0.88, blue: 1, alpha: 0.10), CGColor(red: 0.62, green: 0.80, blue: 1, alpha: 0.34)]
        film.locations = [0, 0.72, 1]
        film.startPoint = CGPoint(x: 0.5, y: 0.5)
        film.endPoint = CGPoint(x: 1, y: 1)
        film.mask = filmMask
        addSublayer(film)
        if #available(macOS 10.14, *) {
            sheen.type = .conic
        }
        sheen.startPoint = CGPoint(x: 0.5, y: 0.5)
        sheen.endPoint = CGPoint(x: 0.5, y: 0)
        sheen.colors = [
            CGColor(red: 1.0, green: 0.55, blue: 0.85, alpha: 0.55),
            CGColor(red: 0.55, green: 0.75, blue: 1.0, alpha: 0.5),
            CGColor(red: 0.45, green: 1.0, blue: 0.85, alpha: 0.45),
            CGColor(red: 1.0, green: 0.95, blue: 0.55, alpha: 0.5),
            CGColor(red: 1.0, green: 0.55, blue: 0.85, alpha: 0.55)
        ]
        sheenMask.fillColor = nil
        sheenMask.strokeColor = CGColor(gray: 1, alpha: 1)
        sheenMask.lineWidth = 5
        sheen.mask = sheenMask
        addSublayer(sheen)
        rim.fillColor = nil
        rim.strokeColor = CGColor(gray: 1, alpha: 0.62)
        rim.lineWidth = 1.1
        rim.shadowColor = CGColor(red: 0.35, green: 0.55, blue: 0.9, alpha: 1)
        rim.shadowOpacity = 0.35
        rim.shadowRadius = 4
        rim.shadowOffset = .zero
        addSublayer(rim)
        for layer in [glint, glintSmall] {
            layer.type = .radial
            layer.colors = [CGColor(gray: 1, alpha: 0.9), CGColor(gray: 1, alpha: 0)]
            layer.startPoint = CGPoint(x: 0.5, y: 0.5)
            layer.endPoint = CGPoint(x: 1, y: 1)
            addSublayer(layer)
        }
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(duckCenter: CGPoint, duckRadius: CGFloat, images: [CGImage?], preferredAngle: Double) {
        let radii = images.enumerated().map { index, _ in index == 0 ? CGFloat(15) : CGFloat(11) }
        physics = LegacyBubblePhysics(duckCenter: duckCenter, duckRadius: duckRadius, radii: radii, preferredAngle: preferredAngle, seed: UInt64(images.count * 7919 + 17))
        avatars.forEach { $0.removeFromSuperlayer() }
        avatars = images.enumerated().map { index, image in
            let layer = CALayer()
            layer.contents = image
            layer.backgroundColor = CGColor(red: 0.62, green: 0.78, blue: 1, alpha: 0.35)
            layer.contentsGravity = .resizeAspectFill
            let radius = radii[index]
            layer.bounds = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)
            layer.cornerRadius = radius
            layer.masksToBounds = true
            layer.borderWidth = 1
            layer.borderColor = CGColor(gray: 1, alpha: 0.55)
            layer.contentsScale = contentsScale
            insertSublayer(layer, below: rim)
            return layer
        }
        render()
    }

    func setContentsScale(_ scale: CGFloat) {
        ([self, film, filmMask, sheen, sheenMask, rim, glint, glintSmall] + avatars).forEach { $0.contentsScale = scale }
    }

    func setImage(_ image: CGImage?, at index: Int) {
        guard avatars.indices.contains(index), (avatars[index].contents as AnyObject?) !== image else {
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        avatars[index].contents = image
        CATransaction.commit()
    }

    func move(duckCenter: CGPoint, preferredAngle: Double? = nil) {
        physics?.duckCenter = duckCenter
        if let preferredAngle {
            physics?.preferredAngle = preferredAngle
        }
    }

    func advance(_ elapsed: Double) {
        physics?.advance(elapsed)
        render()
    }

    private func render() {
        guard let physics else {
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let path = LegacyBubbleLayer.smoothPath(physics.nodes.map(\.position))
        let box = path.boundingBoxOfPath.insetBy(dx: -8, dy: -8)
        for layer in [film, sheen] {
            layer.frame = box
        }
        var local = CGAffineTransform(translationX: -box.minX, y: -box.minY)
        let shifted = path.copy(using: &local) ?? path
        filmMask.path = shifted
        sheenMask.path = shifted
        rim.path = path
        rim.shadowPath = path.copy(strokingWithWidth: rim.lineWidth, lineCap: .round, lineJoin: .round, miterLimit: 1)
        let center = physics.centroid
        let radius = physics.restRadius
        let rotation = CGFloat(physics.time * 0.35)
        sheen.startPoint = CGPoint(x: 0.5, y: 0.5)
        sheen.endPoint = CGPoint(x: 0.5 + 0.5 * cos(rotation), y: 0.5 + 0.5 * sin(rotation))
        glint.frame = CGRect(x: center.x - radius * 0.62, y: center.y + radius * 0.18, width: radius * 0.5, height: radius * 0.34)
        glintSmall.frame = CGRect(x: center.x + radius * 0.34, y: center.y - radius * 0.62, width: radius * 0.18, height: radius * 0.12)
        for (layer, body) in zip(avatars, physics.bodies) {
            layer.position = body.position
        }
        CATransaction.commit()
    }

    static func smoothPath(_ points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        let count = points.count
        guard count > 2 else {
            return path
        }
        path.move(to: points[0])
        for i in 0 ..< count {
            let p0 = points[(i - 1 + count) % count]
            let p1 = points[i]
            let p2 = points[(i + 1) % count]
            let p3 = points[(i + 2) % count]
            let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            path.addCurve(to: p2, control1: c1, control2: c2)
        }
        path.closeSubpath()
        return path
    }
}
