import AppKit
import ColorPalette
import LoomCore
@testable import LoomUI
@testable import LoomNative
@testable import TGUIKit

enum ChartsScene: LabScene {
    static let name = "charts"
    static let summary = "TGUIKit PieChartView as StoragePieChartItem sets it up vs Loom PieChart (K-019)"

    struct Slice {
        var id: Int
        var count: Int
        var color: UInt32
    }

    static let network: [Slice] = [Slice(id: 4, count: 812_000_000, color: 0x3478F6), Slice(id: 1, count: 301_000_000, color: 0x5AC8FA), Slice(id: 0, count: 120_000_000, color: 0xFF9500), Slice(id: 3, count: 64_000_000, color: 0x34C759), Slice(id: 2, count: 1, color: 0xFF2D55)]
    static let storage: [Slice] = [Slice(id: 0, count: 2_400_000_000, color: 0x5AC8FA), Slice(id: 1, count: 1_100_000_000, color: 0x3478F6), Slice(id: 2, count: 0, color: 0x34C759), Slice(id: 3, count: 640_000_000, color: 0xFF2D55), Slice(id: 4, count: 180_000_000, color: 0x5856D6), Slice(id: 5, count: 90_000_000, color: 0xAF52DE), Slice(id: 6, count: 40_000_000, color: 0xFF9500), Slice(id: 1000, count: 0, color: 0xC4C4C6)]
    static let one: [Slice] = [Slice(id: 0, count: 42, color: 0x34C759)]
    static let small: [Slice] = [Slice(id: 0, count: 960, color: 0x3478F6), Slice(id: 1, count: 40, color: 0xFF9500), Slice(id: 2, count: 39, color: 0x34C759), Slice(id: 3, count: 1, color: 0xFF2D55)]
    static let two: [Slice] = [Slice(id: 0, count: 500, color: 0x5AC8FA), Slice(id: 1, count: 500, color: 0xAF52DE)]
    static let updated: [Slice] = [Slice(id: 4, count: 412_000_000, color: 0x3478F6), Slice(id: 1, count: 501_000_000, color: 0x5AC8FA), Slice(id: 0, count: 220_000_000, color: 0xFF9500), Slice(id: 3, count: 64_000_000, color: 0x34C759), Slice(id: 2, count: 31_000_000, color: 0xFF2D55)]

    static let titles = ["Messages", "Photos", "Audio", "Files", "Videos"]

    static func badgeParts(_ slices: [Slice], _ i: Int) -> (String, String, String) {
        let total = CGFloat(slices.reduce(0) { $0 + $1.count })
        let s = slices[i]
        return (String(format: "%.02f%%", CGFloat(s.count) / total * 100), titles[s.id % titles.count], "\(s.count / 1_000_000) MB")
    }

    static func legacyItems(_ slices: [Slice], env: LabEnv? = nil) -> [PieChartView.Item] {
        slices.enumerated().map { i, s in
            var badge: NSAttributedString?
            if let env = env {
                let (p, t, z) = badgeParts(slices, i)
                let b = NSMutableAttributedString()
                _ = b.append(string: p, color: env.palette.text, font: .medium(.text))
                _ = b.append(string: "  ")
                _ = b.append(string: t, color: env.palette.text, font: .normal(.text))
                _ = b.append(string: "  ")
                _ = b.append(string: z, color: NSColor(rgb: s.color), font: .bold(.text))
                badge = b
            }
            return PieChartView.Item(id: AnyHashable(Int32(s.id)), index: i, count: s.count, color: NSColor(rgb: s.color), badge: badge, particle: nil)
        }
    }

    static func loomItems(_ slices: [Slice], badges: Bool = false, particle: String? = nil) -> String {
        "[" + slices.enumerated().map { i, s in
            var r = "\"id\": \(s.id), \"count\": \(s.count), \"color\": \"#\(String(format: "%06X", s.color))\""
            if let particle = particle { r += ", \"particle\": \"\(particle)\"" }
            if badges {
                let (p, t, z) = badgeParts(slices, i)
                r += ", \"badge\": [[\"text\": \"\(p)\", \"weight\": \"medium\"], [\"text\": \"  \"], [\"text\": \"\(t)\"], [\"text\": \"  \"], [\"text\": \"\(z)\", \"weight\": \"semibold\", \"color\": \"#\(String(format: "%06X", s.color))\"]]"
            }
            return "[" + r + "]"
        }.joined(separator: ", ") + "]"
    }

