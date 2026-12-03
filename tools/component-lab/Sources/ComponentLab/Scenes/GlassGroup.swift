import AppKit
import ColorPalette
import LoomCore
import LoomUI
import TGUIKit

enum GlassGroupScene: LabScene {
    static let name = "glassgroup"
    static let summary = "TGUIKit GlassContainerView with LiquidGlassView ghosts (chat input and header) vs Loom .glassGroup(spacing:) over .glass members (K-042.1)"

    static let size = NSSize(width: 320, height: 120)
    struct Member {
        let id: String
        let frame: NSRect
        var icon: String? = nil
    }

    enum Motion {
        case immediate
        case easeOut(Double)
        case bezier(Double, Float, Float, Float, Float)

        var loom: String {
            switch self {
            case .immediate: return ""
            case let .easeOut(d): return ".animation(duration: \(d), curve: \"easeOut\")"
            case let .bezier(d, a, b, c, e): return ".animation(duration: \(d), curve: cubicBezier(\(a), \(b), \(c), \(e)))"
            }
        }

        var duration: Double {
            switch self {
            case .immediate: return 0
            case let .easeOut(d): return d
            case let .bezier(d, _, _, _, _): return d
            }
        }

        func forMember(_ id: String) -> Motion {
            if case .bezier = self, id != "t", id != "v" { return .easeOut(0.22) }
            return self
        }
    }

    final class Host: NSView {
        let container: GlassContainerView
        var ghosts: [String: LiquidGlassView] = [:]
        var buttons: [String: ImageButton] = [:]

        init(env: LabEnv, members: [Member], spacing: CGFloat, containerHeight: CGFloat? = nil, tint: Bool = true, sdf: Bool = true) {
            container = GlassContainerView(frame: NSRect(x: 0, y: 0, width: GlassGroupScene.size.width, height: containerHeight ?? GlassGroupScene.size.height), flipped: true, spacing: spacing)
            super.init(frame: NSRect(origin: .zero, size: GlassGroupScene.size))
            wantsLayer = true
            let stripes = GlassGroupScene.stripes(GlassGroupScene.size)
            for s in stripes { addSubview(s) }
            let theme = LabGlass.theme(env)
            addSubview(container)
            for m in members {
                let ghost = LiquidGlassView(frame: .zero, cornerRadius: 20, hasShadow: true, hasBorder: true, tintAlpha: 0.4)
                container.addGhost(ghost)
                ghost.updateLocalizationAndTheme(theme: theme)
                if tint { ghost.customTint = env.palette.background.withAlphaComponent(0.4) }
                ghosts[m.id] = ghost
            }
            container.updateLayout(size: container.frame.size, transition: .immediate)
            place(members, .immediate)
            for m in members {
                guard let icon = m.icon else { continue }
                let b = ImageButton()
                b.set(image: env.images.image(icon)!, for: .Normal)
                b.frame = m.frame
                if sdf {
                    b.setGlassEffect(size: m.frame.size)
                    b.setGlassEffectHidden(true)
                    b.additionalGlassEffectView = ghosts[m.id]
                } else {
                    b.autohighlight = false
                    b.interactiveGlassView = b
                }
                addSubview(b)
                b.updateLocalizationAndTheme(theme: theme)
                b.needsLayout = true
                b.layoutSubtreeIfNeeded()
                buttons[m.id] = b
            }
        }

        override var isFlipped: Bool { true }

        required init?(coder: NSCoder) { nil }

        func place(_ members: [Member], _ motion: Motion) {
            for m in members {
                guard let ghost = ghosts[m.id] else { continue }
                switch motion.forMember(m.id) {
                case .immediate:
                    container.setGhostFrame(ghost, frame: m.frame, transition: .immediate)
                case let .easeOut(d):
                    container.setGhostFrame(ghost, frame: m.frame, transition: .animated(duration: d, curve: .easeOut))
                case let .bezier(d, a, b, c, e):
                    guard ghost.effectView.superview === container.glassContent else {
                        container.setGhostFrame(ghost, frame: m.frame, transition: .animated(duration: 0.22, curve: .easeOut))
                        continue
                    }
                    NSAnimationContext.runAnimationGroup { ctx in
                        ctx.duration = d
                        ctx.timingFunction = CAMediaTimingFunction(controlPoints: a, b, c, e)
                        ctx.allowsImplicitAnimation = true
                        ghost.setAnimatorFrame(m.frame)
                        ghost.effectView.animator().frame = m.frame
                    }
                }
            }
        }
    }

