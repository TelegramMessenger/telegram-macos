import AppKit
import LoomCore
import LoomUI
import TGUIKit

enum Transitions3DScene: LabScene {
    static let name = "flip3d"
    static let summary = "WalletReceiveController.animateCardFlip (LayerBackedView faces, transform.rotation.y, 61-value scale and shade keyframes) vs Loom contentTransition(\"flip\"); backface culling (K-038)"

    static let size = NSSize(width: 320, height: 210)
    static let card = NSRect(x: 40, y: 30, width: 240, height: 150)
    static let blue = NSColor(srgbRed: 0.25, green: 0.47, blue: 0.85, alpha: 1)
    static let green = NSColor(srgbRed: 0.30, green: 0.70, blue: 0.40, alpha: 1)

    final class Card: View {
        var side = true {
            didSet { apply() }
        }
        let mark = View()
        required init(frame: NSRect) {
            super.init(frame: frame)
            layer?.cornerRadius = 16
            layer?.masksToBounds = true
            mark.frame = NSRect(x: 16, y: 16, width: 40, height: 40)
            mark.backgroundColor = .white
            addSubview(mark)
            apply()
        }
        required init?(coder: NSCoder) { fatalError() }
        func apply() {
            backgroundColor = side ? blue : green
            mark.frame = side ? NSRect(x: 16, y: 16, width: 40, height: 40) : NSRect(x: frame.width - 76, y: frame.height - 76, width: 60, height: 60)
        }
    }

    final class Flipper {
        static var containers: [LayerBackedView] = []

        static func face(_ bounds: NSRect, radius: CGFloat) -> (LayerBackedView, View) {
            let face = LayerBackedView()
            face.frame = bounds
            face.layer?.isDoubleSided = false
            face.layer?.masksToBounds = true
            face.layer?.cornerRadius = radius
            face._anchorPoint = NSMakePoint(0.5, 0.5)
            let shade = View(frame: bounds)
            shade.backgroundColor = NSColor(rgb: 0x003a80)
            shade.layer?.cornerRadius = radius
            shade.layer?.opacity = 0
            shade.isEventLess = true
            return (face, shade)
        }

        static func flip(_ cardView: Card, previous: CGImage, radius: CGFloat) {
            guard let parent = cardView.superview else { return }
            let container = LayerBackedView()
            container.frame = cardView.frame
            container.layer?.masksToBounds = false
            container._anchorPoint = NSMakePoint(0.5, 0.5)
            var perspective = CATransform3DIdentity
            perspective.m34 = -1.0 / 650.0
            container._sublayerTransform = perspective
            parent.addSubview(container, positioned: .above, relativeTo: cardView)
            containers.append(container)
            let outgoing = face(container.bounds, radius: radius)
            let image = ImageView(frame: container.bounds)
            image.image = previous
            image.isEventLess = true
            outgoing.0.addSubview(image)
            outgoing.0.addSubview(outgoing.1)
            let incoming = face(container.bounds, radius: radius)
            cardView.removeFromSuperview()
            cardView.frame = container.bounds
            incoming.0.addSubview(cardView)
            incoming.0.addSubview(incoming.1)
            container.addSubview(outgoing.0)
            container.addSubview(incoming.0)
            let steps = 60
            let shades: [NSNumber] = (0 ... steps).map { NSNumber(value: Double(sin(CGFloat($0) / CGFloat(steps) * .pi) * 0.55)) }
            let scales: [NSNumber] = (0 ... steps).map { NSNumber(value: Double(1.0 - sin(CGFloat($0) / CGFloat(steps) * .pi) * 0.1)) }
            let timing = CAMediaTimingFunction(name: .easeOut)
            let frame = container.frame
            CATransaction.begin()
            CATransaction.setCompletionBlock { [weak container, weak parent, weak cardView] in
                guard let container, let parent, let cardView else { return }
                container.layer?.removeAllAnimations()
                for face in container.subviews { face.layer?.removeAllAnimations() }
                cardView.removeFromSuperview()
                cardView.frame = frame
                parent.addSubview(cardView, positioned: .below, relativeTo: container)
                container.removeFromSuperview()
                containers.removeAll { $0 === container }
                parent.needsLayout = true
            }
            let scale = CAKeyframeAnimation(keyPath: "transform.scale")
            scale.values = scales
            scale.duration = 0.4
            scale.timingFunction = timing
            container.layer?.add(scale, forKey: "flipScale")
            for (index, entry) in [outgoing, incoming].enumerated() {
                let shade = CAKeyframeAnimation(keyPath: "opacity")
                shade.values = shades
                shade.duration = 0.4
                shade.timingFunction = timing
                entry.1.layer?.add(shade, forKey: "flipShade")
                let from: CGFloat = index == 0 ? 0 : -.pi
                let to: CGFloat = index == 0 ? .pi : 0
                entry.0._transformation = CATransform3DMakeRotation(to, 0, 1, 0)
                let rotation = CABasicAnimation(keyPath: "transform.rotation.y")
                rotation.fromValue = NSNumber(value: Double(from))
                rotation.toValue = NSNumber(value: Double(to))
                rotation.duration = 0.4
                rotation.timingFunction = timing
                entry.0.layer?.add(rotation, forKey: "flipRotation")
            }
            CATransaction.commit()
        }
    }