    static func loomValue(_ slices: [Slice], particle: String? = nil) -> Value {
        .list(slices.map { s in
            var r: [String: Value] = ["id": .int(s.id), "count": .int(s.count), "color": .string("#" + String(format: "%06X", s.color))]
            if let particle = particle { r["particle"] = .string(particle) }
            return .record(r)
        })
    }

    static func chart(_ root: NSView) -> PieChartView? {
        root.subviews.compactMap { $0 as? PieChartView }.first
    }

    static func legacy(_ env: LabEnv, size: NSSize, slices: [Slice], text: String, badges: Bool = false) -> NSView {
        PieChartView.reduceMotion = { true }
        PieChartLayer.reduceMotion = { true }
        if presentation.colors !== env.palette {
            updateTheme(PresentationTheme(colors: env.palette, search: presentation.search, inputTheme: presentation.inputTheme))
        }
        let container = LabCanvas(frame: NSRect(origin: .zero, size: size))
        container.wantsLayer = true
        container.layer?.backgroundColor = env.palette.background.cgColor
        let presentation = PieChartView.Presentation(strokeColor: env.palette.listBackground, strokeSize: 1, bgColor: env.palette.listBackground, totalTextColor: env.palette.text, itemTextColor: .white)
        let chart = PieChartView(frame: NSRect(origin: .zero, size: size), presentation: presentation)
        container.addSubview(chart)
        chart.update(items: legacyItems(slices, env: badges ? env : nil), dynamicText: text, animated: false)
        return container
    }

    static func loom(_ size: NSSize, items: String, text: String) -> String {
        "ZStack(alignment: .topLeading) { PieChart(\(items), text: \(text)).borderColor(.background).lineWidth(1).color(.text).tint(.white).frame(width: \(Int(size.width)), height: \(Int(size.height))) }.frame(width: \(Int(size.width)), height: \(Int(size.height))).background(.card)"
    }

    static func still(_ name: String, size: NSSize, slices: [Slice], text: String, badges: Bool = false) -> LabVariant {
        LabVariant(name: name, size: size, legacy: { legacy($0, size: size, slices: slices, text: text, badges: badges) }, loom: loom(size, items: loomItems(slices, badges: badges), text: "\"\(text)\""))
    }

    static func variants() -> [LabVariant] {
        PieChartView.reduceMotion = { true }
        PieChartLayer.reduceMotion = { true }
        let row = NSSize(width: 360, height: 200)
        var out: [LabVariant] = [
            still("network", size: row, slices: network, text: "1.2 GB"),
            still("storage", size: row, slices: storage, text: "4.4 GB"),
            still("one", size: row, slices: one, text: "42 B"),
            still("small", size: row, slices: small, text: "1 KB"),
            still("two", size: row, slices: two, text: "1000 B"),
            still("empty", size: row, slices: [Slice(id: 1000, count: 1000, color: 0xC4C4C6)], text: "Empty"),
            still("shrink", size: row, slices: network, text: "Nothing to show here"),
            still("odd", size: NSSize(width: 401, height: 200), slices: network, text: "1.2 GB"),
            still("square", size: NSSize(width: 200, height: 200), slices: storage, text: "123.4 MB"),
        ]
        out.append(contentsOf: hoverVariants(row))
        out.append(contentsOf: countVariants(row))
        var particles = LabVariant(name: "particles", size: row, legacy: { env in
            let root = legacy(env, size: row, slices: network, text: "1.2 GB")
            if let c = chart(root) {
                let image = env.images.image("lab.ring.white")
                c.update(items: legacyItems(network).map { var i = $0; i.particle = image; return i }, dynamicText: "1.2 GB", animated: false)
            }
            return root
        }, loom: loom(row, items: loomItems(network, particle: "lab.ring.white"), text: "\"1.2 GB\""))
        particles.perfLegacyUpdate = { root in chart(root)?.update(items: legacyItems(updated).map { var i = $0; i.particle = LabImages(palette: dayClassicPalette).image("lab.ring.white"); return i }, dynamicText: "1.2 GB", animated: false) }
        particles.perfLoomUpdate = ["items": loomValue(updated, particle: "lab.ring.white")]
        out.append(particles)
        var update = LabVariant(name: "update", size: row, legacy: { legacy($0, size: row, slices: network, text: "1.2 GB") }, loom: loom(row, items: "items", text: "total"), decls: "state items = \(loomItems(network))\nstate total = \"1.2 GB\"")
        update.perfLegacyUpdate = { root in chart(root)?.update(items: legacyItems(updated), dynamicText: "1.2 GB", animated: false) }
        update.perfLegacyRevert = { root in chart(root)?.update(items: legacyItems(network), dynamicText: "1.2 GB", animated: false) }
        update.perfLoomUpdate = ["items": loomValue(updated)]
        out.append(update)
        return out
    }