    static func stripes(_ size: NSSize) -> [NSView] {
        let colors = GlassScene.stripes
        return (0..<Int(size.width / 20)).map { i in
            let v = NSView(frame: NSRect(x: CGFloat(i) * 20, y: 0, width: 20, height: size.height))
            v.wantsLayer = true
            v.layer?.backgroundColor = GlassScene.color(colors[i % colors.count]).cgColor
            return v
        }
    }

    static func stripesLoom(_ size: NSSize) -> String {
        let colors = GlassScene.stripes
        return (0..<Int(size.width / 20)).map { "VStack {}.frame(width: 20, height: \(Int(size.height))).background(\"\(colors[$0 % colors.count])\")" }.joined(separator: " ")
    }

    static func n(_ v: CGFloat) -> String { v == v.rounded() ? String(Int(v)) : String(Double(v)) }

    static func memberLoom(_ m: Member, motion: Motion, interactive: Bool, pressScale: CGFloat?) -> String {
        let content = m.icon.map { "Image(\"\($0)\")" } ?? ""
        let glass = interactive && m.icon != nil ? ".glass(radius: 20, tint: \"card@0.4\", interactive: true).onTap { }" : ".glass(radius: 20, tint: \"card@0.4\")"
        var member = "ZStack { \(content) }.frame(width: \(n(m.frame.width)), height: \(n(m.frame.height)))\(glass)\(motion.loom).id(\"\(m.id)\")"
        if let s = pressScale { member = "ZStack { \(member) }.pressScale(\(s)).onTap { }\(motion.loom)" }
        return "HStack(spacing: 0) { \(member) }.padding(leading: \(n(m.frame.minX)), top: \(n(m.frame.minY)))\(motion.loom)"
    }

    static func loom(_ members: [Member], spacing: CGFloat?, motion: Motion = .immediate, interactive: Bool = false, pressScale: CGFloat? = nil) -> String {
        let body = members.map { memberLoom($0, motion: motion, interactive: interactive, pressScale: pressScale) }.joined(separator: " ")
        let group = spacing.map { ".glassGroup(spacing: \(n($0)))" } ?? ""
        let w = Int(size.width), h = Int(size.height)
        return "ZStack(alignment: .topLeading) { HStack(spacing: 0) { \(stripesLoom(size)) } ZStack(alignment: .topLeading) { \(body) }.frame(width: \(w), height: \(h))\(group) }.frame(width: \(w), height: \(h)).background(.card)"
    }

    static func animatedLoom(_ from: [Member], _ to: [Member], spacing: CGFloat, motion: Motion, final: [Member]? = nil) -> (String, String) {
        let decls = final == nil ? "state m = false" : "state m = false\nstate interrupted = false"
        let finalFrames = Dictionary(uniqueKeysWithValues: (final ?? []).map { ($0.id, $0.frame) })
        let body = zip(from, to).map { a, b -> String in
            func coordinate(_ read: (NSRect) -> CGFloat) -> String {
                let first = "m ? \(n(read(b.frame))) : \(n(read(a.frame)))"
                guard let finalFrame = finalFrames[a.id] else { return first }
                return "interrupted ? \(n(read(finalFrame))) : (\(first))"
            }
            let curve = motion.forMember(a.id)
            let member = "ZStack {}.frame(width: \(coordinate(\.width)), height: \(coordinate(\.height))).glass(radius: 20, tint: \"card@0.4\")\(curve.loom).id(\"\(a.id)\")"
            return "HStack(spacing: 0) { \(member) }.padding(leading: \(coordinate(\.minX)), top: \(coordinate(\.minY)))\(curve.loom)"
        }.joined(separator: " ")
        let wd = Int(size.width), ht = Int(size.height)
        return (decls, "ZStack(alignment: .topLeading) { HStack(spacing: 0) { \(stripesLoom(size)) } ZStack(alignment: .topLeading) { \(body) }.frame(width: \(wd), height: \(ht)).glassGroup(spacing: \(n(spacing))) }.frame(width: \(wd), height: \(ht)).background(.card)")
    }

