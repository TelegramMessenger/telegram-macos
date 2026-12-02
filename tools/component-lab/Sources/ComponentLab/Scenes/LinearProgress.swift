import AppKit
import ColorPalette
import LoomCompiler
import LoomCore
import LoomTelegram
@testable import LoomUI
import TGUIKit

enum LinearProgressScene: LabScene {
    static let name = "linear"
    static let summary = "TGUIKit LinearProgressControl as its call sites configure it vs Slider(lineWidth:).linear([...]) (K-029)"

    struct Config {
        var height: CGFloat
        var frameHeight: CGFloat
        var width: CGFloat = 260
        var progress: CGFloat
        var align: LinearProgressAlignment = .bottom
        var round = false
        var radius: CGFloat?
        var layerRadius: CGFloat = 0
        var minimum = false
        var fetching: CGFloat = 0
        var fetchingColor: String?
        var ranges: [ClosedRange<CGFloat>] = []
        var preview: CGFloat?
        var previewColor: String?
        var container: String?
        var tint = "accent"
        var scrubber = false
        var interactive = false
        var hover: String?
        var dark = false
        var size: NSSize { NSSize(width: width + 40, height: frameHeight + 40) }
    }

    static func color(_ token: String, _ p: ColorPalette) -> NSColor {
        let parts = token.split(separator: "@")
        let base: NSColor
        switch parts[0] {
        case "accent": base = p.accent
        case "white": base = .white
        case "text": base = p.text
        case "grayIcon": base = p.grayIcon
        case "grayBackground": base = NSColor.grayBackground
        case "grayText": base = p.grayText
        case "red": base = p.redUI
        default: base = p.accent
        }
        return parts.count > 1 ? base.withAlphaComponent(CGFloat(Double(parts[1]) ?? 1)) : base
    }

    static func loomColor(_ token: String) -> String {
        let parts = token.split(separator: "@")
        let name: String
        switch parts[0] {
        case "grayBackground": name = "#f4f4f4"
        case "grayText": name = "secondary"
        default: name = String(parts[0])
        }
        if name.hasPrefix("#") {
            let a = parts.count > 1 ? Int(((Double(parts[1]) ?? 1) * 255).rounded()) : 255
            return "\"\(name)\(String(format: "%02x", a))\""
        }
        return parts.count > 1 ? "\"\(name)@\(parts[1])\"" : "\"\(name)\""
    }

    static func scrubberImage(_ p: ColorPalette) -> CGImage? {
        generateImage(NSMakeSize(8, 8), contextGenerator: { size, ctx in
            let rect = CGRect(origin: .zero, size: size)
            ctx.clear(rect)
            ctx.setFillColor(p.accent.cgColor)
            ctx.fillEllipse(in: rect)
        })
    }

    static func control(_ c: Config, _ env: LabEnv) -> LinearProgressControl {
        let p = env.palette
        let v = LinearProgressControl(progressHeight: c.height)
        v.frame = NSRect(x: 20, y: 20, width: c.width, height: c.frameHeight)
        v.insets = NSEdgeInsetsMake(0, 0, 0, 0)
        v.alignment = c.align
        v.hasMinumimVisibility = c.minimum
        if c.scrubber { v.scrubberImage = scrubberImage(p) }
        if let r = c.radius { v.cornerRadius = r }
        v.layer?.cornerRadius = c.layerRadius
        v.roundCorners = c.round
        if let f = c.fetchingColor { v.fetchingColor = color(f, p) }
        if let f = c.container { v.containerBackground = color(f, p) }
        if let f = c.previewColor { v.previewColor = color(f, p) }
        v.style = ControlStyle(foregroundColor: color(c.tint, p), backgroundColor: .clear, highlightColor: c.hover.map { color($0, p) } ?? .clear)
        v.userInteractionEnabled = c.interactive
        if c.interactive { v.onUserChanged = { _ in } }
        v.set(progress: c.progress)
        if c.fetching > 0 { v.set(fetchingProgress: c.fetching) }
        if !c.ranges.isEmpty { v.set(fetchingProgressRanges: c.ranges.map { $0.lowerBound ..< $0.upperBound }, animated: false) }
        v.previewProgress = c.preview
        return v
    }