    static func point(_ size: NSSize, _ slices: [Slice], _ index: Int, radius: CGFloat = 70) -> CGPoint {
        let total = CGFloat(slices.reduce(0) { $0 + $1.count })
        var start = CGFloat.pi / 3
        for (i, s) in slices.enumerated() {
            let end = start + 2 * .pi * CGFloat(s.count) / total
            if i == index {
                let m = (start + end) / 2
                return CGPoint(x: (size.width / 2 + cos(m) * radius).rounded(), y: (size.height / 2 + sin(m) * radius).rounded())
            }
            start = end
        }
        return .zero
    }

    static func link(_ chart: PieChartView) -> SharedDisplayLinkDriver.LinkImpl? {
        guard let animator = Mirror(reflecting: chart).descendant("displayAnimator") as? ConstantDisplayLinkAnimator else { return nil }
        return Mirror(reflecting: animator).descendant("displayLink") as? SharedDisplayLinkDriver.LinkImpl
    }

    static func event(_ view: NSView, _ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent? {
        NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
    }

    static func move(_ p: CGPoint?, pause: Bool) -> LabInput {
        .act(legacy: { root in
            guard let chart = chart(root) else { return }
            if let p = p {
                if let e = event(chart, .mouseMoved, p) { chart.mouseMoved(with: e) }
            } else if let e = event(chart, .mouseMoved, CGPoint(x: -100, y: -100)) {
                chart.mouseExited(with: e)
            }
            if pause { link(chart)?.isPaused = true }
        }, loom: { view in
            guard let view = view as? LoomView else { return }
            if let p = p {
                if let e = event(view, .mouseMoved, p) { view.mouseMoved(with: e) }
            } else if let e = event(view, .mouseMoved, CGPoint(x: -100, y: -100)) {
                view.mouseExited(with: e)
            }
        })
    }

    static func advance(_ root: NSView, _ t: Double) -> Double {
        guard let chart = chart(root) else { return t }
        let ticks = Int((t * 120 + 0.0001).rounded(.down))
        let done = (objc_getAssociatedObject(chart, &stepsKey) as? Int) ?? 0
        if ticks > done {
            for _ in done..<ticks {
                guard let l = link(chart) else { break }
                l.isPaused = true
                l.update(1.0 / 120.0)
            }
            objc_setAssociatedObject(chart, &stepsKey, ticks, .OBJC_ASSOCIATION_RETAIN)
        }
        CATransaction.flush()
        return Double(ticks) / 120
    }

    static var stepsKey = 0

    static func hoverVariants(_ size: NSSize) -> [LabVariant] {
        let blue = point(size, network, 0), light = point(size, network, 1), orange = point(size, network, 2), green = point(size, network, 3)
        func v(_ name: String, inputs: [LabInput], animate: LabInput? = nil, badges: Bool = false) -> LabVariant {
            var x = still(name, size: size, slices: network, text: "1.2 GB", badges: badges)
            x.inputs = inputs
            x.animate = animate
            if animate != nil {
                x.legacyAdvance = advance
                x.animDuration = 0.3
            }
            return x
        }
        var run = v("hover-run", inputs: [], badges: ProcessInfo.processInfo.environment["LAB_CHART_BADGES"] != "0")
        run.perfLegacyUpdate = { root in
            guard let c = chart(root), let e = event(c, .mouseMoved, blue) else { return }
            c.mouseMoved(with: e)
        }
        run.perfLegacyRevert = { root in
            guard let c = chart(root), let e = event(c, .mouseMoved, CGPoint(x: -100, y: -100)) else { return }
            c.mouseExited(with: e)
        }
        run.perfLoomAction = { view in
            guard let view = view as? LoomView else { return }
            for l in view.renderer.pieCharts.allObjects { l.hover(blue) }
        }
        return [
            run,
            v("hover", inputs: [move(blue, pause: false)]),
            v("hover-green", inputs: [move(green, pause: false)]),
            v("hover-move", inputs: [move(blue, pause: false), move(light, pause: false)]),
            v("hover-leave", inputs: [move(orange, pause: false), move(nil, pause: false)]),
            v("hover-center", inputs: [move(CGPoint(x: size.width / 2, y: size.height / 2), pause: false)]),
            v("hover-in", inputs: [], animate: move(blue, pause: true)),
            v("hover-switch", inputs: [move(blue, pause: false)], animate: move(orange, pause: true)),
            v("hover-out", inputs: [move(light, pause: false)], animate: move(nil, pause: true)),
            v("tooltip", inputs: [move(blue, pause: false)], badges: true),
            v("tooltip-orange", inputs: [move(orange, pause: false)], badges: true),
            v("tooltip-move", inputs: [move(blue, pause: false), move(green, pause: false)], badges: true),
            v("tooltip-in", inputs: [], animate: move(light, pause: true), badges: true),
            v("tooltip-out", inputs: [move(light, pause: false)], animate: move(nil, pause: true), badges: true),
        ]
    }

    static func countDuration(_ from: [Int], _ to: [Int]) -> Double {
        var values = from
        var times = [CGFloat](repeating: 0, count: from.count)
        var active = Set(0..<from.count)
        var steps = 0
        while !active.isEmpty && steps < 1000 {
            steps += 1
            for i in active {
                let d = CGFloat(to[i] - values[i])
                times[i] += 0.016 / 3
                let r = d * PieChartLayer.easeInOut(times[i])
                let c = Int(r < 0 ? floor(r) : ceil(r))
                if c == 0 { active.remove(i) } else { values[i] += c }
            }
        }
        return Double(steps - 1) / 60
    }

    static func countVariants(_ size: NSSize) -> [LabVariant] {
        func updateTo(_ slices: [Slice], pause: Bool = true) -> (NSView) -> Void {
            { root in
                PieChartView.reduceMotion = { false }
                PieChartLayer.reduceMotion = { false }
                guard let chart = chart(root) else { return }
                chart.update(items: legacyItems(slices), dynamicText: "1.2 GB", animated: true)
                if pause { link(chart)?.isPaused = true }
            }
        }
        var countup = LabVariant(name: "countup", size: size, legacy: { legacy($0, size: size, slices: network, text: "1.2 GB") }, loom: loom(size, items: "items", text: "\"1.2 GB\""), decls: "state items = \(loomItems(network))")
        countup.perfLegacyUpdate = updateTo(updated)
        countup.perfLoomUpdate = ["items": loomValue(updated)]
        countup.animate = .update
        countup.legacyAdvance = advance
        countup.animDuration = countDuration(network.map { $0.count }, updated.map { $0.count })
        var intro = LabVariant(name: "intro", size: size, legacy: { legacy($0, size: size, slices: [], text: "1.2 GB") }, loom: loom(size, items: "items", text: "\"1.2 GB\""), decls: "state items = []")
        intro.perfLegacyUpdate = updateTo(network)
        intro.perfLoomUpdate = ["items": loomValue(network)]
        intro.animate = .update
        intro.legacyAdvance = advance
        let mean = network.reduce(0) { $0 + $1.count } / network.count
        intro.animDuration = countDuration(network.map { _ in mean }, network.map { $0.count })
        var run = countup
        run.name = "countup-run"
        run.animate = nil
        run.legacyAdvance = nil
        run.perfLegacyUpdate = updateTo(updated, pause: false)
        run.perfLegacyRevert = updateTo(network, pause: false)
        let loomRun = run.perfLoomUpdate ?? [:]
        run.perfLoomUpdate = nil
        run.perfLoomAction = { view in
            PieChartLayer.reduceMotion = { false }
            for (k, value) in loomRun { view.runtime.set(k, value) }
        }
        return [countup, intro, run]
    }
}
