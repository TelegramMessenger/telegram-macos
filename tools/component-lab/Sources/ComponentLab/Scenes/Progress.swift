import AppKit
import ColorPalette
import LoomCore
import LoomUI
import TGUIKit

enum ProgressScene: LabScene {
    static let name = "progress"
    static let summary = "TGUIKit RadialProgressView, InfiniteProgressView and ProgressIndicator vs RadialProgress, InfiniteProgress and Spinner (K-005); animation frames are in LoomLab --progress"

    static let size = NSSize(width: 60, height: 60)

    final class Host: NSView {
        override var isFlipped: Bool { true }
        var radial: RadialProgressView?
    }

    struct Look {
        var d: CGFloat = 40
        var back: (LabEnv) -> NSColor = { _ in NSColor.black.withAlphaComponent(0.6) }
        var backLoom = ".background(\"#00000099\")"
        var fore: (LabEnv) -> NSColor = { _ in .white }
        var foreLoom = ".color(\"#ffffff\")"
        var twist = true
        var cutout = false
        var badge: CGRect?
        var icon: String?
        var iconInset = NSEdgeInsets()
        var iconOffset = ""
    }

    static let file = Look(back: { $0.palette.accent }, backLoom: ".background(.accent)", fore: { $0.palette.underSelectedColor }, foreLoom: ".color(.accentText)")

    static func legacyState(_ s: String, _ p: Float, _ env: LabEnv, _ look: Look) -> RadialProgressState {
        switch s {
        case "remote": return .Remote
        case "fetching": return .Fetching(progress: p, force: false)
        case "impossible": return .ImpossibleFetching(progress: p, force: false)
        case "play": return .Play
        case "success": return .Success
        case "icon": return .Icon(image: env.images.image(look.icon ?? "lab.plus.white")!)
        default: return .None
        }
    }

    static func radialHost(_ env: LabEnv, _ look: Look, _ s: String, _ p: Float) -> NSView {
        let host = Host(frame: NSRect(origin: .zero, size: size))
        host.wantsLayer = true
        host.layer?.backgroundColor = env.palette.background.cgColor
        let v = RadialProgressView(theme: RadialProgressTheme(backgroundColor: look.back(env), foregroundColor: look.fore(env), iconInset: look.iconInset, blendMode: look.cutout ? .clear : .normal), twist: look.twist, size: NSSize(width: look.d, height: look.d))
        v.setFrameOrigin(NSPoint(x: floor((size.width - look.d) / 2), y: floor((size.height - look.d) / 2)))
        host.addSubview(v)
        v.badge = look.badge
        v.state = legacyState(s, p, env, look)
        host.radial = v
        return host
    }

    static func radialLoom(_ look: Look, state: String, progress: String) -> String {
        var args = "progress: \(progress), twist: \(look.twist)"
        if look.cutout { args += ", cutout: true" }
        if let b = look.badge { args += ", badge: [\(Int(b.minX)), \(Int(b.minY)), \(Int(b.width)), \(Int(b.height))]" }
        if let icon = look.icon { args += ", image: \"\(icon)\"" } else { args += ", image: \"lab.plus.white\"" }
        if !look.iconOffset.isEmpty { args += ", iconOffset: \(look.iconOffset)" }
        return "RadialProgress(\(state), \(args)).frame(width: \(Int(look.d)), height: \(Int(look.d)))\(look.foreLoom)\(look.backLoom)"
    }

    static func wrap(_ body: String) -> String {
        "ZStack { \(body) }.frame(width: \(Int(size.width)), height: \(Int(size.height))).background(.card)"
    }

    static func still(_ name: String, _ look: Look, _ s: String, _ p: Float) -> LabVariant {
        LabVariant(name: name, size: size, legacy: { radialHost($0, look, s, p) }, loom: wrap(radialLoom(look, state: "\"\(s)\"", progress: "\(p)")))
    }

    static func change(_ name: String, _ look: Look, from: (String, Float), to: (String, Float)) -> LabVariant {
        var v = LabVariant(name: name, size: size, legacy: { radialHost($0, look, from.0, from.1) }, loom: radialLoom(look, state: "s", progress: "p"), decls: "state s = \"\(from.0)\"\nstate p = \(from.1)")
        v.loom = wrap(v.loom)
        v.perfLegacyUpdate = { root in
            guard let r = (root as? Host)?.radial ?? root.subviews.first(where: { $0 is RadialProgressView }) as? RadialProgressView else { return }
            r.setState(legacyState(to.0, to.1, Runner.env(dark: false), look), animated: true)
        }
        v.perfLoomUpdate = ["s": .string(to.0), "p": .double(Double(to.1))]
        return v
    }

