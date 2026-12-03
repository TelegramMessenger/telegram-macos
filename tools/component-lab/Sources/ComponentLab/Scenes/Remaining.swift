import AppKit
import ColorPalette
import LoomCore
import TGUIKit

enum RemainingScene: LabScene {
    static let name = "remaining"
    static let summary = "TGUIKit LoginErrorStateView, SeparatorView, SImageView and NinePathImage vs the prelude ErrorLabel, TextSeparator and Image(…).contentMode(\"slice …\") (K-023)"

    static let errorSize = NSSize(width: 300, height: 40)
    static let separatorSize = NSSize(width: 300, height: 40)

    final class ErrorHost: NSView {
        override var isFlipped: Bool { true }
        let label = LoginErrorStateView()
        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            addSubview(label)
        }
        required init?(coder: NSCoder) { fatalError() }
        func set(_ text: String?) {
            label.state.set(text.map { .error($0) } ?? .normal)
            label.centerX(y: 10)
        }
    }

    static func errorHost(_ text: String?) -> (LabEnv) -> NSView {
        { _ in
            let host = ErrorHost(frame: NSRect(origin: .zero, size: errorSize))
            host.set(text)
            return host
        }
    }

    static let errorLoom = "ZStack(alignment: .top) { ErrorLabel(text: error, shown: shown) }.padding(top: 10).frame(width: 300, height: 40).background(.card)"

    static func errorDecls(_ text: String, shown: Bool) -> String {
        "state error = \"\(text)\"\nstate shown = \(shown)"
    }

    static func separatorHost(_ text: String, width: CGFloat = 300) -> (LabEnv) -> NSView {
        { env in
            updateTheme(PresentationTheme(colors: env.palette, search: presentation.search, inputTheme: presentation.inputTheme))
            let canvas = LabCanvas(frame: NSRect(origin: .zero, size: separatorSize))
            canvas.wantsLayer = true
            let view = SeparatorView(frame: NSRect(x: 0, y: 0, width: width, height: 40), text: text)
            canvas.addSubview(view)
            return canvas
        }
    }

    static func separatorLoom() -> String {
        "ZStack(alignment: .top) { TextSeparator(text: text) }.frame(width: 300, height: 40).background(.card)"
    }

    static let sliceSize = NSSize(width: 300, height: 80)

    static func sliceImage(_ palette: ColorPalette) -> CGImage? {
        let w = 30, h = 24, scale = 2
        guard let ctx = CGContext(data: nil, width: w * scale, height: h * scale, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        ctx.setFillColor(palette.accent.cgColor)
        ctx.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: 30, height: 24), cornerWidth: 6, cornerHeight: 6, transform: nil))
        ctx.fillPath()
        ctx.setFillColor(palette.redUI.cgColor)
        ctx.fill(CGRect(x: 1, y: 21, width: 2, height: 2))
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(x: 26, y: 1, width: 2, height: 2))
        return ctx.makeImage()
    }

    struct Slice {
        var name: String
        var frame: NSRect
        var insets: NSEdgeInsets
        var mode: String { "slice \(Int(insets.top)) \(Int(insets.left)) \(Int(insets.bottom)) \(Int(insets.right))" }
    }

    static func sliceHost(_ c: Slice, nine: Bool) -> (LabEnv) -> NSView {
        { env in
            let canvas = LabCanvas(frame: NSRect(origin: .zero, size: sliceSize))
            canvas.wantsLayer = true
            guard let image = env.images.image("lab.slice") else { return canvas }
            if nine {
                let view = NinePathImage(frame: c.frame)
                view.image = NSImage(cgImage: image, size: NSSize(width: 30, height: 24))
                view.capInsets = c.insets
                canvas.addSubview(view)
            } else {
                let view = SImageView()
                view.frame = c.frame
                view.data = (image, c.insets)
                canvas.addSubview(view)
            }
            return canvas
        }
    }

    static func sliceLoom(_ c: Slice, nine: Bool) -> String {
        let mode = nine ? c.mode.replacingOccurrences(of: "slice", with: "nine") : c.mode
        let x = Int(c.frame.minX), y = Int(c.frame.minY)
        return "ZStack(alignment: .topLeading) { Image(\"lab.slice\").padding(leading: \(x), top: \(y)).frame(width: w + \(x), height: \(Int(c.frame.height) + y)).contentMode(\"\(mode)\") }.frame(width: 300, height: 80).background(.card)"
    }

    static let radialSize = NSSize(width: 300, height: 120)

    struct Radial {
        var name: String
        var frame: NSRect
        var radius: CGFloat
        var colors: [UInt32]
    }

    static func hex(_ c: UInt32) -> String { String(format: "#%06x", c) }

    static func radialHost(_ r: Radial, colors: [UInt32]) -> (LabEnv) -> NSView {
        { _ in
            let canvas = LabCanvas(frame: NSRect(origin: .zero, size: radialSize))
            canvas.wantsLayer = true
            let view = RadialGradientView(frame: r.frame)
            view.colors = colors.map { NSColor(rgb: $0) }
            if r.radius > 0 {
                view.layer?.cornerRadius = r.radius
                view.layer?.masksToBounds = true
            }
            canvas.addSubview(view)
            return canvas
        }
    }

    static func radialLoom(_ r: Radial) -> String {
        let corner = r.radius > 0 ? ".cornerRadius(\(Int(r.radius)))" : ""
        return "ZStack(alignment: .topLeading) { VStack(spacing: 0) { Rect().gradient(colors: [c1, c2], type: \"radial\")\(corner).frame(width: \(Int(r.frame.width)), height: \(Int(r.frame.height))) }.padding(leading: \(Int(r.frame.minX)), top: \(Int(r.frame.minY))) }.frame(width: 300, height: 120).background(.card)"
    }

    static func radialDecls(_ colors: [UInt32]) -> String {
        "state c1 = \"\(hex(colors[0]))\"\nstate c2 = \"\(hex(colors[1]))\""
    }

    static func radialVariants() -> [LabVariant] {
        let all = [
            Radial(name: "auction", frame: NSRect(x: 0, y: 0, width: 300, height: 120), radius: 0, colors: [0x5b8bd9, 0x2c3f73]),
            Radial(name: "fill", frame: NSRect(x: 130, y: 40, width: 40, height: 40), radius: 20, colors: [0xe8a86a, 0x8a4b2a]),
            Radial(name: "dark", frame: NSRect(x: 20, y: 10, width: 200, height: 100), radius: 0, colors: [0x7c3aed, 0x0f0f1a]),
        ]
        let next: [UInt32] = [0x46a35e, 0x1d4a2a]
        var out: [LabVariant] = all.map { r in
            var v = LabVariant(name: "radial-\(r.name)", size: radialSize, legacy: radialHost(r, colors: r.colors), loom: radialLoom(r), decls: radialDecls(r.colors))
            v.perfLegacyUpdate = { root in (root.subviews.first as? RadialGradientView)?.colors = next.map { NSColor(rgb: $0) } }
            v.perfLegacyRevert = { root in (root.subviews.first as? RadialGradientView)?.colors = r.colors.map { NSColor(rgb: $0) } }
            v.perfLoomUpdate = ["c1": .string(hex(next[0])), "c2": .string(hex(next[1]))]
            return v
        }
        var recolor = out[0]
        recolor.name = "radial-recolor"
        recolor.animate = .change
        recolor.legacyChange = recolor.perfLegacyUpdate
        recolor.loomChange = recolor.perfLoomUpdate ?? [:]
        out.append(recolor)
        return out
    }

    static let progressSize = NSSize(width: 300, height: 160)
    static let progressFrame = NSRect(x: 90, y: 20, width: 120, height: 120)

    static func progressHost(dim: Bool, progress: Float, remote: Bool = false, opacity: CGFloat = 1) -> (LabEnv) -> NSView {
        { _ in
            let canvas = LabCanvas(frame: NSRect(origin: .zero, size: progressSize))
            canvas.wantsLayer = true
            let view = RadialProgressContainerView(theme: RadialProgressTheme(backgroundColor: .clear, foregroundColor: .white, icon: nil))
            view.frame = progressFrame
            if !dim { view.proggressBackground.backgroundColor = .clear }
            view.progress.state = remote ? .Remote : .Fetching(progress: progress, force: false)
            view.layer?.opacity = Float(opacity)
            canvas.addSubview(view)
            view.layoutSubtreeIfNeeded()
            return canvas
        }
    }

    static func progressLoom(dim: Bool) -> String {
        let back = dim ? "Rect().background(\"#00000099\").cornerRadius(60)" : ""
        return "ZStack(alignment: .topLeading) { VStack(spacing: 0) { ZStack { \(back) RadialProgress(s, progress: p, twist: true).frame(width: 40, height: 40).color(\"#ffffff\").background(\"#00000000\") }.frame(width: 120, height: 120).opacity(shown ? 1 : 0).animation(duration: 0.2, curve: \"easeOut\") }.padding(leading: 90, top: 20) }.frame(width: 300, height: 160).background(.card)"
    }

    static func progressVariants() -> [LabVariant] {
        var out: [LabVariant] = []
        for dim in [true, false] {
            out.append(LabVariant(name: "upload-\(dim ? "dim" : "clear")-remote", size: progressSize, legacy: progressHost(dim: dim, progress: 0, remote: true), loom: progressLoom(dim: dim), decls: "state s = \"remote\"\nstate p = 0.0\nstate shown = true"))
            var v = LabVariant(name: "upload-\(dim ? "dim" : "clear")", size: progressSize, legacy: progressHost(dim: dim, progress: 0.4), loom: progressLoom(dim: dim), decls: "state s = \"fetching\"\nstate p = 0.4\nstate shown = true")
            v.perfLegacyUpdate = { root in ((root.subviews.first as? RadialProgressContainerView)?.progress)?.state = .Fetching(progress: 0.7, force: false) }
            v.perfLegacyRevert = { root in ((root.subviews.first as? RadialProgressContainerView)?.progress)?.state = .Fetching(progress: 0.4, force: false) }
            v.perfLoomUpdate = ["p": .double(0.7)]
            out.append(v)
        }
        var show = LabVariant(name: "upload-show", size: progressSize, legacy: progressHost(dim: true, progress: 0, remote: true, opacity: 0), loom: progressLoom(dim: true), decls: "state s = \"remote\"\nstate p = 0.0\nstate shown = false")
        show.animate = .change
        show.legacyChange = { root in (root.subviews.first as? RadialProgressContainerView)?.change(opacity: 1, animated: true) }
        show.loomChange = ["shown": .bool(true)]
        show.perfLegacyUpdate = { root in (root.subviews.first as? RadialProgressContainerView)?.change(opacity: 1, animated: true) }
        show.perfLegacyRevert = { root in (root.subviews.first as? RadialProgressContainerView)?.change(opacity: 0, animated: false) }
        show.perfLoomUpdate = ["shown": .bool(true)]
        out.append(show)
        var hide = LabVariant(name: "upload-hide", size: progressSize, legacy: progressHost(dim: true, progress: 0, remote: true), loom: progressLoom(dim: true), decls: "state s = \"remote\"\nstate p = 0.0\nstate shown = true")
        hide.animate = .change
        hide.legacyChange = { root in (root.subviews.first as? RadialProgressContainerView)?.change(opacity: 0, animated: true) }
        hide.loomChange = ["shown": .bool(false)]
        hide.perfLegacyUpdate = hide.legacyChange
        hide.perfLegacyRevert = { root in (root.subviews.first as? RadialProgressContainerView)?.change(opacity: 1, animated: false) }
        hide.perfLoomUpdate = ["shown": .bool(false)]
        out.append(hide)
        return out
    }

    static func variants() -> [LabVariant] {
        var out: [LabVariant] = []
        for (name, text) in [("error", "Invalid code"), ("error-long", "Too many attempts, please try again later"), ("error-empty-code", "Code expired")] {
            out.append(LabVariant(name: name, size: errorSize, legacy: errorHost(text), loom: errorLoom, decls: errorDecls(text, shown: true)))
        }
        out.append(LabVariant(name: "error-hidden", size: errorSize, legacy: errorHost(nil), loom: errorLoom, decls: errorDecls("", shown: false)))

        var fadeIn = LabVariant(name: "error-show", size: errorSize, legacy: errorHost(nil), loom: errorLoom, decls: errorDecls("", shown: false))
        fadeIn.animate = .change
        fadeIn.legacyChange = { ($0 as? ErrorHost)?.set("Invalid code") }
        fadeIn.loomChange = ["error": .string("Invalid code"), "shown": .bool(true)]
        fadeIn.perfLegacyUpdate = { ($0 as? ErrorHost)?.set("Invalid code") }
        fadeIn.perfLegacyRevert = { ($0 as? ErrorHost)?.set(nil) }
        fadeIn.perfLoomUpdate = ["error": .string("Invalid code"), "shown": .bool(true)]
        out.append(fadeIn)

        var retext = LabVariant(name: "error-retext", size: errorSize, legacy: errorHost("Invalid code"), loom: errorLoom, decls: errorDecls("Invalid code", shown: true))
        retext.inputs = [.change]
        retext.legacyChange = { ($0 as? ErrorHost)?.set("Code expired") }
        retext.loomChange = ["error": .string("Code expired")]
        retext.perfLegacyUpdate = { ($0 as? ErrorHost)?.set("Code expired") }
        retext.perfLegacyRevert = { ($0 as? ErrorHost)?.set("Invalid code") }
        retext.perfLoomUpdate = ["error": .string("Code expired")]
        out.append(retext)

        var fadeOut = LabVariant(name: "error-hide", size: errorSize, legacy: errorHost("Invalid code"), loom: errorLoom, decls: errorDecls("Invalid code", shown: true))
        fadeOut.animate = .change
        fadeOut.legacyChange = { ($0 as? ErrorHost)?.set(nil) }
        fadeOut.loomChange = ["shown": .bool(false)]
        fadeOut.perfLegacyUpdate = { ($0 as? ErrorHost)?.set(nil) }
        fadeOut.perfLegacyRevert = { ($0 as? ErrorHost)?.set("Invalid code") }
        fadeOut.perfLoomUpdate = ["shown": .bool(false)]
        out.append(fadeOut)

        for (name, text) in [("separator", "or"), ("separator-long", "or use another account")] {
            var v = LabVariant(name: name, size: separatorSize, legacy: separatorHost(text), loom: separatorLoom(), decls: "state text = \"\(text)\"")
            v.perfLegacyUpdate = { ($0.subviews.first as? SeparatorView)?.update(text: "and") }
            v.perfLegacyRevert = { ($0.subviews.first as? SeparatorView)?.update(text: text) }
            v.perfLoomUpdate = ["text": .string("and")]
            out.append(v)
        }
        let slices = [
            Slice(name: "wide", frame: NSRect(x: 20, y: 10, width: 160, height: 60), insets: NSEdgeInsets(top: 8, left: 10, bottom: 12, right: 6)),
            Slice(name: "bubble", frame: NSRect(x: 20, y: 10, width: 160, height: 60), insets: NSEdgeInsets(top: 9, left: 10, bottom: 9, right: 6)),
            Slice(name: "tag", frame: NSRect(x: 20, y: 27, width: 120, height: 26), insets: NSEdgeInsets(top: 3, left: 5, bottom: 3, right: 15)),
            Slice(name: "search", frame: NSRect(x: 20, y: 28, width: 90, height: 24), insets: NSEdgeInsets(top: 0, left: 4, bottom: 0, right: 17)),
            Slice(name: "narrow", frame: NSRect(x: 40, y: 5, width: 32, height: 70), insets: NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)),
        ]
        for c in slices {
            for nine in [false, true] {
                var v = LabVariant(name: "slice-\(nine ? "nine" : "simage")-\(c.name)", size: sliceSize, legacy: sliceHost(c, nine: nine), loom: sliceLoom(c, nine: nine), decls: "state w = \(Int(c.frame.width))")
                let grown = c.frame.width + 40
                v.perfLegacyUpdate = { root in root.subviews.first?.setFrameSize(NSSize(width: grown, height: c.frame.height)) }
                v.perfLegacyRevert = { root in root.subviews.first?.setFrameSize(c.frame.size) }
                v.perfLoomUpdate = ["w": .int(Int(grown))]
                out.append(v)
                if c.name == "bubble", !nine {
                    var anim = v
                    anim.name = "slice-\(nine ? "nine" : "simage")-resize"
                    anim.loom = sliceLoom(c, nine: nine).replacingOccurrences(of: ".contentMode(", with: ".hardEdges().animation(duration: 0.2, curve: \"easeOut\").contentMode(")
                    anim.animate = .change
                    anim.legacyChange = { root in
                        guard let view = root.subviews.first else { return }
                        ContainedViewLayoutTransition.animated(duration: 0.2, curve: .easeOut).updateFrame(view: view, frame: NSRect(origin: c.frame.origin, size: NSSize(width: grown, height: c.frame.height)))
                    }
                    anim.loomChange = ["w": .int(Int(grown))]
                    out.append(anim)
                }
            }
        }
        out += radialVariants()
        out += progressVariants()
        return out
    }
}