    static let separate = [Member(id: "a", frame: NSRect(x: 12, y: 40, width: 40, height: 40), icon: "lab.plus.accent"), Member(id: "t", frame: NSRect(x: 62, y: 40, width: 196, height: 40)), Member(id: "v", frame: NSRect(x: 268, y: 40, width: 40, height: 40))]
    static let touching = [Member(id: "a", frame: NSRect(x: 12, y: 40, width: 40, height: 40)), Member(id: "t", frame: NSRect(x: 56, y: 40, width: 208, height: 40)), Member(id: "v", frame: NSRect(x: 268, y: 40, width: 40, height: 40))]
    static let infield = [Member(id: "a", frame: NSRect(x: 12, y: 40, width: 40, height: 40)), Member(id: "t", frame: NSRect(x: 62, y: 40, width: 246, height: 40)), Member(id: "v", frame: NSRect(x: 264, y: 40, width: 40, height: 40))]
    static let threeInOne = ["a", "t", "v"].map { Member(id: $0, frame: NSRect(x: 12, y: 40, width: 296, height: 40)) }
    static let recording = [Member(id: "a", frame: NSRect(x: 12, y: 40, width: 40, height: 40)), Member(id: "t", frame: NSRect(x: 12, y: 40, width: 296, height: 40)), Member(id: "v", frame: NSRect(x: 286, y: 58, width: 4, height: 4))]
    static let botSquare = [Member(id: "b", frame: NSRect(x: 12, y: 40, width: 40, height: 40)), Member(id: "t", frame: NSRect(x: 102, y: 40, width: 206, height: 40))]
    static let botPill = [Member(id: "b", frame: NSRect(x: 12, y: 40, width: 80, height: 40)), Member(id: "t", frame: NSRect(x: 102, y: 40, width: 206, height: 40))]
    static let header = [Member(id: "back", frame: NSRect(x: 12, y: 12, width: 40, height: 40)), Member(id: "c", frame: NSRect(x: 62, y: 12, width: 110, height: 40)), Member(id: "r", frame: NSRect(x: 182, y: 12, width: 126, height: 40)), Member(id: "p", frame: NSRect(x: 12, y: 62, width: 296, height: 40))]
    static let headerDone = [Member(id: "back", frame: NSRect(x: 12, y: 12, width: 40, height: 40)), Member(id: "c", frame: NSRect(x: 62, y: 12, width: 196, height: 40)), Member(id: "r", frame: NSRect(x: 268, y: 12, width: 40, height: 40)), Member(id: "p", frame: NSRect(x: 12, y: 62, width: 296, height: 40))]
    static let overflow = [Member(id: "t", frame: NSRect(x: 12, y: 40, width: 296, height: 40))]

    static func still(_ name: String, _ members: [Member], spacing: CGFloat = 5) -> LabVariant {
        LabVariant(name: name, size: size, legacy: { Host(env: $0, members: members, spacing: spacing) }, loom: loom(members, spacing: spacing))
    }

    static func morph(_ name: String, _ from: [Member], _ to: [Member], _ motion: Motion) -> LabVariant {
        let from = from.map { Member(id: $0.id, frame: $0.frame) }, to = to.map { Member(id: $0.id, frame: $0.frame) }
        let (decls, body) = animatedLoom(from, to, spacing: 5, motion: motion)
        var v = LabVariant(name: name, size: size, legacy: { Host(env: $0, members: from, spacing: 5) }, loom: body)
        v.decls = decls
        v.legacyChange = { ($0 as? Host)?.place(to, motion) }
        v.loomChange = ["m": .bool(true)]
        v.animate = .change
        v.animDuration = motion.duration
        return v
    }

    static func interruption() -> LabVariant {
        let from = separate.map { Member(id: $0.id, frame: $0.frame) }
        let middle = from.map { $0.id == "t" ? Member(id: $0.id, frame: NSRect(x: 62, y: 40, width: 216, height: 40)) : $0 }
        let end = from.map { $0.id == "t" ? Member(id: $0.id, frame: NSRect(x: 62, y: 40, width: 246, height: 40)) : $0 }
        let motion = Motion.easeOut(0.22)
        let pause = 0.1
        let (decls, body) = animatedLoom(from, middle, spacing: 5, motion: motion, final: end)
        var variant = LabVariant(name: "morph-interruption", size: size, legacy: { Host(env: $0, members: from, spacing: 5) }, loom: body)
        variant.decls = decls
        variant.animate = .act(legacy: { view in
            guard let host = view as? Host else { return }
            host.place(middle, motion)
            DispatchQueue.main.asyncAfter(deadline: .now() + pause) { [weak host] in
                guard let host, let ghost = host.ghosts["t"] else { return }
                let effect = ghost.effectView!
                let layer = effect.superview === host.container.glassContent ? effect.layer : ghost.layer
                if let frame = layer?.presentation()?.frame {
                    ghost.layer?.removeAllAnimations()
                    effect.layer?.removeAllAnimations()
                    host.place([Member(id: "t", frame: frame)], .immediate)
                }
                host.place(end, motion)
            }
        }, loom: { view in
            guard let loom = view as? LoomView else { return }
            loom.runtime.set("m", .bool(true))
            loom.updateNow()
            DispatchQueue.main.asyncAfter(deadline: .now() + pause) { [weak loom] in
                loom?.runtime.set("interrupted", .bool(true))
                loom?.updateNow()
            }
        })
        variant.animDuration = pause + motion.duration
        return variant
    }

