import AppKit
import ColorPalette
import LoomCore
import LoomUI
import TGUIKit

enum InputSendScene: LabScene {
    static let name = "inputsend"
    static let summary = "The send pill: a copy of ChatUI ChatInputSendButton.send (accent ImageButton capsule with its 0.8 highlight, icon, sparkle layers, the field transition's spring scale from 0.1 and gaussianBlur 6) against chat.input.send.loom (S-404, E-214)"

    static let width: CGFloat = 60
    static let height: CGFloat = 52

    static var docFile: URL {
        let root = LabImages.repo
        return root.appendingPathComponent("packages/ChatUI/Sources/ChatUI/Loom/chat.input.send.loom")
    }

    static let split: (decls: String, body: String) = {
        let source = (try? String(contentsOf: docFile, encoding: .utf8)) ?? ""
        guard let range = source.range(of: "\nZStack(") else { return ("", "") }
        let decls = source[..<range.lowerBound].split(separator: "\n", omittingEmptySubsequences: false).filter { !$0.hasPrefix("meta ") || $0.hasPrefix("meta background") }.joined(separator: "\n")
        return (decls, String(source[source.index(after: range.lowerBound)...]))
    }()

    static func symbol(_ name: String) -> CGImage? {
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 15, weight: .semibold)) else { return nil }
        return image.precomposed(.white)
    }

    static let send = symbol("paperplane.fill")
    static let done = symbol("checkmark")

    final class Legacy: View {
        let button = ImageButton()
        var sparkles: CALayer?
        override var isFlipped: Bool { true }

        func field(appearing: Bool) {
            guard let layer = button.layer else { return }
            let bounds = layer.bounds
            var collapsed = CATransform3DMakeTranslation(bounds.midX, bounds.midY, 0)
            collapsed = CATransform3DScale(collapsed, 0.1, 0.1, 1)
            collapsed = CATransform3DTranslate(collapsed, -bounds.midX, -bounds.midY, 0)
            let target = appearing ? CATransform3DIdentity : collapsed
            let scale = CASpringAnimation(keyPath: "transform")
            scale.mass = 1
            scale.stiffness = 555.027
            scale.damping = 47.118
            scale.fromValue = NSValue(caTransform3D: appearing ? collapsed : CATransform3DIdentity)
            scale.toValue = NSValue(caTransform3D: target)
            scale.duration = scale.settlingDuration
            scale.fillMode = .forwards
            scale.isRemovedOnCompletion = false
            layer.add(scale, forKey: "transform")
            guard let blur = ee2_makeBlurFilter() else { return }
            blur.setValue(0.0 as NSNumber, forKey: "inputRadius")
            layer.filters = [blur]
            let animation = CABasicAnimation(keyPath: "filters.gaussianBlur.inputRadius")
            animation.fromValue = appearing ? 6.0 : 0.0
            animation.toValue = appearing ? 0.0 : 6.0
            animation.duration = 0.15
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animation.fillMode = .forwards
            animation.isRemovedOnCompletion = appearing
            layer.add(animation, forKey: "fieldTransitionBlur")
        }

        func apply(editing: Bool, sparkles show: Bool, palette: ColorPalette, pressed: Bool = false) {
            button.autohighlight = false
            button.set(image: (editing ? InputSendScene.done : InputSendScene.send)!, for: .Normal)
            button.set(background: palette.accent, for: .Normal)
            button.set(background: palette.accent.withAlphaComponent(0.8), for: .Highlight)
            button.animates = false
            button.controlState = pressed ? .Highlight : .Normal
            button.sizeToFit(.zero, NSMakeSize(40, 32), thatFit: true)
            button.layer?.cornerRadius = 16
            button.layer?.masksToBounds = false
            if button.superview == nil {
                addSubview(button)
            }
            button.setFrameOrigin(NSMakePoint(10, 10))
            button.updateLayout()
            sparkles?.removeFromSuperlayer()
            sparkles = nil
            guard show, let buttonLayer = button.layer else { return }
            let group = CALayer()
            for (x, y, size) in [(CGFloat(-10), CGFloat(-5), CGFloat(1.7)), (9, 7, 1.5), (10, -7, 1.0), (-7, 8, 1.0)] {
                let shape = CAShapeLayer()
                let path = CGMutablePath()
                path.move(to: CGPoint(x: 0, y: -size))
                path.addQuadCurve(to: CGPoint(x: size, y: 0), control: .zero)
                path.addQuadCurve(to: CGPoint(x: 0, y: size), control: .zero)
                path.addQuadCurve(to: CGPoint(x: -size, y: 0), control: .zero)
                path.addQuadCurve(to: CGPoint(x: 0, y: -size), control: .zero)
                shape.path = path
                shape.fillColor = palette.underSelectedColor.cgColor
                shape.position = CGPoint(x: x, y: y)
                shape.opacity = 0.72
                group.addSublayer(shape)
            }
            group.position = CGPoint(x: button.bounds.midX, y: button.bounds.midY)
            buttonLayer.addSublayer(group)
            sparkles = group
        }
    }

    final class Images: LoomImageSource {
        func handles(_ name: String) -> Bool { name.hasPrefix("chatSend:") }
        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            update(name.hasPrefix("chatSend:done") ? InputSendScene.done : InputSendScene.send, false)
            return nil
        }
    }

    static func record(editing: Bool, sparkles: Bool) -> Value {
        let icon = (editing ? done : send)?.backingSize ?? .zero
        return .record(LoomRecord([
            "icon": .string(editing ? "chatSend:done" : "chatSend:send"), "key": .string(editing ? "done" : "send"),
            "iconX": .double(Double((40 - icon.width) / 2)), "iconY": .double(Double((32 - icon.height) / 2)),
            "iconW": .double(Double(icon.width)), "iconH": .double(Double(icon.height)),
            "hidden": .bool(false), "morph": .bool(false), "sparkles": .bool(sparkles), "twinkle": .bool(false),
            "spark": .string("underSelected"), "w": .double(40), "h": .double(32),
        ]))
    }

    static let capsule: Value = .record(LoomRecord(["visible": .bool(true), "fill": .string("accent"), "pressedFill": .string("accent@0.8"), "radius": .double(16)]))

    static func variant(_ name: String, editing: Bool, sparkles: Bool, pressed: Bool = false, field: Bool? = nil) -> LabVariant {
        let body = "ZStack(alignment: .topLeading) {\n" + split.body.trimmingCharacters(in: .whitespacesAndNewlines) + "\n    .margin(leading: 10, top: 10)\n}.frame(width: \(Int(width)), height: \(Int(height)))"
        var v = LabVariant(name: name, size: NSSize(width: width, height: height), legacy: { env in
            let view = Legacy(frame: NSRect(x: 0, y: 0, width: width, height: height))
            view.backgroundColor = env.palette.listBackground
            view.apply(editing: editing, sparkles: sparkles, palette: env.palette, pressed: pressed)
            return view
        }, loom: body, decls: split.decls, state: ["s": record(editing: editing, sparkles: sparkles), "capsule": capsule, "pressed": .bool(pressed), "shown": .bool(field != true)])
        if let field {
            v.animate = .change
            v.legacyChange = { ($0 as? Legacy)?.field(appearing: field) }
            v.loomChange = ["shown": .bool(field)]
        }
        v.perfLegacyUpdate = { ($0 as? Legacy)?.apply(editing: !editing, sparkles: sparkles, palette: whitePalette) }
        v.perfLegacyRevert = { ($0 as? Legacy)?.apply(editing: editing, sparkles: sparkles, palette: whitePalette) }
        v.perfLoomUpdate = ["s": record(editing: !editing, sparkles: sparkles)]
        v.loomImages = Images()
        return v
    }

    static func variants() -> [LabVariant] {
        [variant("send", editing: false, sparkles: false), variant("done", editing: true, sparkles: false), variant("sparkles", editing: false, sparkles: true),
         variant("pressed", editing: false, sparkles: false, pressed: true), variant("appear", editing: false, sparkles: false, field: true), variant("exit", editing: false, sparkles: false, field: false)]
    }
}
