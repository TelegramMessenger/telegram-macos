import AppKit
import ColorPalette
import LoomCore
import LoomNativeShimmer
import TGUIKit

enum ShimmerScene: LabScene {
    static let name = "shimmer"
    static let summary = "TGUIKit ShimmerView, ShimmerLayer and ShimmerEffectView (placeholders, cutout skeletons, the static premium glare) vs ShimmerBlock, Glare and .gradient(type: \"shimmer\") (K-015); frames are phase-locked to the sweep"

    final class Host: NSView {
        override var isFlipped: Bool { true }
        var keep: [AnyObject] = []
    }

    static func host(_ env: LabEnv, _ size: NSSize, background: NSColor? = nil) -> Host {
        let host = Host(frame: NSRect(origin: .zero, size: size))
        host.wantsLayer = true
        host.layer?.backgroundColor = (background ?? env.palette.background).cgColor
        return host
    }

    static func shimmerView(_ env: LabEnv, size: NSSize, frame: NSRect, background: NSColor?, shine: NSColor? = nil, layerCorner: Bool = false, hostBackground: NSColor? = nil) -> NSView {
        let h = host(env, size, background: hostBackground)
        let v = ShimmerView()
        v.frame = frame
        if layerCorner { v.layer?.cornerRadius = frame.height / 2 }
        h.addSubview(v)
        if let shine {
            v.update(backgroundColor: background, shimmeringColor: shine, data: nil, size: frame.size, imageSize: frame.size)
        } else {
            v.update(backgroundColor: background, data: nil, size: frame.size, imageSize: frame.size)
        }
        v.updateAbsoluteRect(v.bounds, within: frame.size)
        return h
    }

    static func shimmerLayer(_ env: LabEnv, size: NSSize, frame: NSRect, shine: NSColor, hostBackground: NSColor) -> NSView {
        let h = host(env, size, background: hostBackground)
        let l = ShimmerLayer()
        l.frame = frame
        h.layer?.addSublayer(l)
        h.keep.append(l)
        l.update(backgroundColor: nil, shimmeringColor: shine, data: nil, size: frame.size, imageSize: frame.size)
        l.updateAbsoluteRect(CGRect(origin: .zero, size: frame.size), within: frame.size)
        return h
    }

    static func effectView(_ env: LabEnv, size: NSSize, frame: NSRect, within: NSRect? = nil, radius: CGFloat, horizontal: Bool, shine: CGFloat) -> NSView {
        let h = host(env, size)
        let v = ShimmerEffectView()
        v.frame = frame
        h.addSubview(v)
        if let within {
            v.updateAbsoluteRect(NSRect(x: frame.minX - within.minX, y: frame.minY - within.minY, width: frame.width, height: frame.height), within: within.size)
        } else {
            v.updateAbsoluteRect(NSRect(origin: .zero, size: frame.size), within: frame.size)
        }
        let p = env.palette
        v.update(backgroundColor: p.background, foregroundColor: p.grayBackground, shimmeringColor: p.background.withAlphaComponent(shine), shapes: [.roundedRect(rect: NSRect(origin: .zero, size: frame.size), cornerRadius: radius)], horizontal: horizontal, size: frame.size)
        return h
    }

    static func glare(_ env: LabEnv, size: NSSize, frame: NSRect, shimmerCorner: Bool) -> NSView {
        let h = host(env, size)
        let button = View(frame: frame)
        button.layer?.backgroundColor = env.palette.accent.cgColor
        button.layer?.cornerRadius = frame.height / 2
        button.layer?.masksToBounds = true
        h.addSubview(button)
        let v = ShimmerEffectView()
        v.isStatic = true
        v.isEventLess = true
        v.frame = button.bounds
        if shimmerCorner { v.layer?.cornerRadius = frame.height / 2 }
        button.addSubview(v)
        v.updateAbsoluteRect(v.bounds, within: v.frame.size)
        v.update(backgroundColor: .clear, foregroundColor: .clear, shimmeringColor: NSColor.white.withAlphaComponent(0.3), shapes: [.roundedRect(rect: v.bounds, cornerRadius: frame.height / 2)], horizontal: true, size: v.frame.size)
        return h
    }

    final class Skeleton: NSView {
        override var isFlipped: Bool { true }
        let shimmer = ShimmerEffectView()
    }