    static func drive(_ root: NSView, _ types: [NSEvent.EventType], _ points: [CGPoint], control: CGPoint) {
        guard let c = LabInputDriver.legacyControl(root, at: control) else { return }
        for (type, p) in zip(types, points) {
            guard let e = GlassScene.mouse(type, root, p) else { continue }
            switch type {
            case .leftMouseDown: c.mouseDown(with: e)
            case .leftMouseDragged: c.mouseDragged(with: e)
            default: c.mouseUp(with: e)
            }
        }
    }

    static func legacyOnly(_ types: [NSEvent.EventType], _ points: [CGPoint], control: CGPoint) -> LabInput {
        .act(legacy: { drive($0, types, points, control: control) }, loom: { drive($0, types, points, control: control) })
    }

    static let pressPoint = CGPoint(x: 32, y: 60)
    static let drags: [(String, CGPoint)] = [("right", CGPoint(x: 62, y: 64)), ("left", CGPoint(x: 2, y: 56)), ("up", CGPoint(x: 28, y: 32)), ("down", CGPoint(x: 36, y: 88))]

    static func settling(_ spring: GlassTouchEffect.SpringParameters) -> Double {
        let animation = CASpringAnimation(keyPath: "transform")
        animation.mass = spring.mass
        animation.stiffness = spring.stiffness
        animation.damping = spring.damping
        animation.initialVelocity = spring.initialVelocity
        return animation.settlingDuration
    }

    static let liftDuration = settling(GlassTouchEffect.Parameters().liftOn)
    static let releaseDuration = settling(GlassTouchEffect.Parameters().liftOff)
    static let pressScaleDuration = 0.3

    static func loomMouse(_ types: [NSEvent.EventType], _ points: [CGPoint]) -> LabInput {
        let send: (NSView) -> Void = { view in
            guard let lv = GlassScene.loomView(view) else { return }
            for (type, p) in zip(types, points) {
                guard let e = GlassScene.mouse(type, lv, p) else { continue }
                switch type {
                case .leftMouseDown: lv.mouseDown(with: e)
                case .leftMouseDragged: lv.mouseDragged(with: e)
                default: lv.mouseUp(with: e)
                }
            }
            lv.updateNow()
        }
        return .act(legacy: send, loom: send)
    }

    static let hold = LabInput.act(legacy: { _ in pump(1.5) }, loom: { _ in pump(1.5) })

    static func cardLoom(offsetX: CGFloat, grouped: Bool) -> String {
        let badge = "HStack(spacing: 0) { ZStack {}.frame(width: 44, height: 24).glass(radius: 12, tint: \"card@0.4\").id(\"badge\") }.padding(leading: 92, top: 8)"
        let offset = offsetX == 0 ? "" : ".offsetX(\(n(offsetX)))"
        let card = "ZStack(alignment: .topLeading) { \(badge) }.frame(width: 148, height: 88).glass(radius: 16, tint: \"card@0.4\").pressScale(1.1).onTap { }\(offset).id(\"card\")"
        let w = Int(size.width), h = Int(size.height)
        let group = grouped ? ".glassGroup()" : ""
        return "ZStack(alignment: .topLeading) { HStack(spacing: 0) { \(stripesLoom(size)) } ZStack(alignment: .topLeading) { HStack(spacing: 0) { \(card) }.padding(leading: 16, top: 16) }.frame(width: \(w), height: \(h))\(group) }.frame(width: \(w), height: \(h)).background(.card)"
    }

