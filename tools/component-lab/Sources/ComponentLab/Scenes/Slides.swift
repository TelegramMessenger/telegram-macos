import AppKit
import ColorPalette
import LoomCore
import LoomUI
import TGUIKit

enum SlidesScene: LabScene {
    static let name = "slides"
    static let summary = "TGUIKit SliderView (Premium features, Instant View slideshow) vs a Loom ZStack with contentTransition and page dots (K-017)"

    final class Slide: View, SlideViewProtocol {
        func willAppear() {}
        func willDisappear() {}
    }

    final class Host: NSView {
        override var isFlipped: Bool { true }
        var slider: SliderView?
    }

    static let tokens = ["accent", "redUI", "green", "orange", "purple", "pink", "indigo", "teal", "yellow", "grayIcon"]

    static func color(_ p: ColorPalette, _ i: Int) -> NSColor {
        [p.accent, p.redUI, p.greenUI, NSColor(0xff9500), NSColor(0xaf52de), NSColor(0xff2d55), NSColor(0x5856d6), NSColor(0x30b0c7), NSColor(0xffcc00), p.grayIcon][i % 10]
    }

    static let w: CGFloat = 300, h: CGFloat = 180

    static func legacy(count: Int, page: Int, colors: Bool, size: NSSize) -> (LabEnv) -> NSView {
        { env in
            let host = Host(frame: NSRect(origin: .zero, size: size))
            host.wantsLayer = true
            host.layer?.backgroundColor = env.palette.listBackground.cgColor
            let s = SliderView(frame: NSRect(x: 20, y: 20, width: w, height: h))
            s.moveOnTime = false
            if colors {
                s.normalColor = env.palette.grayIcon
                s.highlightColor = env.palette.accent
            }
            for i in 0..<count {
                let v = Slide(frame: NSRect(x: 0, y: 0, width: w, height: h))
                v.backgroundColor = color(env.palette, i)
                let inner = View(frame: NSRect(x: 30 + CGFloat(i) * 10, y: 30, width: 80, height: 60))
                inner.backgroundColor = env.palette.background
                v.addSubview(inner)
                s.addSlide(v)
            }
            if page > 0 { s.displaySlide(at: page, animated: false) }
            host.addSubview(s)
            host.slider = s
            s.layoutSubtreeIfNeeded()
            return host
        }
    }

    static func loom(count: Int, colors: Bool, size: NSSize) -> String {
        var branches = ""
        for i in 0..<count {
            branches += " if page == \(i) { ZStack(alignment: .topLeading) { Rect().background(.\(tokens[i % 10])).frame(width: \(Int(w)), height: \(Int(h))) Rect().background(.card).frame(width: 80, height: 60).offset(x: \(30 + i * 10), y: 30) }.id(\"slide\(i)\") }"
        }
        let on = colors ? "accent" : "white"
        let off = colors ? "grayIcon" : "#ffffff80"
        return "VStack(spacing: 0, alignment: .leading) { Slideshow(page: page, count: \(count), dir: dir, width: \(Int(w)), height: \(Int(h)), on: \"\(on)\", off: \"\(off)\") { \(branches) } Spacer() }.padding(leading: 20, top: 20).frame(width: \(Int(size.width)), height: \(Int(size.height))).background(.background)"
    }

    static func variant(_ name: String, count: Int = 3, page: Int = 0, colors: Bool = false) -> LabVariant {
        let size = NSSize(width: w + 40, height: h + 40)
        return LabVariant(name: name, size: size, legacy: legacy(count: count, page: page, colors: colors, size: size), loom: loom(count: count, colors: colors, size: size), decls: "state page = \(page)\nstate dir = \"fade\"")
    }

    static func go(_ v: LabVariant, next: Bool) -> LabVariant {
        var v = v
        v.animate = .change
        let move: (NSView, Bool) -> Void = { root, animated in
            guard let s = (root as? Host)?.slider else { return }
            next ? s.next(animated: animated) : s.prev(animated: animated)
        }
        v.legacyChange = { move($0, true) }
        return v
    }

    static func step(_ v: LabVariant, to page: Int, forward: Bool, dir: String) -> LabVariant {
        var v = go(v, next: forward)
        v.loomChange = ["page": .int(page), "dir": .string(dir)]
        v.perfLegacyUpdate = { root in
            guard let s = (root as? Host)?.slider else { return }
            forward ? s.next(animated: false) : s.prev(animated: false)
            root.layoutSubtreeIfNeeded()
        }
        v.perfLoomUpdate = ["page": .int(page), "dir": .string(dir)]
        return v
    }

    static func jump(_ v: LabVariant, to page: Int) -> LabVariant {
        var v = v
        v.animate = .change
        let move: (NSView, Bool) -> Void = { root, animated in
            guard let s = (root as? Host)?.slider else { return }
            s.transitionStyle = .pushHorizontalFromRight
            s.displaySlide(at: page, animated: animated)
        }
        v.legacyChange = { move($0, true) }
        v.loomChange = ["page": .int(page), "dir": .string("pushFromRight")]
        v.perfLegacyUpdate = { root in
            move(root, false)
            root.layoutSubtreeIfNeeded()
        }
        v.perfLoomUpdate = ["page": .int(page), "dir": .string("pushFromRight")]
        return v
    }

    static func variants() -> [LabVariant] {
        [
            variant("three-0"),
            variant("three-2", page: 2),
            variant("colors-1", page: 1, colors: true),
            variant("one", count: 1),
            step(variant("next"), to: 1, forward: true, dir: "pushFromRight"),
            step(variant("prev", page: 1), to: 0, forward: false, dir: "pushFromLeft"),
            step(variant("wrap", page: 2), to: 0, forward: true, dir: "pushFromLeft"),
            variant("many-5", count: 10, page: 5),
            step(variant("many-next", count: 10, page: 5), to: 6, forward: true, dir: "pushFromRight"),
            step(variant("many-prev", count: 10, page: 5), to: 4, forward: false, dir: "pushFromLeft"),
            jump(variant("many-jump", count: 10, page: 5), to: 8),
        ]
    }
}