    static let rowHeight: CGFloat = 70
    static let leftInset: CGFloat = 70
    static let margin: CGFloat = 9
    static let lineHeight: CGFloat = 8
    static let titleY: CGFloat = 12

    enum Part {
        case circle(CGRect)
        case line(CGPoint, CGFloat)
        case rect(CGRect)
    }

    static func skeletonParts(_ size: NSSize) -> [Part] {
        var parts: [Part] = []
        func line(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat) {
            let width = min(width, size.width - margin - x)
            if width >= lineHeight { parts.append(.line(CGPoint(x: x, y: y), width)) }
        }
        var y: CGFloat = 0
        while y < size.height {
            parts.append(.circle(NSMakeRect(10, y + 10, 50, 50)))
            line(leftInset, y + titleY, 60)
            line(leftInset, y + floor((rowHeight - lineHeight) / 2), 120)
            line(leftInset + 130, y + floor((rowHeight - lineHeight) / 2), 60)
            line(leftInset, y + rowHeight - titleY - lineHeight, 60)
            line(size.width - margin - 30, y + margin, 30)
            parts.append(.rect(NSMakeRect(leftInset, y + rowHeight - 1, max(0, size.width - leftInset), 1)))
            y += rowHeight
        }
        return parts
    }

    static func skeleton(_ env: LabEnv, size: NSSize) -> NSView {
        let h = host(env, size)
        let v = ShimmerEffectView()
        v.frame = NSRect(origin: .zero, size: size)
        h.addSubview(v)
        v.updateAbsoluteRect(v.bounds, within: size)
        let shapes: [ShimmerEffectView.Shape] = skeletonParts(size).map {
            switch $0 {
            case let .circle(r): return .circle(r)
            case let .line(p, w): return .roundedRectLine(startPoint: p, width: w, diameter: lineHeight)
            case let .rect(r): return .rect(rect: r)
            }
        }
        let p = env.palette
        v.update(backgroundColor: p.background, foregroundColor: p.grayBackground, shimmeringColor: p.background.withAlphaComponent(0.4), shapes: shapes, horizontal: false, size: size)
        return h
    }

    static func skeletonLoom(_ size: NSSize) -> String {
        let w = Int(size.width), h = Int(size.height)
        let blocks = skeletonParts(size).map { part -> String in
            let r: CGRect, radius: CGFloat
            switch part {
            case let .circle(c): r = c; radius = c.width / 2
            case let .line(p, width): r = CGRect(x: p.x, y: p.y, width: width, height: lineHeight); radius = lineHeight / 2
            case let .rect(c): r = c; radius = 0
            }
            return "ShimmerBlock(radius: \(Int(radius)), color: \"surface\", shine: \"card@0.4\", fill: \"surface\", vertical: true, within: [\(w), \(h)], at: [\(Int(r.minX)), \(Int(r.minY))]).frame(width: \(Int(r.width)), height: \(Int(r.height))).offset(x: \(Int(r.minX)), y: \(Int(r.minY)))"
        }
        return "ZStack(alignment: .topLeading) { \(blocks.joined(separator: " ")) }.frame(width: \(w), height: \(h)).background(.card)"
    }

    static func place(_ inner: String, _ frame: NSRect, _ size: NSSize, background: String = ".card") -> String {
        "ZStack(alignment: .topLeading) { \(inner).frame(width: \(Int(frame.width)), height: \(Int(frame.height))).offset(x: \(Int(frame.minX)), y: \(Int(frame.minY))) }.frame(width: \(Int(size.width)), height: \(Int(size.height))).background(\(background))"
    }