    static func cardView(offsetX: CGFloat) -> (LabEnv) -> NSView {
        { env in
            guard let doc = try? LabLoom.compile(cardLoom(offsetX: offsetX, grouped: false)) else { return NSView(frame: NSRect(origin: .zero, size: size)) }
            let view = LabLoom.make(doc, env: env, size: size, state: [:])
            view.updateNow()
            return view
        }
    }

    static func cardVariants(_ name: String, offsetX: CGFloat) -> [LabVariant] {
        let c = CGPoint(x: 90 + offsetX, y: 60)
        let legacy = cardView(offsetX: offsetX)
        let loom = cardLoom(offsetX: offsetX, grouped: true)
        var lift = LabVariant(name: name, size: size, legacy: legacy, loom: loom, animate: loomMouse([.leftMouseDown], [c]))
        lift.animDuration = pressScaleDuration
        let held = LabVariant(name: "\(name)-held", size: size, legacy: legacy, loom: loom, inputs: [loomMouse([.leftMouseDown], [c]), hold])
        var release = LabVariant(name: "\(name)-release", size: size, legacy: legacy, loom: loom, inputs: [loomMouse([.leftMouseDown], [c]), hold], animate: loomMouse([.leftMouseUp], [c]))
        release.animDuration = pressScaleDuration
        return [lift, held, release]
    }

    static func blurVariants(_ pressLoom: String) -> [LabVariant] {
        let c = pressPoint
        let legacy: (LabEnv) -> NSView = { Host(env: $0, members: separate, spacing: 5) }
        let held = LabVariant(name: "press-blur", size: size, legacy: legacy, loom: pressLoom, inputs: [GlassScene.mouseInput(.leftMouseDown, [c]), hold])
        var lift = LabVariant(name: "press-blur-lift", size: size, legacy: legacy, loom: pressLoom, animate: GlassScene.mouseInput(.leftMouseDown, [c]))
        lift.animDuration = liftDuration
        let (name, to) = drags[0]
        var release = LabVariant(name: "press-blur-stretch-\(name)-release", size: size, legacy: legacy, loom: pressLoom, inputs: [GlassScene.mouseInput(.leftMouseDragged, [c, to], first: .leftMouseDown)], animate: GlassScene.mouseInput(.leftMouseUp, [to], control: c))
        release.animDuration = releaseDuration
        return [held, lift, release]
    }

    static func pressCycle(_ pressLoom: String) -> LabVariant {
        let c = pressPoint
        let to = drags[0].1
        var v = LabVariant(name: "press-cycle", size: size, legacy: { Host(env: $0, members: separate, spacing: 5) }, loom: pressLoom)
        v.perfLegacyUpdate = { root in drive(root, [.leftMouseDown, .leftMouseDragged, .leftMouseUp], [c, to, to], control: c) }
        v.perfLoomAction = { lv in
            var y: CGFloat = 0
            while y + size.height <= lv.bounds.height + 0.5 {
                var x: CGFloat = 0
                while x + size.width <= lv.bounds.width + 0.5 {
                    let steps: [(NSEvent.EventType, CGPoint)] = [(.leftMouseDown, c), (.leftMouseDragged, to), (.leftMouseUp, to)]
                    for (type, p) in steps {
                        guard let e = GlassScene.mouse(type, lv, CGPoint(x: x + p.x, y: y + p.y)) else { continue }
                        switch type {
                        case .leftMouseDown: lv.mouseDown(with: e)
                        case .leftMouseDragged: lv.mouseDragged(with: e)
                        default: lv.mouseUp(with: e)
                        }
                    }
                    x += size.width
                }
                y += size.height
            }
            lv.updateNow()
        }
        return v
    }