    static func legacyCard(side: Bool) -> NSView {
        let c = LabCanvas(frame: NSRect(origin: .zero, size: size))
        let card = Card(frame: Self.card)
        card.side = side
        c.addSubview(card)
        return c
    }

    static func legacyFlip(_ root: NSView) {
        guard let card = first(root, Card.self) else { return }
        guard let previous = card.snapshot.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        card.side.toggle()
        Flipper.flip(card, previous: previous, radius: 16)
    }

    static func first<T: NSView>(_ root: NSView, _ type: T.Type) -> T? {
        if let v = root as? T { return v }
        for s in root.subviews { if let v = first(s, type) { return v } }
        return nil
    }

    static let faces = """
    ZStack(alignment: .topLeading) {
        ZStack(alignment: .topLeading) {
            if side {
                Rect().fill("#FFFFFF").frame(width: 40, height: 40).offset(x: 16, y: 16).hardEdges()
            } else {
                Rect().fill("#FFFFFF").frame(width: 60, height: 60).offset(x: 164, y: 74).hardEdges()
            }
        }.frame(width: 240, height: 150).background(side ? "#4078D9" : "#4DB366").cornerRadius(16, curve: "continuous").clip().hardEdges().contentTransition("flip")
    }.padding(leading: 40, top: 30).frame(width: 320, height: 210).background(.card)
    """

    final class LegacyCube: View {
        let container = LayerBackedView()
        let view1 = LayerBackedView()
        let view2 = LayerBackedView()
        let right: Bool

        init(frame: NSRect, right: Bool, progress: CGFloat) {
            self.right = right
            super.init(frame: frame)
            let face = NSRect(x: 40, y: 30, width: 240, height: 150)
            container.frame = face
            container.layer?.masksToBounds = false
            addSubview(container)
            for (v, card) in [(view1, Card(frame: NSRect(origin: .zero, size: face.size))), (view2, Card(frame: NSRect(origin: .zero, size: face.size)))] {
                v.layer?.isDoubleSided = false
                v.layer?.masksToBounds = false
                v.frame = container.bounds
                card.layer?.cornerRadius = 0
                v.addSubview(card)
                container.addSubview(v)
            }
            (view2.subviews.first as? Card)?.side = false
            container._anchorPoint = NSMakePoint(0.5, 0.5)
            view1._anchorPoint = NSMakePoint(1.0, 1.0)
            view2._anchorPoint = NSMakePoint(1.0, 1.0)
            var t = CATransform3DMakeTranslation(0.0, 0.0, 0.0)
            if right {
                t = CATransform3DTranslate(t, -view2.bounds.size.width, 0, 0)
                t = CATransform3DRotate(t, CGFloat(-(Double.pi / 2)), 0, 1, 0)
            } else {
                t = CATransform3DRotate(t, CGFloat(Double.pi / 2), 0, 1, 0)
                t = CATransform3DTranslate(t, view2.bounds.size.width, 0, 0)
            }
            view2._transformation = t
            var sub = CATransform3DIdentity
            sub.m34 = CGFloat(1.0 / (-3500))
            container._sublayerTransform = sub
            set(progress: progress)
        }
        required init(frame frameRect: NSRect) { fatalError() }
        required init?(coder: NSCoder) { fatalError() }

        func set(progress: CGFloat) {
            let toValue = CGFloat(container.bounds.size.width / 2)
            let sign: CGFloat = right ? 1 : -1
            container.layer?.setValue(NSNumber(value: Double(sign * toValue * progress)), forKeyPath: "sublayerTransform.translation.x")
            container.layer?.setValue(NSNumber(value: Double(sign) * (Double.pi / 2) * Double(progress)), forKeyPath: "sublayerTransform.rotation.y")
            container.layer?.setValue(NSNumber(value: Double(-toValue * progress)), forKeyPath: "sublayerTransform.translation.z")
            container._sublayerTransform = container.layer?.sublayerTransform
            view2.layer?.opacity = Float(progress)
            view1.layer?.opacity = Float(1 - progress)
        }