    final class Host: NSView {
        override var isFlipped: Bool { true }
        var control: LinearProgressControl?
    }

    static func legacy(_ c: Config) -> (LabEnv) -> NSView {
        { env in
            let host = Host(frame: NSRect(origin: .zero, size: c.size))
            host.wantsLayer = true
            host.layer?.backgroundColor = (c.dark ? NSColor.black : env.palette.background).cgColor
            let v = control(c, env)
            host.addSubview(v)
            host.control = v
            v.needsLayout = true
            host.layoutSubtreeIfNeeded()
            return host
        }
    }

    static func record(_ c: Config) -> String {
        var f: [String] = []
        f.append("\"align\": \"\(c.align == .center ? "center" : c.align == .top ? "top" : "bottom")\"")
        if c.round { f.append("\"round\": true") }
        if let r = c.radius { f.append("\"radius\": \(r)") }
        if c.minimum { f.append("\"minimum\": true") }
        if c.fetching > 0 { f.append("\"fetching\": \(c.fetching)") }
        if let x = c.fetchingColor { f.append("\"fetchingColor\": \(loomColor(x))") }
        if !c.ranges.isEmpty { f.append("\"ranges\": [" + c.ranges.map { "[\($0.lowerBound), \($0.upperBound)]" }.joined(separator: ", ") + "]") }
        if let x = c.preview { f.append("\"preview\": \(x)") }
        if let x = c.previewColor { f.append("\"previewColor\": \(loomColor(x))") }
        if c.scrubber { f.append("\"scrubber\": \"lab.scrubber\"") }
        return "[" + f.joined(separator: ", ") + "]"
    }