    static func infiniteHost(_ env: LabEnv, progress: CGFloat?) -> NSView {
        let host = Host(frame: NSRect(origin: .zero, size: size))
        host.wantsLayer = true
        host.layer?.backgroundColor = env.palette.background.cgColor
        let v = InfiniteProgressView(color: env.palette.accent, lineWidth: 2)
        v.frame = NSRect(x: 15, y: 15, width: 30, height: 30)
        host.addSubview(v)
        v.progress = progress
        return host
    }

    static func spinnerHost(_ env: LabEnv, d: CGFloat = 20, inset: CGFloat = 0) -> NSView {
        let host = Host(frame: NSRect(origin: .zero, size: size))
        host.wantsLayer = true
        host.layer?.backgroundColor = env.palette.background.cgColor
        let o = floor((size.width - d) / 2)
        let v = ProgressIndicator(frame: NSRect(x: o, y: o, width: d, height: d))
        v.progressColor = env.palette.grayIcon
        v.innerInset = inset
        host.addSubview(v)
        return host
    }

    static func variants() -> [LabVariant] {
        var out: [LabVariant] = []
        let media = Look()
        var flat = media
        flat.twist = false
        out.append(still("radial-remote", media, "remote", 0))
        out.append(still("radial-play", media, "play", 0))
        out.append(still("radial-success", media, "success", 0))
        out.append(still("radial-none", media, "none", 0))
        out.append(still("radial-icon", file, "icon", 0))
        var inset = file
        inset.iconInset = NSEdgeInsets(top: 2, left: 1, bottom: 0, right: 0)
        inset.iconOffset = "[1, 2]"
        out.append(still("radial-icon-inset", inset, "icon", 0))
        out.append(still("radial-fetching", flat, "fetching", 0.4))
        out.append(still("radial-impossible", flat, "impossible", 0.65))
        var small = flat
        small.d = 20
        small.back = { _ in .clear }
        small.backLoom = ""
        small.fore = { $0.palette.accent }
        small.foreLoom = ".color(.accent)"
        out.append(still("radial-small", small, "fetching", 0.5))
        var file37 = file
        file37.d = 37
        out.append(still("radial-file37", file37, "remote", 0))
        var file30 = media
        file30.d = 30
        out.append(still("radial-play30", file30, "play", 0))
        var cut = file
        cut.cutout = true
        cut.twist = false
        out.append(still("radial-cutout-remote", cut, "remote", 0))
        out.append(still("radial-cutout-fetching", cut, "fetching", 0.55))
        out.append(still("radial-cutout-icon", cut, "icon", 0))
        var badge = flat
        badge.badge = CGRect(x: 24, y: 19, width: 22, height: 22)
        out.append(still("radial-badge", badge, "fetching", 0.6))
        out.append(change("radial-update", media, from: ("fetching", 0.3), to: ("fetching", 0.6)))
        out.append(change("radial-flow", media, from: ("remote", 0), to: ("fetching", 0.3)))
        out.append(change("radial-swap", media, from: ("fetching", 0.5), to: ("play", 0)))
        out.append(change("radial-cutout-flow", { var c = file; c.cutout = true; return c }(), from: ("remote", 0), to: ("fetching", 0.3)))
        var infinite = LabVariant(name: "infinite", size: size, legacy: { infiniteHost($0, progress: nil) }, loom: wrap("InfiniteProgress(nil, lineWidth: 2).frame(width: 30, height: 30).color(.accent)"))
        out.append(infinite)
        var determinate = LabVariant(name: "infinite-determinate", size: size, legacy: { infiniteHost($0, progress: 0.4) }, loom: wrap("InfiniteProgress(p, lineWidth: 2).frame(width: 30, height: 30).color(.accent)"), decls: "state p = 0.4")
        determinate.perfLegacyUpdate = { root in (root.subviews.first as? InfiniteProgressView)?.progress = 0.8 }
        determinate.perfLoomUpdate = ["p": .double(0.8)]
        out.append(determinate)
        var spinner = LabVariant(name: "spinner", size: size, legacy: { spinnerHost($0) }, loom: wrap("Spinner().frame(width: 20, height: 20).color(.grayIcon)"))
        out.append(spinner)
        for d in [10, 30, 40] {
            out.append(LabVariant(name: "spinner-\(d)", size: size, legacy: { spinnerHost($0, d: CGFloat(d)) }, loom: wrap("Spinner().frame(width: \(d), height: \(d)).color(.grayIcon)")))
        }
        out.append(LabVariant(name: "spinner-inset", size: size, legacy: { spinnerHost($0, d: 30, inset: 6) }, loom: wrap("Spinner().frame(width: 30, height: 30).padding(3).color(.grayIcon)")))
        return out
    }
}