    static func variants() -> [LabVariant] {
        let size = NSSize(width: 400, height: 80)
        let block = NSRect(x: 20, y: 28, width: 200, height: 24)
        let line = NSRect(x: 20, y: 36, width: 160, height: 8)
        let wide = NSRect(x: 10, y: 10, width: 380, height: 60)
        let pill = NSRect(x: 20, y: 34, width: 200, height: 13)
        let button = NSRect(x: 40, y: 20, width: 240, height: 40)
        let placeholder = NSRect(x: 120, y: 30, width: 120, height: 20)
        let tall = NSRect(x: 20, y: 10, width: 300, height: 60)
        let skeletonSize = NSSize(width: 400, height: 210)
        var out: [LabVariant] = [
            LabVariant(name: "block", size: size, legacy: { shimmerView($0, size: size, frame: block, background: nil) }, loom: place("ShimmerBlock()", block, size)),
            LabVariant(name: "line", size: size, legacy: { shimmerView($0, size: size, frame: line, background: nil) }, loom: place("ShimmerBlock()", line, size)),
            LabVariant(name: "wide", size: size, legacy: { shimmerView($0, size: size, frame: wide, background: nil) }, loom: place("ShimmerBlock()", wide, size)),
            LabVariant(name: "transparent", size: size, legacy: { shimmerView($0, size: size, frame: pill, background: .blackTransparent) }, loom: place("ShimmerBlock(background: \"#00000099\")", pill, size)),
            LabVariant(name: "transparent-round", size: size, legacy: { shimmerView($0, size: size, frame: pill, background: .blackTransparent, layerCorner: true) }, loom: place("ZStack { ShimmerBlock(background: \"#00000099\") }.cornerRadius(\(pill.height / 2), curve: \"continuous\").clip()", pill, size)),
            LabVariant(name: "clear", size: size, legacy: { shimmerView($0, size: size, frame: block, background: .clear) }, loom: place("ShimmerBlock(background: \"clear\")", block, size)),
            LabVariant(name: "white", size: size, legacy: { shimmerLayer($0, size: size, frame: tall, shine: NSColor(0xffffff, 0.3), hostBackground: .black) }, loom: place("ShimmerBlock(shine: \"#ffffff@0.3\")", tall, size, background: "\"#000000\"")),
            LabVariant(name: "placeholder", size: size, legacy: { effectView($0, size: size, frame: placeholder, within: NSRect(origin: .zero, size: size), radius: placeholder.height / 2, horizontal: true, shine: 0.6) }, loom: place("ShimmerBlock(radius: \(Int(placeholder.height / 2)), background: \"card\", color: \"surface\", shine: \"card@0.6\", within: [\(Int(size.width)), \(Int(size.height))], at: [\(Int(placeholder.minX)), \(Int(placeholder.minY))])", placeholder, size)),
            LabVariant(name: "vertical", size: size, legacy: { effectView($0, size: size, frame: tall, radius: 8, horizontal: false, shine: 0.4) }, loom: place("ShimmerBlock(radius: 8, background: \"card\", color: \"surface\", shine: \"card@0.4\", vertical: true)", tall, size)),
            LabVariant(name: "glare", size: size, legacy: { glare($0, size: size, frame: button, shimmerCorner: false) }, loom: place("ZStack { Glare() }.background(.accent).cornerRadius(\(Int(button.height / 2)), curve: \"continuous\").clip()", button, size)),
            LabVariant(name: "glare-round", size: size, legacy: { glare($0, size: size, frame: button, shimmerCorner: true) }, loom: place("ZStack { Glare(radius: \(Int(button.height / 2)), curve: \"continuous\") }.background(.accent).cornerRadius(\(Int(button.height / 2)), curve: \"continuous\").clip()", button, size)),
            LabVariant(name: "skeleton", size: skeletonSize, legacy: { skeleton($0, size: skeletonSize) }, loom: skeletonLoom(skeletonSize)),
        ]
        var resize = LabVariant(name: "block-resize", size: size, legacy: { shimmerView($0, size: size, frame: block, background: nil) }, loom: place("ShimmerBlock()", block, size).replacingOccurrences(of: "width: \(Int(block.width))", with: "width: w"), decls: "state w = \(Int(block.width))")
        func resized(_ width: CGFloat) -> (NSView) -> Void {
            return { root in
                guard let v = root.subviews.first as? ShimmerView else { return }
                let frame = NSRect(x: block.minX, y: block.minY, width: width, height: block.height)
                v.frame = frame
                v.update(backgroundColor: nil, data: nil, size: frame.size, imageSize: frame.size)
                v.updateAbsoluteRect(v.bounds, within: frame.size)
            }
        }
        resize.perfLegacyUpdate = resized(260)
        resize.perfLegacyRevert = resized(block.width)
        resize.perfLoomUpdate = ["w": .int(260)]
        resize.legacyChange = resized(260)
        resize.loomChange = ["w": .int(260)]
        resize.inputs = [.change]
        out.append(resize)
        for i in out.indices {
            out[i].phaseKey = "shimmer"
            out[i].animate = LabInput.none
            out[i].animDuration = out[i].name.hasPrefix("glare") ? 0.7 : 1.5
        }
        return out
    }
}