    static func legacyFloors() -> [LabVariant] {
        let c = pressPoint
        let host: (LabEnv) -> NSView = { Host(env: $0, members: separate, spacing: 5) }
        func ll(_ name: String, inputs: [LabInput], animate: LabInput? = nil, duration: Double? = nil, legacy: ((LabEnv) -> NSView)? = nil) -> LabVariant {
            let side = legacy ?? host
            var v = LabVariant(name: "probe-ll-\(name)", size: size, legacy: side, loom: loom(separate, spacing: nil), inputs: inputs, animate: animate)
            v.animDuration = duration
            v.loomWrap = { _, env in side(env) }
            return v
        }
        var out: [LabVariant] = []
        out.append(ll("press", inputs: [legacyOnly([.leftMouseDown], [c], control: c), hold]))
        for (name, to) in drags {
            out.append(ll("press-stretch-\(name)", inputs: [legacyOnly([.leftMouseDown, .leftMouseDragged], [c, to], control: c)]))
            out.append(ll("press-stretch-\(name)-release", inputs: [legacyOnly([.leftMouseDown, .leftMouseDragged], [c, to], control: c)], animate: legacyOnly([.leftMouseUp], [to], control: c), duration: releaseDuration))
        }
        out.append(ll("press-lift", inputs: [], animate: legacyOnly([.leftMouseDown], [c], control: c), duration: liftDuration))
        out.append(ll("press-release", inputs: [legacyOnly([.leftMouseDown], [c], control: c), hold], animate: legacyOnly([.leftMouseUp], [c], control: c), duration: releaseDuration))
        out.append(ll("press-blur", inputs: [legacyOnly([.leftMouseDown], [c], control: c), hold]))
        out.append(ll("press-blur-lift", inputs: [], animate: legacyOnly([.leftMouseDown], [c], control: c), duration: liftDuration))
        let (name, to) = drags[0]
        out.append(ll("press-blur-stretch-\(name)-release", inputs: [legacyOnly([.leftMouseDown, .leftMouseDragged], [c, to], control: c)], animate: legacyOnly([.leftMouseUp], [to], control: c), duration: releaseDuration))
        for (card, offsetX) in [("pressscale-offcenter", CGFloat(0)), ("pressscale-translated", CGFloat(8))] {
            let point = CGPoint(x: 90 + offsetX, y: 60)
            let view = cardView(offsetX: offsetX)
            out.append(ll(card, inputs: [], animate: loomMouse([.leftMouseDown], [point]), duration: pressScaleDuration, legacy: view))
            out.append(ll("\(card)-held", inputs: [loomMouse([.leftMouseDown], [point]), hold], legacy: view))
            out.append(ll("\(card)-release", inputs: [loomMouse([.leftMouseDown], [point]), hold], animate: loomMouse([.leftMouseUp], [point]), duration: pressScaleDuration, legacy: view))
        }
        return out
    }

    static func probes() -> [LabVariant] {
        var out: [LabVariant] = []
        let c = pressPoint
        var p1 = LabVariant(name: "probe-sdf-press", size: size, legacy: { Host(env: $0, members: separate, spacing: 5) }, loom: loom(separate, spacing: nil), inputs: [legacyOnly([.leftMouseDown, .leftMouseDragged], [c, CGPoint(x: 62, y: 64)], control: c), .act(legacy: { _ in pump(1.5) }, loom: { _ in pump(1.5) })])
        p1.loomWrap = { _, env in Host(env: env, members: separate, spacing: 5, sdf: false) }
        out.append(p1)
        var p1s = LabVariant(name: "probe-sdf-still", size: size, legacy: { Host(env: $0, members: separate, spacing: 5) }, loom: loom(separate, spacing: nil))
        p1s.loomWrap = { _, env in Host(env: env, members: separate, spacing: 5, sdf: false) }
        out.append(p1s)

        let scaled = separate.map { m -> Member in
            guard m.id == "a" else { return m }
            let s: CGFloat = 0.9
            return Member(id: m.id, frame: NSRect(x: m.frame.midX - m.frame.width * s / 2, y: m.frame.midY - m.frame.height * s / 2, width: m.frame.width * s, height: m.frame.height * s))
        }
        let pressScaleLoom = "ZStack(alignment: .topLeading) { HStack(spacing: 0) { \(stripesLoom(size)) } ZStack(alignment: .topLeading) { \(memberLoom(separate[0], motion: .immediate, interactive: false, pressScale: 0.9)) \(memberLoom(separate[1], motion: .immediate, interactive: false, pressScale: nil)) \(memberLoom(separate[2], motion: .immediate, interactive: false, pressScale: nil)) }.frame(width: \(Int(size.width)), height: \(Int(size.height))).glassGroup(spacing: 5) }.frame(width: \(Int(size.width)), height: \(Int(size.height))).background(.card)"
        out.append(LabVariant(name: "probe-pressscale", size: size, legacy: { Host(env: $0, members: scaled, spacing: 5) }, loom: pressScaleLoom, animate: .press(c), animDuration: 0.3))

        var p3 = LabVariant(name: "probe-clip", size: size, legacy: { Host(env: $0, members: overflow, spacing: 5, containerHeight: 60) }, loom: loom(overflow, spacing: nil))
        p3.loomWrap = { _, env in Host(env: env, members: overflow, spacing: 5) }
        out.append(p3)

        var p4 = morph("probe-anim-ll", separate, threeInOne, .easeOut(0.22))
        p4.loomWrap = { _, env in Host(env: env, members: separate.map { Member(id: $0.id, frame: $0.frame) }, spacing: 5) }
        p4.loomAction = { lv in (lv.enclosingWrap as? Host)?.place(threeInOne, .easeOut(0.22)) }
        out.append(p4)

        var p4b = morph("probe-anim-ll-bot", botSquare, botPill, .easeOut(0.22))
        p4b.loomWrap = { _, env in Host(env: env, members: botSquare, spacing: 5) }
        p4b.loomAction = { lv in (lv.enclosingWrap as? Host)?.place(botPill, .easeOut(0.22)) }
        out.append(p4b)
        return out
    }

