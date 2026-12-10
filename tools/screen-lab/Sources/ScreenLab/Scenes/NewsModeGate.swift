import AppKit
import QuartzCore
import NewsUI
import TelegramCore
import LoomCore
@_spi(LoomBench) import LoomUI

final class NewsLabEmojiNative: NSView, LoomNativeControl {
    private(set) var chip = ""

    var view: NSView { self }
    var followsAncestorOpacity: Bool { true }
    var followsAncestorMotion: Bool { true }

    static func make(_ element: Element) -> NewsLabEmojiNative? {
        guard element.style.image.hasPrefix("emoji:") else { return nil }
        let native = NewsLabEmojiNative(frame: .zero)
        native.wantsLayer = true
        native.layer?.backgroundColor = NSColor.systemOrange.cgColor
        native.layer?.cornerRadius = 4
        return native
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        var current: Element? = element
        while let item = current, !item.style.id.hasPrefix("news_reaction_") || item.style.id.hasPrefix("news_reaction_icon_") {
            current = item.parent
        }
        chip = current?.style.id ?? ""
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

extension NewsReadingProgress {
    struct ModeCase {
        let name: String
        let identity: String
        let scroll: ModeScroll
        let clickAt: Double
        let toggles: [Bool]
        var gap: Double = 0.08
        var topAt: CGFloat? = nil
        var between: CGFloat = 0
        var speed: Double? = nil
    }

    enum ModeScroll {
        case rest
        case slow
        case fling
        case momentum
    }

    struct ModeProbe {
        var frames = 0
        var morphFrames = 0
        var blankFrames = 0
        var dimFrames = 0
        var gapFrames = 0
        var maxGap = 0.0
        var bandFrames = 0
        var maxBand = 0.0
        var overflowFrames = 0
        var maxOverflow = 0.0
        var leftoverFrames = 0
        var anchorSwitch: Double?
        var anchorExcess = 0.0
        var anchorMax = 0.0
        var snapshotFrames = 0
        var anchorMissing = 0
        var stalls = 0
        var switches = 0
        var switchMs: [Double] = []
        var latencyMs: [Double] = []
        var built = 0
        var recordsAfter = 0
        var republishesAfter = 0
        var iconFrames = 0
        var iconWorst = 0.0
        var nativeSamples = 0
        var notes: [String] = []
    }

    static func prepareModeHover(_ bench: NewsLoomBench) {
        guard let screen = bench.reader, let view = screen.loomView, let button = view.element(id: "readerMode"), let action = button.style.onHover else { return }
        view.runtime.perform(action: action, on: button, arguments: [.bool(true)])
    }

    private static func rowKeys(_ bench: NewsLoomBench, around offset: CGFloat, height: CGFloat) -> [(key: Int, identity: String)] {
        bench.readerPostKeys(top: offset - height * 3, bottom: offset + height * 4)
    }

    private struct Shown {
        let key: Int
        let rect: CGRect
        let content: Float?
        let retiring: Float
        var band: CGFloat = 0
    }

    private static func retiringOpacity(_ layer: CALayer, depth: Int = 0) -> Float {
        var worst: Float = 0
        for sub in layer.sublayers ?? [] {
            if sub.animation(forKey: "retire") != nil {
                worst = max(worst, (sub.presentation() ?? sub).opacity)
            } else if depth < 3 {
                worst = max(worst, retiringOpacity(sub, depth: depth + 1))
            }
        }
        return worst
    }

    private static func opacity(_ layer: CALayer, upTo stop: CALayer?) -> Float {
        var value: Float = 1
        var current: CALayer? = layer
        while let item = current, item !== stop {
            let shown = item.presentation() ?? item
            value *= shown.opacity
            if shown.isHidden { return 0 }
            current = item.superlayer
        }
        return value
    }

    private static func morphSnapshots(_ reader: LoomView, rows: [Shown]) -> [CGRect] {
        guard let first = rows.first, let element = reader.element(id: "news_row_\(first.key)"), let rowLayer = layer(of: element),
              let content = rowLayer.superlayer else { return [] }
        return (content.sublayers ?? []).filter { type(of: $0) == CALayer.self && $0.zPosition == 1 && $0.contents != nil && opacity($0, upTo: reader.layer) > 0.05 }
            .map { presentedRect($0, upTo: reader.layer) }
    }

    private static func shownRows(_ reader: LoomView, keys: [(key: Int, identity: String)], viewport: CGRect) -> [Shown] {
        var rows: [Shown] = []
        for entry in keys {
            guard let element = reader.element(id: "news_row_\(entry.key)"), let rowLayer = layer(of: element) else { continue }
            let rect = presentedRect(rowLayer, upTo: reader.layer)
            guard rect.intersects(viewport), rect.height > 0.5 else { continue }
            var content: Float?
            var band: CGFloat = 0
            if let block = reader.element(id: "news_post_block_\(entry.key)"), let blockLayer = layer(of: block) {
                content = opacity(blockLayer, upTo: reader.layer)
                let shownSlack = rect.maxY - presentedRect(blockLayer, upTo: reader.layer).maxY
                let laidSlack = reader.rect(of: element).maxY - reader.rect(of: block).maxY
                band = shownSlack - laidSlack
            }
            rows.append(Shown(key: entry.key, rect: rect, content: content, retiring: retiringOpacity(rowLayer), band: band))
        }
        return rows.sorted { $0.rect.minY < $1.rect.minY }
    }

    private static func iconOffsets(_ reader: LoomView, viewport: CGRect) -> [Double] {
        let prefix = "news_reaction_icon_"
        var offsets: [Double] = []
        for icon in reader.elements(where: { $0.style.id.hasPrefix(prefix) }) {
            let chipId = "news_reaction_" + icon.style.id.dropFirst(prefix.count)
            guard let chip = reader.element(id: chipId), let chipLayer = layer(of: chip), let iconLayer = layer(of: icon) else { continue }
            let chipRect = presentedRect(chipLayer, upTo: reader.layer)
            guard chipRect.intersects(viewport) else { continue }
            let iconRect = presentedRect(iconLayer, upTo: reader.layer)
            let dx = max(0, chipRect.minX - iconRect.midX, iconRect.midX - chipRect.maxX)
            let dy = max(0, chipRect.minY - iconRect.midY, iconRect.midY - chipRect.maxY)
            offsets.append(Double(max(dx, dy)))
        }
        return offsets
    }

    static func nativeOffsets(_ reader: LoomView, viewport: CGRect) -> (count: Int, worst: Double) {
        var natives: [NewsLabEmojiNative] = []
        func collect(_ view: NSView) {
            for sub in view.subviews {
                if let native = sub as? NewsLabEmojiNative, !native.isHidden, native.superview != nil {
                    natives.append(native)
                } else {
                    collect(sub)
                }
            }
        }
        collect(reader)
        var worst = 0.0
        var count = 0
        for native in natives {
            guard let nativeLayer = native.layer, !native.chip.isEmpty else { continue }
            if (nativeLayer.presentation() ?? nativeLayer).opacity < 0.05 { continue }
            let rect = presentedRect(nativeLayer, upTo: reader.layer)
            guard rect.intersects(viewport), let chip = reader.element(id: native.chip), let chipLayer = layer(of: chip) else { continue }
            let chipRect = presentedRect(chipLayer, upTo: reader.layer)
            let dx = max(0, chipRect.minX - rect.midX, rect.midX - chipRect.maxX)
            let dy = max(0, chipRect.minY - rect.midY, rect.midY - chipRect.maxY)
            worst = max(worst, Double(max(dx, dy)))
            count += 1
        }
        return (count, worst)
    }

    static func runModeCase(_ c: ModeCase, host: NewsGateScene.NewsHost, clock: NewsGateClock) -> NewsGateStep {
        var step = NewsGateStep(name: c.name)
        let bench = host.bench
        guard let reader = bench.loomView(.reader), let id = bench.scrollId(.reader), let scroll = reader.scrollElement(id: id) else {
            step.notes.append("no reader")
            return step
        }
        if bench.isExpanded != c.toggles.first.map({ !$0 }) ?? true {
            bench.setMode(expanded: !(c.toggles.first ?? false))
            NewsGateScene.spin(1.2)
        }
        bench.jumpToPostForBench(identity: c.identity)
        NewsGateScene.spin(1.0)
        if let topAt = c.topAt, let top = bench.readerModelTop(identity: c.identity) {
            reader.scrollByUser(scroll, by: top - (bench.readerInsetTop + topAt))
            NewsGateScene.spin(0.8)
            step.set("topAtPt", Double((bench.readerModelTop(identity: c.identity) ?? -9999) - bench.readerInsetTop))
        }
        prepareModeHover(bench)
        NewsGateScene.spin(0.6)
        let insetTop = bench.readerInsetTop
        func viewport() -> CGRect {
            let frame = reader.rect(of: scroll)
            return CGRect(x: frame.minX, y: frame.minY + insetTop, width: frame.width, height: frame.height - insetTop)
        }
        var probe = ModeProbe()
        let content = reader.scrollContentLayers(of: scroll).first
        func shownOffset() -> Double {
            let model = Double(scroll.scrollOffset.y)
            guard let content else { return model }
            return model + Double(content.position.y - (content.presentation()?.position.y ?? content.position.y))
        }
        var anchorIdentity: String?
        var anchorUsesTop = true
        var anchorFraction = 0.0
        var anchorBefore: Double?
        func anchorPoint() -> Double? {
            guard let identity = anchorIdentity else { return nil }
            let keys = rowKeys(bench, around: scroll.scrollOffset.y, height: scroll.frame.height)
            guard let key = keys.first(where: { $0.identity == identity })?.key, let element = reader.element(id: "news_row_\(key)"), let rowLayer = layer(of: element) else { return nil }
            let rect = presentedRect(rowLayer, upTo: reader.layer)
            return anchorUsesTop ? Double(rect.minY) : Double(rect.minY) + anchorFraction * Double(rect.height)
        }
        func captureAnchor() {
            anchorIdentity = nil
            anchorBefore = nil
            let model = scroll.scrollOffset.y
            guard model > 0.5, let identity = bench.readerTopIdentity(), let top = bench.readerModelTop(identity: identity), let rect = bench.readerRowRect(identity: identity) else { return }
            anchorIdentity = identity
            anchorUsesTop = top >= insetTop
            let line = insetTop + (scroll.frame.height - insetTop) / 3
            anchorFraction = rect.height > 0 ? Double(min(1, max(0, (line - top) / rect.height))) : 0
            anchorBefore = anchorPoint()
        }
        var switchedAt: CFTimeInterval?
        var frameRects: [String: CGRect] = [:]
        var hostAnchor: (identity: String, keepsTop: Bool, fraction: CGFloat)?
        var hostBefore: Double?
        var hostShrinks = false
        var shrinkCheck: (identity: String, previous: Double, first: Double)?
        func hostPoint(_ rect: CGRect) -> Double {
            guard let host = hostAnchor else { return 0 }
            return Double(host.keepsTop ? rect.minY : rect.minY + host.fraction * rect.height)
        }
        func shownRect(_ identity: String) -> CGRect? {
            guard let key = rowKeys(bench, around: scroll.scrollOffset.y, height: scroll.frame.height).first(where: { $0.identity == identity })?.key,
                  let element = reader.element(id: "news_row_\(key)"), let rowLayer = layer(of: element) else { return nil }
            return presentedRect(rowLayer, upTo: reader.layer)
        }
        var lastVisualAt: Double?
        var home: Double?
        var switchFrames: [Int] = []
        var clickedAt: CFTimeInterval?
        var lastSwitch = bench.readerModeSwitch?.at ?? 0
        var offsetShift = 0.0
        var lastVisual: Double?
        var deltas: [Double] = []
        var scrolling = false
        var recordsAtSwitch = 0
        let traces = ProcessInfo.processInfo.environment["NEWS_MODE_TRACE"] == "1"
        let shotsDir = ProcessInfo.processInfo.environment["NEWS_MODE_SHOTS"]
        var shotFrames = 0
        var shotSwitch = 0
        var anchorTrail: [String] = []
        var republishesAtSwitch = 0
        var clamped = false
        let idleBefore = reader.metrics
        let cpu = Measure.mainCPU()
        clock.reset()
        let started = CACurrentMediaTime()
        let probes = ProcessInfo.processInfo.environment["NEWS_MODE_PROBE"] != "0"
        var firstSwitchAt: CFTimeInterval?
        clock.onFrame = { now in
            probe.frames += 1
            let view = viewport()
            if let stats = bench.readerModeSwitch, stats.at > lastSwitch {
                lastSwitch = stats.at
                switchedAt = stats.at
                if firstSwitchAt == nil { firstSwitchAt = stats.at }
                probe.switches += 1
                probe.switchMs.append(stats.ms)
                probe.notes.append(String(format: "switch %.1f ms: records %.1f flush %.1f layout %.1f render %.1f layers %d built %d", stats.ms, stats.records, stats.flush, stats.layout, stats.render, stats.layers, stats.built))
                probe.built += stats.built
                offsetShift += stats.offsetDelta
                if let clickedAt { probe.latencyMs.append((stats.at - clickedAt) * 1000) }
                recordsAtSwitch = bench.readerRecordsBuilt
                republishesAtSwitch = bench.republishCount(.reader)
                let maxOffset = scroll.contentSize.height - scroll.frame.height
                clamped = scroll.scrollOffset.y <= 0.5 || scroll.scrollOffset.y >= maxOffset - 0.5
                hostAnchor = bench.readerSwitchAnchor
                hostBefore = nil
                if let host = hostAnchor, let before = frameRects[host.identity], let nowRect = shownRect(host.identity) {
                    hostShrinks = nowRect.height < before.height - 0.5
                    hostBefore = hostPoint(before)
                    let previous = hostShrinks ? Double(before.minY) : hostPoint(before)
                    let point = hostShrinks ? Double(nowRect.minY) : hostPoint(nowRect)
                    var scrolled = lastVisualAt.map { shownOffset() - offsetShift - $0 } ?? 0
                    var deviation = abs(point - previous + scrolled)
                    var tolerance = 1.0
                    if c.scroll != .rest, deltas.count >= 3 {
                        let recent = deltas.suffix(3).sorted()
                        let perFrame = recent[recent.count / 2]
                        scrolled = perFrame
                        deviation = (0 ... 3).map { abs(point - previous + Double($0) * perFrame) }.min() ?? deviation
                        tolerance = max(2, abs(perFrame) * 0.15)
                    }
                    if hostShrinks {
                        shrinkCheck = c.scroll == .rest && !clamped ? (host.identity, previous, point) : nil
                    } else {
                        shrinkCheck = nil
                        probe.anchorSwitch = max(probe.anchorSwitch ?? 0, deviation)
                        probe.anchorExcess = max(probe.anchorExcess, deviation - tolerance)
                    }
                    if !hostShrinks, deviation > tolerance {
                        probe.notes.append(String(format: "switch frame anchor %.1f -> %.1f scrolled %.1f shift %.1f model %.0f deltas %@", previous, point, scrolled, stats.offsetDelta, scroll.scrollOffset.y, deltas.suffix(3).map { String(format: "%.1f", $0) }.joined(separator: ",")))
                    }
                }
                switchFrames.append(deltas.count)
                if ProcessInfo.processInfo.environment["NEWS_MODE_LAYERS"] == "1", let identity = anchorIdentity,
                   let key = rowKeys(bench, around: scroll.scrollOffset.y, height: scroll.frame.height).first(where: { $0.identity == identity })?.key,
                   let element = reader.element(id: "news_row_\(key)"), let rowLayer = layer(of: element) {
                    var lines: [String] = []
                    let block = reader.element(id: "news_post_block_\(key)").flatMap { layer(of: $0) }
                    func dump(_ l: CALayer, depth: Int) {
                        guard depth < 6, lines.count < 50 else { return }
                        let owner = l === block ? "BLOCK" : (l === rowLayer ? "ROW" : "-")
                        let bg = l.backgroundColor.map { String(format: "%.2f", $0.alpha) } ?? "nil"
                        lines.append(String(repeating: ".", count: depth) + "\(type(of: l)) \(owner) z\(Int(l.zPosition)) o\(String(format: "%.2f", l.opacity)) bg\(bg) f\(Int(l.frame.minY)),\(Int(l.frame.height)) a[\((l.animationKeys() ?? []).joined(separator: ","))]")
                        for sub in l.sublayers ?? [] { dump(sub, depth: depth + 1) }
                    }
                    dump(rowLayer, depth: 0)
                    probe.notes.append("layers " + lines.joined(separator: " / "))
                }
            }
            let visual = shownOffset() - offsetShift
            if let last = lastVisual, scrolling {
                deltas.append(visual - last)
            }
            lastVisual = visual
            lastVisualAt = visual
            var rects: [String: CGRect] = [:]
            for entry in rowKeys(bench, around: scroll.scrollOffset.y, height: scroll.frame.height) {
                guard let element = reader.element(id: "news_row_\(entry.key)"), let rowLayer = layer(of: element) else { continue }
                let rect = presentedRect(rowLayer, upTo: reader.layer)
                if rect.maxY > view.minY - 400, rect.minY < view.maxY + 400 {
                    rects[entry.identity] = rect
                }
            }
            frameRects = rects
            if let check = shrinkCheck, let switchedAt, now - switchedAt > 0.3, let rect = shownRect(check.identity) {
                shrinkCheck = nil
                let first = abs(check.first - check.previous)
                let slide = abs(Double(rect.minY) - check.previous)
                probe.anchorSwitch = max(probe.anchorSwitch ?? 0, first)
                probe.anchorExcess = max(probe.anchorExcess, first - max(1, slide * 0.3))
                if first > max(1, slide * 0.3) {
                    probe.notes.append(String(format: "shrink first frame moved %.1f of a %.1f slide", first, slide))
                }
            }
            guard probes, let switchedAt, now - switchedAt < 0.6 else { return }
            probe.morphFrames += 1
            let elapsed = now - switchedAt
            if let host = hostAnchor, let before = hostBefore, !clamped, c.scroll == .rest, c.toggles.count == 1, !hostShrinks || elapsed > 0.3 {
                if let rect = shownRect(host.identity) {
                    let point = hostPoint(rect)
                    probe.anchorMax = max(probe.anchorMax, abs(point - before))
                    if traces, anchorTrail.count < 40 { anchorTrail.append(String(format: "%.0f:%.1f", elapsed * 1000, point - before)) }
                } else {
                    probe.anchorMissing += 1
                }
            }
            if let shotsDir, probe.switches >= 1, probe.switches <= 2, shotSwitch != probe.switches || shotFrames < 10 {
                if shotSwitch != probe.switches {
                    shotSwitch = probe.switches
                    shotFrames = 0
                }
                if let window = reader.window, let image = Shot.captureOnScreen(window) {
                    let url = URL(fileURLWithPath: shotsDir).appendingPathComponent("\(c.name)-s\(probe.switches)-\(shotFrames)-\(Int(elapsed * 1000))ms.png")
                    try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
                }
                shotFrames += 1
            }
            let rows = shownRows(reader, keys: rowKeys(bench, around: scroll.scrollOffset.y, height: scroll.frame.height), viewport: view)
            var cursor = Double(view.minY)
            var gap = 0.0
            var blank = rows.isEmpty
            var dim = false
            var leftover = false
            let snapshots = morphSnapshots(reader, rows: rows)
            func covered(_ rect: CGRect) -> Bool {
                snapshots.contains { $0.intersection(rect).height >= min(rect.height, $0.height) * 0.5 }
            }
            if !snapshots.isEmpty { probe.snapshotFrames += 1 }
            for row in rows {
                gap = max(gap, Double(row.rect.minY) - cursor)
                cursor = max(cursor, Double(row.rect.maxY))
                if covered(row.rect) { continue }
                guard let shown = row.content else {
                    blank = true
                    continue
                }
                if shown < 0.1 { blank = true }
                if elapsed > 0.15, shown >= 0.1, shown < 0.9 { dim = true }
                if elapsed > 0.15, row.retiring >= 0.1, row.retiring < 0.9 { dim = true }
                if elapsed > 0.07, row.retiring >= 0.1, row.rect.intersects(view) { leftover = true }
            }
            gap = max(gap, Double(view.maxY) - cursor)
            let shownBands = rows.filter { $0.rect.minY < view.maxY && $0.rect.maxY > view.minY && !covered($0.rect) }.map(\.band)
            let band = Double(shownBands.max() ?? 0)
            if band > 4 {
                probe.bandFrames += 1
                probe.maxBand = max(probe.maxBand, band)
            }
            if c.toggles.last == false, let overflow = shownBands.min(), overflow < -20 {
                probe.overflowFrames += 1
                probe.maxOverflow = max(probe.maxOverflow, Double(-overflow))
            }
            if gap > 2 {
                if probe.gapFrames < 2 {
                    let shownKeys = Set(rows.map(\.key))
                    let lastShown = rows.map(\.key).max() ?? 0
                    let missing = rowKeys(bench, around: scroll.scrollOffset.y, height: scroll.frame.height).filter { !shownKeys.contains($0.key) && $0.key > lastShown }.prefix(8).map { entry -> String in
                        guard let element = reader.element(id: "news_row_\(entry.key)") else { return "\(entry.key):noel" }
                        guard let l = layer(of: element) else { return "\(entry.key):nolayer" }
                        let r = presentedRect(l, upTo: reader.layer)
                        return String(format: "%d:%.0f-%.0f%@", entry.key, r.minY, r.maxY, (l.animationKeys() ?? []).isEmpty ? "" : "*")
                    }
                    probe.notes.append(String(format: "gap at %.0f ms view %.0f-%.0f rows ", elapsed * 1000, view.minY, view.maxY) + rows.map { String(format: "%d:%.0f-%.0f", $0.key, $0.rect.minY, $0.rect.maxY) }.joined(separator: " ") + " other " + missing.joined(separator: " "))
                }
                probe.gapFrames += 1
                probe.maxGap = max(probe.maxGap, gap)
            }
            if blank { probe.blankFrames += 1 }
            if dim { probe.dimFrames += 1 }
            if leftover { probe.leftoverFrames += 1 }
            let icons = iconOffsets(reader, viewport: view)
            let natives = nativeOffsets(reader, viewport: view)
            probe.nativeSamples += natives.count
            let worst = max(icons.max() ?? 0, natives.worst)
            if worst > 1 {
                probe.iconFrames += 1
                probe.iconWorst = max(probe.iconWorst, worst)
            }
        }
        var remainder = 0.0
        func send(_ kind: LabWheel.Kind, _ distance: Double) {
            remainder += distance
            let whole = remainder.rounded(.towardZero)
            remainder -= whole
            guard let event = LabWheel.event(kind, dy: Int32(-whole)) else { return }
            reader.scrollWheel(with: event, scrolling: scroll)
        }
        func click(_ expanded: Bool) {
            if anchorIdentity == nil || c.toggles.count == 1 {
                captureAnchor()
                home = anchorBefore
            }
            clickedAt = CACurrentMediaTime()
            bench.setMode(expanded: expanded)
        }
        func toggle() {
            for (index, expanded) in c.toggles.enumerated() {
                if index > 0 {
                    NewsGateScene.spin(c.gap)
                    if c.between != 0 {
                        reader.scrollByUser(scroll, by: c.between)
                        home = home.map { $0 - Double(c.between) }
                        NewsGateScene.spin(0.4)
                    }
                }
                click(expanded)
            }
        }
        switch c.scroll {
        case .rest:
            toggle()
            NewsGateScene.spin(1.0)
        case .momentum:
            scrolling = true
            send(.began, 0)
            var last = CACurrentMediaTime()
            let scrollStart = last
            var velocity = c.speed ?? 3000
            var clickPending = true
            var phase = 0
            let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { timer in
                let now = CACurrentMediaTime()
                let dt = now - last
                last = now
                if clickPending, now - scrollStart >= c.clickAt {
                    clickPending = false
                    toggle()
                }
                switch phase {
                case 0:
                    send(.changed, velocity * dt)
                    if now - scrollStart >= 0.08 {
                        send(.ended, 0)
                        send(.momentumBegan, 0)
                        phase = 1
                    }
                default:
                    velocity *= pow(0.2, dt / 0.25)
                    if velocity < 20 {
                        send(.momentumEnded, 0)
                        timer.invalidate()
                    } else {
                        send(.momentumChanged, velocity * dt)
                    }
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            NewsGateScene.spin(max(1.6, c.clickAt) + 0.05)
            if clickPending {
                clickPending = false
                toggle()
            }
            NewsGateScene.spin(1.4)
            scrolling = false
        case .slow, .fling:
            var clickPending = true
            if c.clickAt < 0 {
                toggle()
                clickPending = false
                NewsGateScene.spin(-c.clickAt)
            }
            scrolling = true
            send(.began, 0)
            var last = CACurrentMediaTime()
            let scrollStart = last
            let speed = c.speed ?? (c.scroll == .slow ? 800.0 : 6000.0)
            let duration = c.scroll == .slow ? 1.2 : 0.08
            let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { timer in
                let now = CACurrentMediaTime()
                if clickPending, now - scrollStart >= c.clickAt {
                    clickPending = false
                    toggle()
                }
                if now - scrollStart < duration {
                    send(.changed, speed * (now - last))
                    last = now
                } else {
                    send(.ended, 0)
                    timer.invalidate()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            NewsGateScene.spin(max(duration, c.clickAt) + 0.05)
            if clickPending {
                clickPending = false
                toggle()
            }
            NewsGateScene.spin(1.4)
            scrolling = false
        }
        clock.onFrame = nil
        probe.recordsAfter = probe.switches > 0 ? bench.readerRecordsBuilt - recordsAtSwitch : 0
        probe.republishesAfter = probe.switches > 0 ? bench.republishCount(.reader) - republishesAtSwitch : 0
        var stalls = 0
        for frame in switchFrames where frame >= 3 && c.clickAt <= 0 {
            for index in frame ..< min(deltas.count, frame + 12) {
                let previous = deltas[(index - 3) ..< index].map { abs($0) }
                let reference = previous.reduce(0, +) / 3
                if reference > 2, abs(deltas[index]) < reference * 0.25 { stalls += 1 }
            }
        }
        probe.stalls = stalls
        var homeDeviation = -1.0
        if c.toggles.count > 1, c.scroll == .rest, let home, let now = anchorPoint() {
            homeDeviation = abs(now - home)
        }
        NewsGateScene.spin(0.3)
        let drift = bench.readerLayoutDrift()
        var frameWorst = 0.0
        let settledView = viewport()
        for entry in rowKeys(bench, around: scroll.scrollOffset.y, height: scroll.frame.height) {
            guard let element = reader.element(id: "news_row_\(entry.key)"), let rowLayer = layer(of: element) else { continue }
            let laid = reader.rect(of: element)
            guard laid.intersects(settledView) else { continue }
            let shown = presentedRect(rowLayer, upTo: reader.layer)
            frameWorst = max(frameWorst, Double(max(abs(laid.minY - shown.minY), abs(laid.height - shown.height))))
        }
        step.set("frameVsLayerPt", frameWorst)
        let idleAfter = reader.metrics
        step.set("idleMs", idleAfter.idleWork - idleBefore.idleWork)
        step.set("idleRealizeMs", idleAfter.idleRealize - idleBefore.idleRealize)
        step.set("idleLayoutMs", idleAfter.idleLayout - idleBefore.idleLayout)
        step.set("idleRenderMs", idleAfter.idleRender - idleBefore.idleRender)
        step.set("idlePassesOver4ms", Double(idleAfter.idlePassesOver4ms - idleBefore.idlePassesOver4ms))
        step.set("switches", Double(probe.switches))
        step.set("switchMs", probe.switchMs.max() ?? -1)
        step.set("latencyMs", probe.latencyMs.max() ?? -1)
        step.set("built", Double(probe.built))
        step.set("anchorSwitchPt", probe.anchorSwitch ?? -1)
        step.set("anchorMaxPt", probe.anchorMax)
        step.set("snapshotFrames", Double(probe.snapshotFrames))
        step.set("homePt", homeDeviation)
        step.set("anchorMissing", Double(probe.anchorMissing))
        step.set("blankFrames", Double(probe.blankFrames))
        step.set("dimFrames", Double(probe.dimFrames))
        step.set("gapFrames", Double(probe.gapFrames))
        step.set("maxGapPt", probe.maxGap)
        step.set("bandFrames", Double(probe.bandFrames))
        step.set("overflowFrames", Double(probe.overflowFrames))
        step.set("leftoverFrames", Double(probe.leftoverFrames))
        step.set("maxOverflowPt", probe.maxOverflow)
        step.set("maxBandPt", probe.maxBand)
        step.set("stalls", Double(probe.stalls))
        step.set("iconFrames", Double(probe.iconFrames))
        step.set("iconWorstPt", probe.iconWorst)
        step.set("nativeSamples", Double(probe.nativeSamples))
        step.set("recordsAfter", Double(probe.recordsAfter))
        step.set("republishesAfter", Double(probe.republishesAfter))
        step.set("driftRows", Double(drift?.rows ?? -1))
        step.set("driftSumPt", (drift?.heightSum ?? 0) + (drift?.topSum ?? 0))
        step.set("driftWorstPt", drift?.worst ?? -1)
        if let other = bench.readerOtherMode {
            step.set("otherRows", Double(other.rows))
            step.set("otherPayloads", Double(other.payloads))
            step.set("otherKB", Double(other.bytes) / 1024)
        }
        NewsGateScene.summarize(&step, clock: clock, cpu: cpu, wall: CACurrentMediaTime() - started)
        step.set("framesOver16", Double(clock.intervals.filter { $0 > 16.7 }.count))
        if let firstSwitchAt {
            let busy = zip(clock.iterations, clock.iterationEnds).filter { $0.0 > 8 }.map { String(format: "%.1f@%+.0f", $0.0, ($0.1 - firstSwitchAt) * 1000) }
            if !busy.isEmpty { probe.notes.append("busy " + busy.joined(separator: " ")) }
        }
        step.notes += probe.notes
        if traces, !anchorTrail.isEmpty { step.notes.append("anchor " + anchorTrail.joined(separator: " ")) }
        let anchorOk = probe.anchorExcess <= 0
        let restOk = c.scroll != .rest || (c.toggles.count > 1 ? homeDeviation <= 1 : probe.anchorMax <= 1)
        let ok = probe.switches == c.toggles.count || (c.toggles.count == 2 && probe.switches >= 1)
        step.set("gate", ok && anchorOk && restOk && probe.blankFrames == 0 && probe.dimFrames == 0 && probe.gapFrames == 0 && probe.bandFrames == 0 && probe.overflowFrames == 0 && probe.leftoverFrames == 0 && probe.stalls == 0 && probe.iconFrames == 0 && (drift?.worst ?? 0) <= 0.5 && frameWorst <= 1 ? 1 : 0)
        return step
    }

    static func roundtripJump(name: String, host: NewsGateScene.NewsHost, clock: NewsGateClock, from: String, to: String) -> NewsGateStep {
        var step = NewsGateStep(name: name)
        let bench = host.bench
        guard let reader = bench.loomView(.reader), let id = bench.scrollId(.reader), let scroll = reader.scrollElement(id: id) else {
            step.notes.append("no reader")
            return step
        }
        if !bench.isExpanded {
            bench.setMode(expanded: true)
            NewsGateScene.spin(1.2)
        }
        bench.jumpToPostForBench(identity: from)
        NewsGateScene.spin(1.0)
        prepareModeHover(bench)
        NewsGateScene.spin(0.5)
        let insetTop = bench.readerInsetTop
        var blank = 0
        var gaps = 0
        var frames = 0
        var phase = 0
        var phaseStarted = CACurrentMediaTime()
        var gapPhases: [Int: Int] = [:]
        var notes: [String] = []
        clock.reset()
        let cpu = Measure.mainCPU()
        let started = CACurrentMediaTime()
        clock.onFrame = { now in
            frames += 1
            let frame = reader.rect(of: scroll)
            let view = CGRect(x: frame.minX, y: frame.minY + insetTop, width: frame.width, height: frame.height - insetTop)
            let rows = shownRows(reader, keys: rowKeys(bench, around: scroll.scrollOffset.y, height: scroll.frame.height), viewport: view)
            var cursor = Double(view.minY)
            var gap = 0.0
            var empty = rows.isEmpty
            for row in rows {
                gap = max(gap, Double(row.rect.minY) - cursor)
                cursor = max(cursor, Double(row.rect.maxY))
                if row.content == nil || (row.content ?? 0) < 0.1 { empty = true }
            }
            gap = max(gap, Double(view.maxY) - cursor)
            if empty { blank += 1 }
            if gap > 2 {
                gaps += 1
                gapPhases[phase, default: 0] += 1
                if gapPhases[phase] == 1 {
                    notes.append(String(format: "phase %d gap at %.0f ms view %.0f-%.0f rows ", phase, (now - phaseStarted) * 1000, view.minY, view.maxY) + rows.map { String(format: "%d:%.0f-%.0f", $0.key, $0.rect.minY, $0.rect.maxY) }.joined(separator: " "))
                }
            }
        }
        bench.setMode(expanded: false)
        NewsGateScene.spin(1.0)
        phase = 1
        phaseStarted = CACurrentMediaTime()
        bench.jumpToPostForBench(identity: to)
        NewsGateScene.spin(1.2)
        phase = 2
        phaseStarted = CACurrentMediaTime()
        var landing = -1.0
        if let model = bench.readerModelTop(identity: to), let key = bench.readerPostKeys(top: scroll.scrollOffset.y - 2000, bottom: scroll.scrollOffset.y + 4000).first(where: { $0.identity == to })?.key,
           let element = reader.element(id: "news_row_\(key)") {
            landing = abs(Double(reader.rect(of: element).minY - reader.rect(of: scroll).minY - model))
        }
        let compactDrift = bench.readerLayoutDrift()
        bench.setMode(expanded: true)
        NewsGateScene.spin(1.2)
        clock.onFrame = nil
        let drift = bench.readerLayoutDrift()
        step.set("frames", Double(frames))
        step.set("blankFrames", Double(blank))
        step.set("gapFrames", Double(gaps))
        step.set("jumpLandingPt", landing)
        step.set("compactDriftPt", compactDrift?.worst ?? -1)
        step.set("driftWorstPt", drift?.worst ?? -1)
        NewsGateScene.summarize(&step, clock: clock, cpu: cpu, wall: CACurrentMediaTime() - started)
        step.notes += notes
        step.set("gate", blank == 0 && gaps == 0 && landing >= 0 && landing <= 0.5 && (compactDrift?.worst ?? 0) <= 0.5 && (drift?.worst ?? 0) <= 0.5 ? 1 : 0)
        return step
    }

    static func modeGate(host: NewsGateScene.NewsHost, clock: NewsGateClock, identities: [String], report: (NewsGateStep) -> Void) {
        if ProcessInfo.processInfo.environment["NEWS_IDLE_ONLY"] == "1" {
            report(idleCPU(name: "mode.idle.cpu", host: host, clock: clock))
            return
        }
        let count = identities.count
        guard count > 60 else { return }
        func kind(_ k: Int, from start: Int) -> String {
            var index = start
            while index < count - 8, index % 10 != k { index += 1 }
            return identities[min(index, count - 8)]
        }
        let only = ProcessInfo.processInfo.environment["NEWS_MODE_ONLY"]
        var cases: [ModeCase] = []
        for (name, index) in [("top", 1), ("mid", count / 2), ("deep", count - 6)] {
            cases.append(ModeCase(name: "mode.\(name).compact", identity: identities[index], scroll: .rest, clickAt: 0, toggles: [false]))
            cases.append(ModeCase(name: "mode.\(name).expanded", identity: identities[index], scroll: .rest, clickAt: 0, toggles: [true]))
            cases.append(ModeCase(name: "mode.\(name).double", identity: identities[index], scroll: .rest, clickAt: 0, toggles: [false, true]))
            cases.append(ModeCase(name: "mode.\(name).roundtrip", identity: identities[index], scroll: .rest, clickAt: 0, toggles: [false, true], gap: 0.6))
        }
        for (label, y) in [("m250", -342.0), ("m60", -152.0), ("p14", -78.0), ("p133", 41.0)] {
            cases.append(ModeCase(name: "mode.edge.\(label).roundtrip", identity: kind(7, from: count / 3 + 20), scroll: .rest, clickAt: 0, toggles: [false, true], gap: 0.6, topAt: CGFloat(y)))
            cases.append(ModeCase(name: "mode.edge.\(label).scrolled", identity: kind(7, from: count / 3 + 20), scroll: .rest, clickAt: 0, toggles: [false, true], gap: 0.6, topAt: CGFloat(y), between: 40))
        }
        for (name, k) in [("gallery", 3), ("video", 4), ("preview", 5), ("long", 7)] {
            cases.append(ModeCase(name: "mode.\(name).compact", identity: kind(k, from: count / 3), scroll: .rest, clickAt: 0, toggles: [false]))
            cases.append(ModeCase(name: "mode.\(name).expanded", identity: kind(k, from: count / 3), scroll: .rest, clickAt: 0, toggles: [true]))
        }
        for (scroll, label) in [(ModeScroll.slow, "slow"), (.fling, "fling")] {
            for clickAt in [-0.1, 0, 0.1] {
                let at = clickAt < 0 ? "m" : (clickAt > 0 ? "p" : "0")
                cases.append(ModeCase(name: "mode.\(label).\(at).compact", identity: identities[count / 3], scroll: scroll, clickAt: clickAt, toggles: [false]))
                cases.append(ModeCase(name: "mode.\(label).\(at).expanded", identity: identities[count / 3], scroll: scroll, clickAt: clickAt, toggles: [true]))
            }
        }
        for expanded in [false, true] {
            cases.append(ModeCase(name: "mode.flingRest.\(expanded ? "expanded" : "compact")", identity: identities[count / 3], scroll: .fling, clickAt: 1.4, toggles: [expanded], speed: 3000))
        }
        for at in [0.38, 0.48, 0.58, 0.88, 1.28] {
            cases.append(ModeCase(name: "mode.momentum.\(Int(at * 100)).compact", identity: identities[count / 3], scroll: .momentum, clickAt: at, toggles: [false], speed: 3000))
        }
        for c in cases where only.map({ c.name.hasPrefix($0) }) ?? true {
            report(runModeCase(c, host: host, clock: clock))
        }
        if only.map({ "mode.afterJump".hasPrefix($0) || $0.hasPrefix("mode.afterJump") }) ?? true {
            for delay in [0.05, 0.12, 0.2] {
                for expanded in [false, true] {
                    report(afterJump(name: "mode.afterJump.\(Int(delay * 1000)).\(expanded ? "expanded" : "compact")", host: host, clock: clock, from: identities[count / 4], to: identities[count / 4 + 40], delay: delay, expanded: expanded))
                }
            }
        }
        if only.map({ "mode.roundtrip".hasPrefix($0) || $0.hasPrefix("mode.roundtrip") }) ?? true {
            report(roundtripJump(name: "mode.roundtrip.jump.mid", host: host, clock: clock, from: identities[count / 2], to: identities[count / 2 + 12]))
            report(roundtripJump(name: "mode.roundtrip.jump.deep", host: host, clock: clock, from: identities[count - 30], to: identities[count - 14]))
        }
    }

    static func fling(name: String, host: NewsGateScene.NewsHost, clock: NewsGateClock, identity: String, speed: Double, append: [EngineFeedEntry]) -> NewsGateStep {
        var step = NewsGateStep(name: name)
        let bench = host.bench
        guard let reader = bench.loomView(.reader), let id = bench.scrollId(.reader), let scroll = reader.scrollElement(id: id) else {
            step.notes.append("no reader")
            return step
        }
        if !bench.isExpanded {
            bench.setMode(expanded: true)
            NewsGateScene.spin(1.2)
        }
        bench.jumpToPostForBench(identity: identity)
        NewsGateScene.spin(1.2)
        let insetTop = bench.readerInsetTop
        var previous: [Int: CGFloat] = [:]
        var lastMedian: CGFloat?
        var jumps = 0
        var pendingStep: (median: CGFloat, base: CGFloat, size: CGFloat, note: String)?
        var stalls = 0
        var jumpNotes: [String] = []
        var settledAfter: CFTimeInterval = .infinity
        var worstJump: CGFloat = 0
        var blank = 0
        var frames = 0
        clock.reset()
        let cpu = Measure.mainCPU()
        let started = CACurrentMediaTime()
        clock.onFrame = { now in
            frames += 1
            let frame = reader.rect(of: scroll)
            let view = CGRect(x: frame.minX, y: frame.minY + insetTop, width: frame.width, height: frame.height - insetTop)
            let rows = shownRows(reader, keys: rowKeys(bench, around: scroll.scrollOffset.y, height: scroll.frame.height), viewport: view)
            var deltas: [CGFloat] = []
            var current: [Int: CGFloat] = [:]
            for row in rows {
                current[row.key] = row.rect.minY
                if let before = previous[row.key] { deltas.append(row.rect.minY - before) }
                if row.content == nil { blank += 1 }
            }
            if !deltas.isEmpty {
                let median = deltas.sorted()[deltas.count / 2]
                let spread = deltas.map { abs($0 - median) }.max() ?? 0
                let step = lastMedian.map { abs(median - $0) } ?? 0
                let note = String(format: "t%.0f spread %.0f step %.0f median %.0f prev %.0f", (now - started) * 1000, spread, step, median, lastMedian ?? 0)
                func record(_ size: CGFloat, _ text: String) {
                    jumps += 1
                    worstJump = max(worstJump, size)
                    if jumpNotes.count < 4 {
                        jumpNotes.append(text)
                    }
                }
                var next = median
                if let pending = pendingStep {
                    pendingStep = nil
                    if abs(pending.median) < 0.5, abs(pending.base) > 5 {
                        stalls += 1
                        next = abs(median) < 0.5 ? pending.base : median
                    } else if abs(pending.median + median - 2 * pending.base) > max(20, abs(pending.base) * 0.4) {
                        record(pending.size, pending.note)
                    } else {
                        next = pending.base
                    }
                } else if now >= settledAfter, spread <= 2, step > max(40, abs(lastMedian ?? 0) * 0.6) {
                    pendingStep = (median, lastMedian ?? 0, step, note)
                }
                if now >= settledAfter, spread > 2 {
                    record(spread, note)
                }
                lastMedian = next
            }
            previous = current
        }
        var remainder = 0.0
        func send(_ kind: LabWheel.Kind, _ distance: Double) {
            remainder += distance
            let whole = remainder.rounded(.towardZero)
            remainder -= whole
            guard let event = LabWheel.event(kind, dy: Int32(-whole)) else { return }
            reader.scrollWheel(with: event, scrolling: scroll)
        }
        send(.began, 0)
        var last = CACurrentMediaTime()
        let swipeStart = last
        var appended = append.isEmpty
        let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { timer in
            let now = CACurrentMediaTime()
            if now - swipeStart < 0.08 {
                send(.changed, speed * (now - last))
                last = now
            } else {
                send(.ended, 0)
                settledAfter = now + 0.12
                timer.invalidate()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        NewsGateScene.spin(0.25)
        if !appended {
            bench.appendForYou(append)
            appended = true
        }
        NewsGateScene.spin(2.5)
        clock.onFrame = nil
        step.set("frames", Double(frames))
        step.set("contentJumps", Double(jumps))
        step.set("stalls", Double(stalls))
        step.set("worstJumpPt", Double(worstJump))
        step.set("blankRows", Double(blank))
        NewsGateScene.summarize(&step, clock: clock, cpu: cpu, wall: CACurrentMediaTime() - started)
        step.set("busyOver16", Double(clock.iterations.filter { $0 > 16 }.count))
        step.notes += jumpNotes
        step.set("gate", jumps == 0 && blank == 0 ? 1 : 0)
        return step
    }

    static func flingGate(host: NewsGateScene.NewsHost, clock: NewsGateClock, identities: [String], pages: [[EngineFeedEntry]], report: (NewsGateStep) -> Void) {
        guard ProcessInfo.processInfo.environment["NEWS_IDLE_ONLY"] != "1" else { return }
        let only = ProcessInfo.processInfo.environment["NEWS_MODE_ONLY"]
        guard only.map({ "fling.".hasPrefix($0) || $0.hasPrefix("fling.") }) ?? true, identities.count > 120 else { return }
        if ProcessInfo.processInfo.environment["TG_NEWS_UNLOAD"] == "1", identities.count > 200 {
            report(unloadReturn(name: "mode.unload.return", host: host, clock: clock, identity: identities[identities.count / 2]))
            report(unloadReturn(name: "mode.unload.return.scroll", host: host, clock: clock, identity: identities[identities.count / 3], scrollsAfter: true))
            report(unloadReturn(name: "mode.unload.return.added", host: host, clock: clock, identity: identities[identities.count / 3], addedTab: true))
            _ = host.bench.selectTab(0)
            NewsGateScene.spin(1.0)
        }
        report(hiddenAdded(name: "mode.hidden.added", host: host))
        report(hiddenAddedMode(name: "mode.hidden.added.mode", host: host))
        report(idleCPU(name: "mode.idle.cpu", host: host, clock: clock))
        if pages.count > 1, identities.count > 200 {
            report(prependSwitch(name: "mode.prepend.deep", host: host, clock: clock, identity: identities[identities.count - 40], entries: Array(pages[1].prefix(40))))
        }
        report(fling(name: "fling.12000", host: host, clock: clock, identity: identities[identities.count / 3], speed: 12000, append: []))
        report(fling(name: "fling.merge", host: host, clock: clock, identity: identities[identities.count - 60], speed: 12000, append: pages.first ?? []))
    }

    static func afterJump(name: String, host: NewsGateScene.NewsHost, clock: NewsGateClock, from: String, to: String, delay: Double, expanded: Bool) -> NewsGateStep {
        var step = NewsGateStep(name: name)
        let bench = host.bench
        guard let reader = bench.loomView(.reader), let id = bench.scrollId(.reader), let scroll = reader.scrollElement(id: id) else {
            step.notes.append("no reader")
            return step
        }
        if bench.isExpanded == expanded {
            bench.setMode(expanded: !expanded)
            NewsGateScene.spin(1.2)
        }
        func laidTop(_ identity: String) -> Double? {
            guard let key = bench.readerPostKeys(top: scroll.scrollOffset.y - 3000, bottom: scroll.scrollOffset.y + 4000).first(where: { $0.identity == identity })?.key,
                  let element = reader.element(id: "news_row_\(key)") else { return nil }
            return Double(reader.rect(of: element).minY - reader.rect(of: scroll).minY)
        }
        bench.jumpToPostForBench(identity: to)
        NewsGateScene.spin(1.2)
        let reference = laidTop(to) ?? -999
        bench.jumpToPostForBench(identity: from)
        NewsGateScene.spin(1.2)
        prepareModeHover(bench)
        NewsGateScene.spin(0.5)
        let insetTop = bench.readerInsetTop
        var gaps = 0
        clock.reset()
        let cpu = Measure.mainCPU()
        let started = CACurrentMediaTime()
        clock.onFrame = { _ in
            let frame = reader.rect(of: scroll)
            let view = CGRect(x: frame.minX, y: frame.minY + insetTop, width: frame.width, height: frame.height - insetTop)
            let rows = shownRows(reader, keys: rowKeys(bench, around: scroll.scrollOffset.y, height: scroll.frame.height), viewport: view)
            var cursor = Double(view.minY)
            var gap = 0.0
            for row in rows {
                gap = max(gap, Double(row.rect.minY) - cursor)
                cursor = max(cursor, Double(row.rect.maxY))
            }
            gap = max(gap, Double(view.maxY) - cursor)
            if gap > 2 || rows.isEmpty { gaps += 1 }
        }
        bench.jumpToPostForBench(identity: to)
        NewsGateScene.spin(delay)
        bench.setMode(expanded: expanded)
        NewsGateScene.spin(1.4)
        clock.onFrame = nil
        let landed = laidTop(to) ?? -999
        let lands = abs(landed - reference) <= 13
        step.set("landedTopPt", landed)
        step.set("referenceTopPt", reference)
        step.set("gapFrames", Double(gaps))
        NewsGateScene.summarize(&step, clock: clock, cpu: cpu, wall: CACurrentMediaTime() - started)
        step.set("gate", lands && gaps == 0 ? 1 : 0)
        return step
    }

    static func prependSwitch(name: String, host: NewsGateScene.NewsHost, clock: NewsGateClock, identity: String, entries: [EngineFeedEntry]) -> NewsGateStep {
        var step = NewsGateStep(name: name)
        let bench = host.bench
        guard let reader = bench.loomView(.reader), let id = bench.scrollId(.reader), let scroll = reader.scrollElement(id: id), !entries.isEmpty else {
            step.notes.append("no reader or entries")
            return step
        }
        if !bench.isExpanded {
            bench.setMode(expanded: true)
            NewsGateScene.spin(1.2)
        }
        bench.jumpToPostForBench(identity: identity)
        NewsGateScene.spin(1.2)
        bench.setMode(expanded: false)
        NewsGateScene.spin(1.0)
        let before = bench.readerModelTop(identity: identity)
        bench.prependForYou(entries)
        NewsGateScene.spin(1.0)
        let afterPrepend = bench.readerModelTop(identity: identity)
        prepareModeHover(bench)
        NewsGateScene.spin(0.4)
        bench.setMode(expanded: true)
        NewsGateScene.spin(1.2)
        let after = bench.readerModelTop(identity: identity)
        let offset = Double(scroll.scrollOffset.y)
        step.set("topBeforePt", Double(before ?? -9999))
        step.set("topAfterPrependPt", Double(afterPrepend ?? -9999))
        step.set("topAfterSwitchPt", Double(after ?? -9999))
        step.set("offset", offset)
        let visible = after.map { $0 > -scroll.frame.height && $0 < scroll.frame.height } ?? false
        step.set("gate", offset > scroll.frame.height && visible && abs(Double((afterPrepend ?? 0) - (before ?? 0))) <= 1 ? 1 : 0)
        return step
    }

    static func unloadReturn(name: String, host: NewsGateScene.NewsHost, clock: NewsGateClock, identity: String, scrollsAfter: Bool = false, addedTab: Bool = false) -> NewsGateStep {
        var step = NewsGateStep(name: name)
        let bench = host.bench
        guard ProcessInfo.processInfo.environment["TG_NEWS_UNLOAD"] == "1", let reader = bench.loomView(.reader), let root = reader.window?.contentView else {
            step.notes.append("needs TG_NEWS_UNLOAD=1 and a reader")
            return step
        }
        if addedTab {
            guard bench.selectTab(1) else {
                step.notes.append("no Added tab")
                return step
            }
            NewsGateScene.spin(1.5)
            if let view = bench.loomView(.reader), let id = bench.scrollId(.reader), let scroll = view.scrollElement(id: id) {
                view.scrollByUser(scroll, by: 2200)
            }
        } else {
            bench.jumpToPostForBench(identity: identity)
        }
        NewsGateScene.spin(1.5)
        let saved = NewsGateScene.ReadingPosition.read(bench)
        step.set("tab", Double(bench.currentTab))
        host.detach()
        bench.setDormant(true)
        let delay = ProcessInfo.processInfo.environment["TG_NEWS_UNLOAD_DELAY"].flatMap(Double.init) ?? 180
        NewsGateScene.spin(delay + 1.5)
        step.set("unloaded", bench.isUnloaded ? 1 : 0)
        var frames = 0
        var wrong = 0
        var blank = 0
        var firstRight: Int?
        var worst = 0.0
        var emptyMediaFrames = 0
        var emptyEarly = 0
        var firstFullMedia: Int?
        clock.reset()
        clock.onFrame = { _ in
            frames += 1
            guard let view = bench.loomView(.reader), let id = bench.scrollId(.reader), let scroll = view.scrollElement(id: id) else {
                blank += 1
                return
            }
            let content = view.scrollContentLayers(of: scroll).first
            let model = Double(scroll.scrollOffset.y)
            let shown = model + Double((content?.position.y ?? 0) - (content?.presentation()?.position.y ?? content?.position.y ?? 0))
            let error = abs(shown - Double(saved.reader))
            if error > 1 {
                wrong += 1
                worst = max(worst, error)
            } else if firstRight == nil {
                firstRight = frames
            }
            if bench.visiblePosts(.reader) == 0 {
                blank += 1
            }
            let viewport = view.rect(of: scroll)
            func painted(_ l: CALayer, depth: Int) -> Bool {
                if l.contents != nil { return true }
                guard depth < 4 else { return false }
                return (l.sublayers ?? []).contains { painted($0, depth: depth + 1) }
            }
            let media = view.elements(where: { $0.kind == .media || $0.kind == .image }, limit: 600).filter { element in
                let r = view.rect(of: element)
                return r.width > 30 && r.height > 30 && viewport.contains(CGPoint(x: r.midX, y: r.midY))
            }
            let empty = media.filter { element in layer(of: element).map { !painted($0, depth: 0) } ?? true }.count
            if empty > 0 {
                emptyMediaFrames += 1
                if firstFullMedia == nil, frames <= 3 { emptyEarly += 1 }
            } else if firstFullMedia == nil, !media.isEmpty {
                firstFullMedia = frames
            }
        }
        let started = CACurrentMediaTime()
        _ = bench.wake()
        host.attach(to: root)
        step.set("attachMs", (CACurrentMediaTime() - started) * 1000)
        NewsGateScene.spin(1.5)
        clock.onFrame = nil
        let landed = NewsGateScene.ReadingPosition.read(bench)
        step.set("frames", Double(frames))
        step.set("wrongFrames", Double(wrong))
        step.set("worstPt", worst)
        step.set("blankFrames", Double(blank))
        step.set("firstRightFrame", Double(firstRight ?? -1))
        step.set("emptyMediaFrames", Double(emptyMediaFrames))
        step.set("firstFullMediaFrame", Double(firstFullMedia ?? -1))
        step.set("landedDeltaPt", Double(landed.reader - saved.reader))
        var tracks = true
        var home = 0.0
        if scrollsAfter, let view = bench.loomView(.reader), let id = bench.scrollId(.reader), let scroll = view.scrollElement(id: id) {
            let first = bench.readerTopIdentity()
            var mismatches = 0
            var moved = false
            for _ in 0 ..< 3 {
                view.scrollByUser(scroll, by: 400)
                NewsGateScene.spin(0.5)
                let pill = bench.readerTopIdentity()
                let line = bench.readingPoint(scrollOffsetY: scroll.scrollOffset.y)?.identity
                if pill != line {
                    mismatches += 1
                    step.notes.append("pill \(pill ?? "-") line \(line ?? "-")")
                }
                if pill != first { moved = true }
            }
            step.set("pillMismatches", Double(mismatches))
            step.set("pillMoved", moved ? 1 : 0)
            tracks = mismatches == 0 && moved
            if let reading = bench.readingPoint(scrollOffsetY: scroll.scrollOffset.y)?.identity, let before = bench.readerModelTop(identity: reading) {
                bench.setMode(expanded: !bench.isExpanded)
                NewsGateScene.spin(0.6)
                bench.setMode(expanded: !bench.isExpanded)
                NewsGateScene.spin(1.0)
                home = abs(Double((bench.readerModelTop(identity: reading) ?? -9999) - before))
                step.set("roundtripHomePt", home)
            }
        }
        step.set("gate", bench.isUnloaded == false && wrong == 0 && blank == 0 && abs(landed.reader - saved.reader) <= 1 && tracks && home <= 1 ? 1 : 0)
        return step
    }

    static func hiddenAdded(name: String, host: NewsGateScene.NewsHost) -> NewsGateStep {
        var step = NewsGateStep(name: name)
        let bench = host.bench
        guard bench.selectTab(1) else {
            step.notes.append("no Added tab")
            return step
        }
        NewsGateScene.spin(1.5)
        guard let view = bench.loomView(.reader), let id = bench.scrollId(.reader), let scroll = view.scrollElement(id: id), bench.postCount(.reader) > 20 else {
            step.notes.append("no Added list")
            _ = bench.selectTab(0)
            return step
        }
        view.scrollByUser(scroll, by: 1500)
        NewsGateScene.spin(1.0)
        let offsetBefore = Double(scroll.scrollOffset.y)
        let identity = bench.readerTopIdentity()
        let topBefore = identity.flatMap { bench.readerModelTop(identity: $0) }
        _ = bench.selectTab(0)
        NewsGateScene.spin(1.2)
        for _ in 0 ..< 2 {
            bench.setMode(expanded: !bench.isExpanded)
            NewsGateScene.spin(1.5)
        }
        _ = bench.selectTab(1)
        NewsGateScene.spin(1.5)
        let shownView = bench.loomView(.reader)
        let shownScroll = bench.scrollId(.reader).flatMap { shownView?.scrollElement(id: $0) }
        let offsetAfter = Double(shownScroll?.scrollOffset.y ?? -1)
        let topAfter = identity.flatMap { bench.readerModelTop(identity: $0) }
        let topDelta = abs(Double((topAfter ?? -9999) - (topBefore ?? 0)))
        step.set("offsetBefore", offsetBefore)
        step.set("offsetDeltaPt", abs(offsetAfter - offsetBefore))
        step.set("topRowDeltaPt", topDelta)
        step.set("sameTopRow", bench.readerTopIdentity() == identity ? 1 : 0)
        step.set("gate", topDelta <= 1 && abs(offsetAfter - offsetBefore) <= 1 && bench.readerTopIdentity() == identity ? 1 : 0)
        _ = bench.selectTab(0)
        NewsGateScene.spin(1.0)
        return step
    }

    static func idleCPU(name: String, host: NewsGateScene.NewsHost, clock: NewsGateClock) -> NewsGateStep {
        var step = NewsGateStep(name: name)
        clock.onFrame = nil
        clock.stop()
        let keepAlive = Timer(timeInterval: 1, repeats: true) { _ in }
        RunLoop.main.add(keepAlive, forMode: .common)
        defer { keepAlive.invalidate() }
        func rest(_ seconds: Double) {
            let until = CACurrentMediaTime() + seconds
            while CACurrentMediaTime() < until {
                autoreleasepool { _ = RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: until - CACurrentMediaTime())) }
            }
        }
        rest(10)
        print("news-idle window \(getpid())")
        fflush(stdout)
        let cpuBefore = Measure.processCPU()
        let mainBefore = Measure.mainCPU()
        let idleBefore = host.bench.loomView(.reader)?.metrics.idleWork ?? 0
        let started = CACurrentMediaTime()
        rest(5)
        let elapsed = (CACurrentMediaTime() - started) * 1000
        let percent = (Measure.processCPU() - cpuBefore) / elapsed * 100
        step.set("cpuPercent", percent)
        step.set("mainPercent", (Measure.mainCPU() - mainBefore) / elapsed * 100)
        step.set("readerIdleMs", (host.bench.loomView(.reader)?.metrics.idleWork ?? 0) - idleBefore)
        step.set("gate", percent < 3 ? 1 : 0)
        if let root = host.bench.loomView(.reader)?.window?.contentView {
            clock.start(root)
        }
        return step
    }

    static func hiddenAddedMode(name: String, host: NewsGateScene.NewsHost) -> NewsGateStep {
        var step = NewsGateStep(name: name)
        let bench = host.bench
        guard bench.selectTab(1) else {
            step.notes.append("no Added tab")
            return step
        }
        NewsGateScene.spin(1.5)
        guard let view = bench.loomView(.reader), let id = bench.scrollId(.reader), let scroll = view.scrollElement(id: id) else {
            _ = bench.selectTab(0)
            return step
        }
        view.scrollByUser(scroll, by: 1500)
        NewsGateScene.spin(1.0)
        let before = bench.readingPoint(scrollOffsetY: scroll.scrollOffset.y)
        _ = bench.selectTab(0)
        NewsGateScene.spin(1.2)
        bench.setMode(expanded: !bench.isExpanded)
        NewsGateScene.spin(1.5)
        _ = bench.selectTab(1)
        NewsGateScene.spin(0.08)
        let shownView = bench.loomView(.reader)
        let shownScroll = bench.scrollId(.reader).flatMap { shownView?.scrollElement(id: $0) }
        let early = shownScroll.flatMap { bench.readingPoint(scrollOffsetY: $0.scrollOffset.y) }
        let earlyTop = before.flatMap { bench.readerModelTop(identity: $0.identity) }
        NewsGateScene.spin(1.2)
        let late = shownScroll.flatMap { bench.readingPoint(scrollOffsetY: $0.scrollOffset.y) }
        let lateTop = before.flatMap { bench.readerModelTop(identity: $0.identity) }
        step.set("samePostEarly", early?.identity == before?.identity ? 1 : 0)
        step.set("samePostLate", late?.identity == before?.identity ? 1 : 0)
        let moved = abs(Double((lateTop ?? 0) - (earlyTop ?? 0)))
        step.set("movedAfterSlidePt", moved)
        step.set("gate", early?.identity == before?.identity && late?.identity == before?.identity && moved <= 1 ? 1 : 0)
        bench.setMode(expanded: !bench.isExpanded)
        NewsGateScene.spin(1.0)
        _ = bench.selectTab(0)
        NewsGateScene.spin(1.0)
        return step
    }

    static func feedbackGate(host: NewsGateScene.NewsHost, clock: NewsGateClock, identities: [String], report: (NewsGateStep) -> Void) {
        let only = ProcessInfo.processInfo.environment["NEWS_MODE_ONLY"]
        guard only.map({ "feedback.".hasPrefix($0) || $0.hasPrefix("feedback.") }) ?? true, identities.count > 120 else { return }
        _ = host.bench.selectTab(0)
        NewsGateScene.spin(1.0)
        for (index, expanded) in [true, false].enumerated() {
            host.bench.setMode(expanded: expanded)
            NewsGateScene.spin(1.2)
            var photo = identities.count / 4 + index * 40
            while photo < identities.count - 1, photo % 10 != 7 { photo += 1 }
            let target = identities[photo]
            host.bench.jumpToPostForBench(identity: target)
            NewsGateScene.spin(1.5)
            let mode = expanded ? "expanded" : "compact"
            let (hidden, panelKey) = feedbackStep(name: "feedback.\(mode).notInterested", host: host, clock: clock, action: { bench, view in
                guard let post = bench.readerPostKeys(top: view.minY - 2000, bottom: view.maxY + 2000).first(where: { $0.identity == target }) else { return nil }
                _ = bench.reader?.handle("newsSwipe", [.int(post.key), .string("notInterested")])
                return post.key
            })
            report(hidden)
            guard let panelKey else { continue }
            NewsGateScene.spin(0.6)
            let (undone, _) = feedbackStep(name: "feedback.\(mode).undo", host: host, clock: clock, panelAppears: false, action: { bench, view in
                let panels = bench.readerRowKeys(top: view.minY - 400, bottom: view.maxY + 400).filter { $0.kind == "panel" }
                guard let panel = panels.first else { return nil }
                _ = bench.reader?.handle("newsUndo", [.int(panel.key)])
                return panel.key
            })
            report(undone)
            _ = panelKey
            NewsGateScene.spin(0.8)
        }
        host.bench.setMode(expanded: true)
        NewsGateScene.spin(1.0)
    }

    private static func feedbackStep(name: String, host: NewsGateScene.NewsHost, clock: NewsGateClock, panelAppears: Bool = true, action: (NewsLoomBench, CGRect) -> Int?) -> (NewsGateStep, Int?) {
        var step = NewsGateStep(name: name)
        let bench = host.bench
        guard let reader = bench.loomView(.reader), let id = bench.scrollId(.reader), let scroll = reader.scrollElement(id: id) else {
            step.notes.append("no reader")
            return (step, nil)
        }
        let shotsDir = ProcessInfo.processInfo.environment["NEWS_MODE_SHOTS"]
        func viewport() -> CGRect { reader.rect(of: scroll) }
        struct Sample {
            let time: Double
            let layers: [Int: ObjectIdentifier]
            let opacity: [Int: Float]
            let rects: [Int: CGRect]
            let cards: [Int: Float]
            let restoring: Set<Int>
            let blocks: [Int: Float]
        }
        var samples: [Sample] = []
        var shots = 0
        var started: CFTimeInterval = 0
        func sample(_ now: CFTimeInterval) {
            let view = viewport()
            var layers: [Int: ObjectIdentifier] = [:]
            var opacities: [Int: Float] = [:]
            var rects: [Int: CGRect] = [:]
            var cards: [Int: Float] = [:]
            var restoring = Set<Int>()
            var blocks: [Int: Float] = [:]
            for entry in bench.readerRowKeys(top: scroll.scrollOffset.y - 200, bottom: scroll.scrollOffset.y + view.height + 200) {
                if let card = reader.element(id: "news_feedback_card_\(entry.key)"), let l = layer(of: card), presentedRect(l, upTo: reader.layer).intersects(view) {
                    cards[entry.key] = opacity(l, upTo: reader.layer)
                }
                if reader.element(id: "news_feedback_restore_\(entry.key)") != nil { restoring.insert(entry.key) }
                if let block = reader.element(id: "news_post_block_\(entry.key)"), let l = layer(of: block), presentedRect(l, upTo: reader.layer).intersects(view) {
                    blocks[entry.key] = opacity(l, upTo: reader.layer)
                }
                guard let element = reader.element(id: "news_row_\(entry.key)"), let l = layer(of: element) else { continue }
                let rect = presentedRect(l, upTo: reader.layer)
                guard rect.intersects(view) else { continue }
                layers[entry.key] = ObjectIdentifier(l)
                rects[entry.key] = rect
                var leafs: [Float] = []
                func walk(_ x: CALayer, _ depth: Int) {
                    guard depth < 6 else { return }
                    if x.contents != nil { leafs.append(opacity(x, upTo: reader.layer)) }
                    for c in x.sublayers ?? [] { walk(c, depth + 1) }
                }
                walk(l, 0)
                opacities[entry.key] = leafs.max() ?? 0
            }
            samples.append(Sample(time: now - started, layers: layers, opacity: opacities, rects: rects, cards: cards, restoring: restoring, blocks: blocks))
            if let shotsDir, shots < 45, let window = reader.window, let image = Shot.captureOnScreen(window) {
                let url = URL(fileURLWithPath: shotsDir).appendingPathComponent("\(name)-\(shots)-\(Int((now - started) * 1000))ms.png")
                try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
                shots += 1
            }
        }
        clock.reset()
        started = CACurrentMediaTime()
        clock.onFrame = { now in sample(now) }
        NewsGateScene.spin(0.2)
        let tapAt = CACurrentMediaTime() - started
        let shown = viewport()
        let key = action(bench, CGRect(x: 0, y: scroll.scrollOffset.y, width: shown.width, height: shown.height))
        NewsGateScene.spin(1.8)
        clock.onFrame = nil
        guard let key else {
            step.notes.append("no target")
            return (step, nil)
        }
        let settle = tapAt + 0.7
        let after = samples.filter { $0.time > settle }
        var recreated = 0
        var dips = 0
        var moved = 0
        var events: [String] = []
        for (previous, current) in zip(after, after.dropFirst()) {
            for (row, layer) in current.layers {
                if let before = previous.layers[row], before != layer {
                    recreated += 1
                    if events.count < 6 { events.append(String(format: "recreated %d at %.0f ms", row, (current.time - tapAt) * 1000)) }
                }
                if let before = previous.opacity[row], let now = current.opacity[row], before > 0.95, now < 0.9 {
                    dips += 1
                    if events.count < 6 { events.append(String(format: "dip %d %.2f at %.0f ms", row, now, (current.time - tapAt) * 1000)) }
                }
                if let before = previous.rects[row], let now = current.rects[row], abs(before.minY - now.minY) > 1 || abs(before.height - now.height) > 1 {
                    moved += 1
                    if events.count < 6 { events.append(String(format: "moved %d %.0f->%.0f h %.0f->%.0f at %.0f ms", row, before.minY, now.minY, before.height, now.height, (current.time - tapAt) * 1000)) }
                }
            }
        }
        var flashes = 0
        if panelAppears {
            var previous: [Int: Float] = [:]
            for sample in samples where sample.time > tapAt {
                for (panel, value) in sample.cards {
                    if let before = previous[panel], value < before - 0.08 {
                        flashes += 1
                        if events.count < 8 { events.append(String(format: "panel fades back %.2f->%.2f at %.0f ms", before, value, (sample.time - tapAt) * 1000)) }
                    }
                    previous[panel] = value
                }
            }
        }
        if panelAppears, let shownAt = samples.firstIndex(where: { sample in sample.time > tapAt && sample.cards.values.contains { $0 >= 0.9 } }) {
            let panels = Set(samples[shownAt].cards.filter { $0.value >= 0.9 }.keys)
            for sample in samples[shownAt...] {
                let dipped = panels.contains { key in sample.cards[key].map { $0 < 0.85 } ?? false }
                let postBack = sample.blocks[key].map { $0 > 0.1 } ?? false
                if dipped || postBack {
                    flashes += 1
                    if events.count < 8 { events.append(String(format: "%@ at %.0f ms", dipped ? "panel dip" : "post back", (sample.time - tapAt) * 1000)) }
                }
            }
        }
        var restoreFades = 0
        if !panelAppears {
            let before = Set(samples.last(where: { $0.time <= tapAt }).map { Array($0.layers.keys) } ?? [])
            let gone = samples.firstIndex(where: { $0.time > tapAt && !$0.restoring.contains(key) && $0.cards[key] == nil && $0.layers[key] == nil })
            if let gone {
                for sample in samples[gone...] {
                    for row in sample.layers.keys where !before.contains(row) {
                        let shown = sample.blocks[row] ?? sample.opacity[row] ?? 1
                        if shown < 0.99 {
                            restoreFades += 1
                            if events.count < 8 { events.append(String(format: "restored %d alpha %.2f at %.0f ms", row, shown, (sample.time - tapAt) * 1000)) }
                        }
                    }
                }
            }
        }
        step.set("restoreFadeFrames", Double(restoreFades))
        if let restoredAt = samples.firstIndex(where: { $0.time > tapAt && $0.restoring.contains(key) }) {
            for sample in samples[restoredAt...] where !sample.restoring.contains(key) {
                if let card = sample.cards[key], card > 0.1 {
                    flashes += 1
                    if events.count < 8 { events.append(String(format: "panel back %.2f at %.0f ms", card, (sample.time - tapAt) * 1000)) }
                }
            }
        }
        step.set("flashFrames", Double(flashes))
        step.set("frames", Double(samples.count))
        step.set("afterMorphFrames", Double(after.count))
        step.set("recreatedAfterMorph", Double(recreated))
        step.set("dimDipsAfterMorph", Double(dips))
        step.set("movedAfterMorph", Double(moved))
        step.set("gate", recreated == 0 && dips == 0 && moved == 0 && flashes == 0 && restoreFades == 0 ? 1 : 0)
        step.notes.append("target \(key) " + events.joined(separator: "; "))
        return (step, key)
    }
}