        func finish(cancel: Bool) {
            let duration = 0.25
            let group = CAAnimationGroup()
            group.duration = duration
            group.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            let toValue = Float(container.bounds.size.width / 2)
            let sign: Float = right ? 1 : -1
            let translation = CABasicAnimation(keyPath: "sublayerTransform.translation.x")
            translation.toValue = NSNumber(value: cancel ? 0 : sign * toValue)
            let rotation = CABasicAnimation(keyPath: "sublayerTransform.rotation.y")
            rotation.toValue = NSNumber(value: cancel ? 0 : Double(sign) * (Double.pi / 2))
            let translationZ = CABasicAnimation(keyPath: "sublayerTransform.translation.z")
            translationZ.toValue = NSNumber(value: cancel ? 0 : -toValue)
            view2._change(opacity: cancel ? 0 : 1, duration: duration, timingFunction: .easeOut)
            view1._change(opacity: cancel ? 1 : 0, duration: duration, timingFunction: .easeOut)
            group.animations = [rotation, translation, translationZ]
            group.fillMode = .forwards
            group.isRemovedOnCompletion = false
            container.layer?.add(group, forKey: "translate")
        }
    }

    static func cubeLoom(_ direction: String) -> String {
        """
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                ZStack(alignment: .topLeading) { Rect().fill("#FFFFFF").frame(width: 40, height: 40).offset(x: 16, y: 16).hardEdges() }.frame(width: 240, height: 150).background("#4078D9").hardEdges().backface(false)
                ZStack(alignment: .topLeading) { Rect().fill("#FFFFFF").frame(width: 60, height: 60).offset(x: 164, y: 74).hardEdges() }.frame(width: 240, height: 150).background("#4DB366").hardEdges().backface(false)
            }.frame(width: 240, height: 150).cube(progress: p, direction: "\(direction)", settle: true)
        }.padding(leading: 40, top: 30).frame(width: 320, height: 210).background(.card)
        """
    }

    static func cubeLegacy(_ right: Bool, _ progress: CGFloat) -> (LabEnv) -> NSView {
        { _ in
            let c = LabCanvas(frame: NSRect(origin: .zero, size: size))
            c.addSubview(LegacyCube(frame: NSRect(origin: .zero, size: size), right: right, progress: progress))
            return c
        }
    }

    static func cubeVariants() -> [LabVariant] {
        var out: [LabVariant] = []
        for (dir, right) in [("right", true), ("left", false)] {
            for p in [0, 25, 50, 75, 100] {
                out.append(LabVariant(name: "cube-\(dir)-\(p)", size: size, legacy: cubeLegacy(right, CGFloat(p) / 100), loom: cubeLoom(dir), decls: "state p = \(Double(p) / 100)",
                                      perfLegacyUpdate: { root in first(root, LegacyCube.self)?.set(progress: 0.6) }, perfLegacyRevert: { root in first(root, LegacyCube.self)?.set(progress: CGFloat(p) / 100) }, perfLoomUpdate: ["p": .double(0.6)]))
            }
            out.append(LabVariant(name: "cube-\(dir)-settle", size: size, legacy: cubeLegacy(right, 0.4), loom: cubeLoom(dir), decls: "state p = 0.4", animate: .update,
                                  perfLegacyUpdate: { root in first(root, LegacyCube.self)?.finish(cancel: false) }, perfLoomUpdate: ["p": .double(1)]))
            out.append(LabVariant(name: "cube-\(dir)-cancel", size: size, legacy: cubeLegacy(right, 0.4), loom: cubeLoom(dir), decls: "state p = 0.4", animate: .update,
                                  perfLegacyUpdate: { root in first(root, LegacyCube.self)?.finish(cancel: true) }, perfLoomUpdate: ["p": .double(0)]))
        }
        return out
    }

    static func variants() -> [LabVariant] {
        [
            LabVariant(name: "card-front", size: size, legacy: { _ in legacyCard(side: true) }, loom: faces, decls: "state side = true"),
            LabVariant(name: "card-back", size: size, legacy: { _ in legacyCard(side: false) }, loom: faces, decls: "state side = false"),
            LabVariant(name: "card-flip", size: size, legacy: { _ in legacyCard(side: true) }, loom: faces, decls: "state side = true", animate: .update,
                       perfLegacyUpdate: { legacyFlip($0) }, perfLoomUpdate: ["side": .bool(false)]),
        ] + cubeVariants()
    }
}