    static func variants() -> [LabVariant] {
        var out: [LabVariant] = []
        out.append(still("separate", separate))
        out.append(still("touching", touching))
        out.append(still("infield", infield))
        out.append(still("three-in-one", threeInOne))
        out.append(still("recording", recording))
        out.append(still("bot", botPill))
        out.append(still("header", header))
        out.append(still("header-done", headerDone))

        out.append(morph("morph-panel", separate, threeInOne, .easeOut(0.22)))
        out.append(morph("morph-panel-back", threeInOne, separate, .easeOut(0.22)))
        out.append(morph("morph-recording", separate, recording, .easeOut(0.22)))
        out.append(interruption())
        out.append(morph("field-merge", separate, infield, .bezier(0.5, 0.35, 1.35, 0.5, 1)))
        out.append(morph("bot-grow", botSquare, botPill, .easeOut(0.22)))
        out.append(morph("header-done-mode", header, headerDone, .easeOut(0.22)))

        let c = pressPoint
        let pressLoom = loom(separate, spacing: 5, interactive: true)
        out.append(LabVariant(name: "press", size: size, legacy: { Host(env: $0, members: separate, spacing: 5) }, loom: pressLoom, inputs: [GlassScene.mouseInput(.leftMouseDown, [c]), hold]))
        for (name, to) in drags {
            out.append(LabVariant(name: "press-stretch-\(name)", size: size, legacy: { Host(env: $0, members: separate, spacing: 5) }, loom: pressLoom, inputs: [GlassScene.mouseInput(.leftMouseDragged, [c, to], first: .leftMouseDown)]))
            var release = LabVariant(name: "press-stretch-\(name)-release", size: size, legacy: { Host(env: $0, members: separate, spacing: 5) }, loom: pressLoom, inputs: [GlassScene.mouseInput(.leftMouseDragged, [c, to], first: .leftMouseDown)], animate: GlassScene.mouseInput(.leftMouseUp, [to], control: c))
            release.animDuration = releaseDuration
            out.append(release)
        }
        var lift = LabVariant(name: "press-lift", size: size, legacy: { Host(env: $0, members: separate, spacing: 5) }, loom: pressLoom, animate: GlassScene.mouseInput(.leftMouseDown, [c]))
        lift.animDuration = liftDuration
        out.append(lift)
        var release = LabVariant(name: "press-release", size: size, legacy: { Host(env: $0, members: separate, spacing: 5) }, loom: pressLoom, inputs: [GlassScene.mouseInput(.leftMouseDown, [c]), hold], animate: GlassScene.mouseInput(.leftMouseUp, [c]))
        release.animDuration = releaseDuration
        out.append(release)
        out += blurVariants(pressLoom)
        out += cardVariants("pressscale-offcenter", offsetX: 0)
        out += cardVariants("pressscale-translated", offsetX: 8)
        out.append(pressCycle(pressLoom))

        if ProcessInfo.processInfo.environment["GLASSGROUP_PROBES"] != nil { out += probes() + legacyFloors() }
        return out.map { v in
            var v = v
            if ["header", "header-done", "header-done-mode"].contains(v.name) { v.reportNote = "lab-only composition" }
            if v.name.hasPrefix("pressscale-") || v.name.hasPrefix("probe-ll-pressscale-") { v.reportNote = "Loom without .glassGroup() as the reference" }
            let liquidGlass = !v.name.contains("press-blur")
            v.prepare = { System.liquidGlass = liquidGlass; System.blurEnabled = true }
            return v
        }
    }
}