    static func loom(_ c: Config) -> String {
        let radius = c.radius ?? c.layerRadius
        var mods = ".tint(\(loomColor(c.tint)))"
        if let x = c.container { mods += ".background(\(loomColor(x)))" }
        if radius > 0 { mods += ".cornerRadius(\(radius))" }
        if let h = c.hover { mods += ".hoverColor(\(loomColor(h + "@0.2")))" }
        let change = c.interactive ? ".onChange { p = newValue }" : ""
        return "ZStack(alignment: .topLeading) { VStack(spacing: 0) { Slider(p, lineWidth: \(c.height)).linear(\(record(c)))\(mods)\(change).animation(duration: anim, curve: \"linear\").frame(width: \(Int(c.width)), height: \(c.frameHeight)) }.padding(leading: 20, top: 20) }.frame(width: \(Int(c.size.width)), height: \(Int(c.size.height))).background(\(c.dark ? "\"#000000\"" : ".card"))"
    }

    static func images(_ env: LabEnv) -> LoomImageSource? { nil }

    static func variant(_ name: String, _ c: Config) -> LabVariant {
        var v = LabVariant(name: name, size: c.size, legacy: legacy(c), loom: loom(c), decls: "state p = \(c.progress)\nstate anim = 0")
        v.loomSetup = { view in
            let palette = view.theme.isDark ? nightAccentPalette : dayClassicPalette
            let base = view.theme.images
            if let image = scrubberImage(palette) {
                view.theme.images = { $0 == "lab.scrubber" ? image : base?($0) }
            }
        }
        return v
    }

    static func animateTo(_ v: LabVariant, _ value: CGFloat, duration: Double = 0.2) -> LabVariant {
        var v = v
        v.animate = .change
        v.legacyChange = { root in (root as? Host)?.control?.set(progress: value, animated: true, duration: duration, timingFunction: .linear) }
        v.loomChange = ["anim": .double(duration), "p": .double(Double(value))]
        v.perfLegacyUpdate = { root in (root as? Host)?.control?.set(progress: value, animated: false) }
        v.perfLoomUpdate = ["p": .double(Double(value))]
        return v
    }

    static func variants() -> [LabVariant] {
        let download = Config(height: 2, frameHeight: 2, progress: 0.37)
        let poll = Config(height: 5, frameHeight: 5, progress: 0.6, round: true, minimum: true)
        let video = Config(height: 5, frameHeight: 5, progress: 0.4, align: .center, round: true, fetchingColor: "grayBackground@0.6", ranges: [0.1...0.7], container: "grayBackground@0.2", tint: "white", interactive: true, dark: true)
        let player = Config(height: 5, frameHeight: 12, progress: 0.45, align: .center, round: true, fetchingColor: "grayIcon@0.6", ranges: [0.3...0.8], container: "grayIcon@0.2", scrubber: true, interactive: true)
        let stories = Config(height: 2, frameHeight: 10, progress: 0.66, align: .center, round: true, layerRadius: 1, tint: "white", interactive: true, dark: true)
        let inline = Config(height: 2, frameHeight: 10, progress: 0.3, align: .center, round: true, radius: 0, fetchingColor: "text@0.3", ranges: [0.2...0.6], preview: 0.55, previewColor: "text@0.15", container: "grayIcon@0.2", interactive: true)
        var out: [LabVariant] = [
            variant("download", download),
            variant("download-0", Config(height: 2, frameHeight: 2, progress: 0)),
            variant("webapp", Config(height: 2, frameHeight: 2, progress: 0.82)),
            variant("export", Config(height: 6, frameHeight: 6, progress: 0.5, round: true, container: "grayText@0.2")),
            variant("poll", poll),
            variant("poll-0", Config(height: 5, frameHeight: 5, progress: 0, round: true, minimum: true)),
            variant("poll-tiny", Config(height: 5, frameHeight: 5, progress: 0.004, round: true, minimum: true)),
            variant("video", video),
            variant("video-end", Config(height: 5, frameHeight: 5, progress: 1, align: .center, round: true, fetchingColor: "grayBackground@0.6", ranges: [0.5...1], container: "grayBackground@0.2", tint: "white", interactive: true, dark: true)),
            variant("player", player),
            variant("player-0", Config(height: 5, frameHeight: 12, progress: 0, align: .center, round: true, fetchingColor: "grayIcon@0.6", container: "grayIcon@0.2", scrubber: true, interactive: true)),
            variant("player-1", Config(height: 5, frameHeight: 12, progress: 1, align: .center, round: true, fetchingColor: "grayIcon@0.6", container: "grayIcon@0.2", scrubber: true, interactive: true)),
            variant("stories", stories),
            variant("inline", inline),
            variant("top", Config(height: 3, frameHeight: 12, progress: 0.5, align: .top, container: "grayText@0.3")),
            variant("fetching", Config(height: 4, frameHeight: 4, progress: 0.2, fetching: 0.65, fetchingColor: "grayText@0.5")),
            animateTo(variant("download-animate", download), 0.8),
            animateTo(variant("poll-animate", Config(height: 5, frameHeight: 5, progress: 0.1, round: true, minimum: true)), 0.7, duration: 0.3),
            animateTo(variant("player-animate", Config(height: 5, frameHeight: 12, progress: 0.2, align: .center, round: true, fetchingColor: "grayIcon@0.6", container: "grayIcon@0.2", scrubber: true, interactive: true)), 0.6),
        ]
        var hover = variant("player-hover", Config(height: 5, frameHeight: 12, progress: 0.45, align: .center, round: true, fetchingColor: "grayIcon@0.6", container: "grayIcon@0.2", scrubber: true, interactive: true, hover: "accent"))
        hover.inputs = [.act(legacy: { root in
            guard let c = (root as? Host)?.control else { return }
            c.set(background: c.style.highlightColor.withAlphaComponent(0.2), for: .Hover)
            c.controlState = .Hover
        }, loom: { view in
            LabInputDriver.applyLoom(.hover(CGPoint(x: 150, y: 26)), view: view as! LoomView)
        })]
        out.append(hover)
        for (name, c) in [("video-playback", video), ("player-playback", player), ("stories-playback", stories)] {
            var v = variant(name, c)
            v.loom = v.loom.replacingOccurrences(of: ".tint(", with: ".playback(pb).tint(")
            v.decls += "\nstate pb = null"
            v.animate = .change
            v.legacyChange = { root in (root as? Host)?.control?.set(progress: c.progress, animated: true, duration: 10, beginTime: nil, offset: 10 * c.progress, speed: 1) }
            v.loomChange = ["pb": .record(["duration": .double(10), "offset": .double(10 * Double(c.progress)), "speed": .double(1)])]
            out.append(v)
        }
        for (name, c) in [("video-tick", video), ("player-tick", player)] {
            var v = variant(name, c)
            v.loom = v.loom.replacingOccurrences(of: ".tint(", with: ".playback(pb).tint(")
            v.decls += "\nstate pb = [\"duration\": 10, \"begin\": 1000, \"offset\": 4, \"speed\": 1]"
            let base = v.legacy
            v.legacy = { env in
                let root = base?(env) ?? NSView()
                (root as? Host)?.control?.set(progress: 0.4, animated: true, duration: 10, beginTime: 1000, offset: 4, speed: 1)
                return root
            }
            v.perfLegacyUpdate = { root in (root as? Host)?.control?.set(progress: 0.405, animated: true, duration: 10, beginTime: 1000, offset: 4.05, speed: 1) }
            v.perfLegacyRevert = { root in (root as? Host)?.control?.set(progress: 0.4, animated: true, duration: 10, beginTime: 1000, offset: 4, speed: 1) }
            v.perfLoomUpdate = ["pb": .record(["duration": .double(10), "begin": .double(1000), "offset": .double(4.05), "speed": .double(1)]), "p": .double(0.405)]
            out.append(v)
        }
        for (name, c) in [("video-live", video), ("player-live", player)] {
            let begin = CACurrentMediaTime()
            var v = variant(name, c)
            v.loom = v.loom.replacingOccurrences(of: ".tint(", with: ".playback(pb).tint(")
            v.decls += "\nstate pb = [\"duration\": 100000, \"begin\": \(begin), \"offset\": 40000, \"speed\": 1]"
            let base = v.legacy
            v.legacy = { env in
                let root = base?(env) ?? NSView()
                (root as? Host)?.control?.set(progress: 0.4, animated: true, duration: 100000, beginTime: begin, offset: 40000, speed: 1)
                return root
            }
            v.perfLegacyUpdate = { root in (root as? Host)?.control?.set(progress: 0.405, animated: true, duration: 100000, beginTime: begin, offset: 40000.05, speed: 1) }
            v.perfLegacyRevert = { root in (root as? Host)?.control?.set(progress: 0.4, animated: true, duration: 100000, beginTime: begin, offset: 40000, speed: 1) }
            v.perfLoomUpdate = ["pb": .record(["duration": .double(100000), "begin": .double(begin), "offset": .double(40000.05), "speed": .double(1)]), "p": .double(0.405)]
            out.append(v)
        }
        return out
    }

    static func scrubLog() -> Bool {
        var same = true
        for live in [false, true] {
            let c = Config(height: 5, frameHeight: 12, progress: 0.45, align: .center, round: true, fetchingColor: "grayIcon@0.6", container: "grayIcon@0.2", scrubber: true, interactive: true)
            let env = LabEnv(palette: dayClassicPalette, dark: false, images: LabImages(palette: dayClassicPalette))
            let legacySide = LabSide(origin: NSPoint(x: -3000, y: 200), size: c.size, env: env)
            let loomSide = LabSide(origin: NSPoint(x: -2500, y: 200), size: c.size, env: env)
            var legacyLog: [String] = []
            var loomLog: [String] = []
            func f(_ v: Double?) -> String { v.map { String(format: "%.4f", $0) } ?? "nil" }
            let root = legacy(c)(env)
            legacySide.install(root)
            let control = (root as! Host).control!
            control.liveScrobbling = live
            control.onUserChanged = { legacyLog.append("user \(f(Double($0)))") }
            control.onLiveScrobbling = { legacyLog.append("live \(f($0.map { Double($0) }))") }
            control.startScrobbling = { legacyLog.append("start") }
            control.endScrobbling = { legacyLog.append("end") }
            control.onHoverUpdated = { legacyLog.append("hover \(f($0.map { Double($0) }))") }
            var body = loom(c).replacingOccurrences(of: ".onChange { p = newValue }", with: ".onChange { emit(\"user\", newValue) }.onScrub { if phase == \"start\" { emit(\"start\", value) } else if phase == \"end\" { emit(\"end\", value) } else if phase == \"move\" { emit(\"live\", value) } else { emit(\"hover\", value) } }")
            if !live { body = body.replacingOccurrences(of: ".linear([", with: ".linear([\"live\": false, ") }
            let doc = try! Document(data: LoomCompiler.compile("state p = \(c.progress)\nstate anim = 0\n" + body, prelude: LoomPrelude.telegram).encoded())
            let view = LoomView(document: doc, context: LoomUIContext(theme: LabLoom.theme(env), localize: { $0 }), frame: NSRect(origin: .zero, size: c.size))
            view.onEmit = { name, args in
                let v = args.first?.asDouble
                loomLog.append(name == "start" || name == "end" ? name : "\(name) \(f(v))")
            }
            loomSide.install(view)
            view.updateNow()
            pump(0.2)
            let y = c.size.height - 20 - c.frameHeight / 2
            func event(_ type: NSEvent.EventType, _ window: NSWindow, _ x: CGFloat) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            let steps: [(String, CGFloat)] = [("move", 80), ("move", 141.5), ("down", 80), ("drag", 81), ("drag", 160.5), ("drag", 400), ("drag", 5), ("up", 242.25), ("move", 200), ("leave", 5)]
            for (step, x) in steps {
                (legacySide.window as? LabWindow)?.pointer = NSPoint(x: x, y: y)
                (loomSide.window as? LabWindow)?.pointer = NSPoint(x: x, y: y)
                let le = event(step == "down" ? .leftMouseDown : step == "drag" ? .leftMouseDragged : step == "up" ? .leftMouseUp : .mouseMoved, legacySide.window, x)
                let me = event(step == "down" ? .leftMouseDown : step == "drag" ? .leftMouseDragged : step == "up" ? .leftMouseUp : .mouseMoved, loomSide.window, x)
                switch step {
                case "down":
                    control.mouseDown(with: le)
                    view.mouseDown(with: me)
                case "drag":
                    control.mouseDragged(with: le)
                    view.mouseDragged(with: me)
                case "up":
                    control.mouseUp(with: le)
                    view.mouseUp(with: me)
                case "leave":
                    control.mouseExited(with: le)
                    view.mouseMoved(with: me)
                default:
                    control.mouseMoved(with: le)
                    view.mouseMoved(with: me)
                }
                view.updateNow()
                let match = legacyLog == loomLog
                same = same && match
                print("\(live ? "live" : "deferred") \(step) x=\(x): \(match ? "same" : "DIFFERENT") legacy [\(legacyLog.joined(separator: ", "))] loom [\(loomLog.joined(separator: ", "))]")
                legacyLog = []
                loomLog = []
            }
            legacySide.close()
            loomSide.close()
        }
        print(same ? "scrub events: same" : "scrub events: DIFFERENT")
        return same
    }
}
