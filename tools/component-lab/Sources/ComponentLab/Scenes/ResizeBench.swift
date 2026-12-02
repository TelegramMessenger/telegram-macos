import AppKit
import ColorPalette
@testable import LoomCore
@testable import LoomUI
import QuartzCore
import TGUIKit

enum ResizeBench {
    private static let words = [
        "message", "photo", "channel", "group", "secret", "chat", "sticker", "voice",
        "video", "call", "folder", "archive", "reply", "forward", "pinned", "story",
        "premium", "gift", "privacy", "settings", "notification", "contact", "online",
        "recently", "typing", "draft", "media", "link", "file", "location",
    ]

    private static func sentence(_ i: Int, words count: Int) -> String {
        var out: [String] = []
        out.reserveCapacity(count)
        var x = UInt64(i &* 2_654_435_761 &+ 97)
        for _ in 0 ..< count {
            x = x &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            out.append(words[Int((x >> 33) % UInt64(words.count))])
        }
        return out.joined(separator: " ")
    }

    static func notifyLiveStart(_ view: NSView) {
        view.viewWillStartLiveResize()
        for sub in view.subviews { notifyLiveStart(sub) }
    }

    static func notifyLiveEnd(_ view: NSView) {
        view.viewDidEndLiveResize()
        for sub in view.subviews { notifyLiveEnd(sub) }
    }

    private static func sumLiveVersions(_ layer: CALayer?) -> Int {
        guard let layer else { return 0 }
        var total = (layer as? LiveTextLayer)?.version ?? 0
        for sub in layer.sublayers ?? [] { total += sumLiveVersions(sub) }
        return total
    }

    private static func makeWindow(size: NSSize, env: LabEnv) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: -12000, y: -12000, width: size.width, height: size.height),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.colorSpace = .sRGB
        window.appearance = NSAppearance(named: env.dark ? .darkAqua : .aqua)
        window.hasShadow = false
        window.orderFrontRegardless()
        return window
    }

    private static func listSource() -> String {
        """
        state head = []
        state pinned = []
        state rest = []
        ScrollView {
            List(spacing: 0) {
                for row in head key row.id {
                    HStack(spacing: 10, alignment: .center) {
                        Circle().frame(width: 44, height: 44).fill(.accent)
                        VStack(spacing: 2, alignment: .leading) {
                            HStack(spacing: 4) {
                                Text(row.title).font(size: 14, weight: "medium").lineLimit(1)
                                Spacer()
                                Text(row.date).font(size: 12).foreground(.secondary).lineLimit(1).priority(1)
                            }.fillWidth()
                            Text(row.preview).font(size: 13).foreground(.secondary).lineLimit(2).fillWidth()
                        }.grow()
                    }.padding(h: 12, v: 8).frame(height: 70).fillWidth()
                }
                if count(pinned) > 0 {
                    VStack(spacing: 0) {
                        for row in pinned key row.id {
                            HStack(spacing: 10, alignment: .center) {
                                Circle().frame(width: 44, height: 44).fill(.accent)
                                VStack(spacing: 2, alignment: .leading) {
                                    HStack(spacing: 4) {
                                        Text(row.title).font(size: 14, weight: "medium").lineLimit(1)
                                        Spacer()
                                        Text(row.date).font(size: 12).foreground(.secondary).lineLimit(1).priority(1)
                                    }.fillWidth()
                                    Text(row.preview).font(size: 13).foreground(.secondary).lineLimit(2).fillWidth()
                                }.grow()
                            }.padding(h: 12, v: 8).frame(height: 70).fillWidth()
                        }
                    }.fillWidth()
                }
                for row in rest key row.id {
                    HStack(spacing: 10, alignment: .center) {
                        Circle().frame(width: 44, height: 44).fill(.accent)
                        VStack(spacing: 2, alignment: .leading) {
                            HStack(spacing: 4) {
                                Text(row.title).font(size: 14, weight: "medium").lineLimit(1)
                                Spacer()
                                Text(row.date).font(size: 12).foreground(.secondary).lineLimit(1).priority(1)
                            }.fillWidth()
                            Text(row.preview).font(size: 13).foreground(.secondary).lineLimit(2).fillWidth()
                        }.grow()
                    }.padding(h: 12, v: 8).frame(height: 70).fillWidth()
                }
            }
        }.background(.card).fillWidth().fillHeight()
        """
    }

    private static func listState() -> [String: Value] {
        func row(_ i: Int) -> Value {
            let preview = i % 3 == 0
                ? "Short note \(i)"
                : sentence(i + 17, words: 8 + (i % 14))
            return .record([
                "id": .string("r\(i)"),
                "title": .string("\(sentence(i, words: 2).capitalized) \(i)"),
                "date": .string(String(format: "%02d:%02d", (i / 60) % 24, i % 60)),
                "preview": .string(preview),
            ])
        }
        return [
            "head": .list([row(0)]),
            "pinned": .list((1 ..< 5).map(row)),
            "rest": .list((5 ..< 2005).map(row)),
        ]
    }

    private static func settingsSource() -> String {
        var rows: [String] = []
        for s in 0 ..< 8 {
            rows.append("Text(\"SECTION \(s + 1) SETTINGS\").font(size: 12, weight: \"medium\").foreground(.secondary).padding(leading: 16, top: 14, bottom: 4).fillWidth()")
            var cardRows: [String] = []
            for r in 0 ..< 5 {
                let idx = s * 5 + r
                cardRows.append("""
                HStack(spacing: 8) {
                    Text("Setting Option Number \(idx + 1) Label").font(size: 14).lineLimit(1).fillWidth()
                    Text("Value \(idx + 1)").font(size: 14).foreground(.secondary).textAlign(.trailing).lineLimit(1)
                }.padding(h: 14, v: 10).fillWidth()
                """)
            }
            rows.append("VStack(spacing: 0) { \(cardRows.joined(separator: "\n")) }.background(.card).cornerRadius(10).padding(h: 16).fillWidth()")
            let footer = "Configure how Telegram handles \(sentence(s + 3, words: 16)) across your devices and synced sessions."
            if s % 2 == 0 {
                rows.append("Text(\"\(footer) See [more details](https://telegram.org) here.\").font(size: 12).foreground(.secondary).markdown().padding(h: 20, v: 6).fillWidth()")
            } else {
                rows.append("Text(\"\(footer)\").font(size: 12).foreground(.secondary).padding(h: 20, v: 6).fillWidth()")
            }
        }
        return """
        ScrollView {
            VStack(spacing: 0) {
                \(rows.joined(separator: "\n"))
            }.fillWidth()
        }.background(.background).fillWidth().fillHeight()
        """
    }

    private static func gridSource() -> String {
        """
        state items = []
        ScrollView {
            LazyGrid(columns: 3, spacing: 8, rowSpacing: 8, cellHeight: 110) {
                for item in items key item.id {
                    VStack(spacing: 4, alignment: .leading) {
                        Rect().fill(.accent).cornerRadius(8).frame(height: 76).fillWidth()
                        Text(item.title).font(size: 12, weight: "medium").lineLimit(1).fillWidth()
                    }.padding(4).background(.card).cornerRadius(10)
                }
            }.padding(12)
        }.background(.background).fillWidth().fillHeight()
        """
    }

    private static func gridState() -> [String: Value] {
        .init(uniqueKeysWithValues: [(
            "items",
            Value.list((0 ..< 1000).map { i in
                .record(["id": .int(i), "title": .string("Media Item \(i)")])
            })
        )])
    }

    private static func runLoomCase(
        name: String,
        source: String,
        state: [String: Value],
        startWidth: CGFloat,
        endWidth: CGFloat,
        height: CGFloat,
        scrollBy: CGFloat = 0,
        lazyKeep: CGFloat? = nil
    ) {
        LoomCaches.purge()
        let env = Runner.env(dark: false)
        guard let doc = try? LabLoom.compile(source),
              let encoded = try? Document(data: doc.encoded()) else {
            print("resize \(name): compile failed")
            return
        }
        let startSize = NSSize(width: startWidth, height: height)
        let window = makeWindow(size: startSize, env: env)
        let view = LabLoom.make(encoded, env: env, size: startSize, state: state)
        if let lazyKeep { view.lazyKeep = lazyKeep }
        view.autoresizingMask = [.width, .height]
        window.contentView = view
        view.updateNow()
        CATransaction.flush()
        if scrollBy > 0, let scroller = view.firstScroll() {
            var remaining = scrollBy
            while remaining > 0 {
                let dy = min(remaining, 400)
                view.scroll(scroller, by: dy)
                remaining -= dy
            }
            for _ in 0 ..< 25 {
                view.waitForTextWarming()
                RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
            }
            CATransaction.flush()
        }
        view.waitForTextWarming()
        pump(0.15)
        let memBefore = PerfSide.footprintKB()

        var widths: [CGFloat] = []
        var w = startWidth + 1
        while w <= endWidth {
            widths.append(w)
            w += 1
        }
        w = endWidth - 1
        while w >= startWidth {
            widths.append(w)
            w -= 1
        }

        let measures0 = view.layoutEngine.measureCount
        let layouts0 = view.textSystem.layouts
        let mainLayouts0 = view.textSystem.mainLayouts
        let warmed0 = view.textSystem.warmed
        let walks0 = view.layoutEngine.listWalks
        let live0 = sumLiveVersions(view.layer)
        let raster0 = TextRasterizer.shared.rendered
        let renders0 = view.renderer.renders

        var stepWalls: [Double] = []
        stepWalls.reserveCapacity(widths.count)
        var memPeak = memBefore

        let main0 = PerfSide.mainCPUMS()
        let proc0 = PerfSide.cpuMS()
        let counts0 = PerfSide.counts()
        let procCounts0 = PerfSide.processCounts()
        let wallStart = CACurrentMediaTime()

        notifyLiveStart(view)
        for (idx, nextW) in widths.enumerated() {
            let t0 = CACurrentMediaTime()
            autoreleasepool {
                window.setContentSize(NSSize(width: nextW, height: height))
                window.layoutIfNeeded()
                window.displayIfNeeded()
                CATransaction.flush()
            }
            stepWalls.append((CACurrentMediaTime() - t0) * 1000)
            if idx % 40 == 39 {
                memPeak = max(memPeak, PerfSide.footprintKB())
            }
        }
        let endT0 = CACurrentMediaTime()
        autoreleasepool {
            notifyLiveEnd(view)
            window.layoutIfNeeded()
            window.displayIfNeeded()
            CATransaction.flush()
        }
        let endMs = (CACurrentMediaTime() - endT0) * 1000
        let wallTotal = (CACurrentMediaTime() - wallStart) * 1000
        let mainTotal = PerfSide.mainCPUMS() - main0
        let procTotal = PerfSide.cpuMS() - proc0
        let counts1 = PerfSide.counts()

        view.waitForTextWarming()
        pump(0.1)
        let procAfterWarm = PerfSide.cpuMS() - proc0
        let procCountsAfterWarm = PerfSide.processCounts()
        let memAfter = PerfSide.footprintKB()
        memPeak = max(memPeak, memAfter)

        let sorted = stepWalls.sorted()
        let steps = Double(widths.count)
        let wallP50 = sorted[sorted.count / 2]
        let wallP95 = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
        let wallMax = sorted.last ?? 0
        let wallMean = stepWalls.reduce(0, +) / steps
        let mainPerStep = mainTotal / steps
        let mainKInstr = (counts1.0 - counts0.0) * 1000 / steps
        let procKInstr = (procCountsAfterWarm.0 - procCounts0.0) * 1000 / steps
        let measures = Double(view.layoutEngine.measureCount - measures0) / steps
        let shapes = Double(view.textSystem.layouts - layouts0) / steps
        let mainShapes = Double(view.textSystem.mainLayouts - mainLayouts0) / steps
        let warmed = view.textSystem.warmed - warmed0
        let walks = view.layoutEngine.listWalks - walks0
        let liveRedraws = sumLiveVersions(view.layer) - live0
        let rasterDraws = TextRasterizer.shared.rendered - raster0
        let renders = Double(view.renderer.renders - renders0) / steps

        print(String(
            format: "resize %@: steps=%d mainPerStep=%.3fms wallMean=%.3fms wallP50=%.3fms wallP95=%.3fms wallMax=%.3fms endMs=%.3fms wallTotal=%.1fms mainTotal=%.1fms procTotal=%.1fms procWithWarm=%.1fms mainKInstr=%.1f procKInstr=%.1f measures=%.1f shapes=%.2f mainShapes=%.2f warmed=%d walks=%d liveRedraws=%d rasters=%d renders=%.2f memPeakDeltaKB=%.0f memAfterDeltaKB=%.0f",
            name, widths.count, mainPerStep, wallMean, wallP50, wallP95, wallMax, endMs,
            wallTotal, mainTotal, procTotal, procAfterWarm, mainKInstr, procKInstr,
            measures, shapes, mainShapes, warmed, walks, liveRedraws, rasterDraws, renders,
            memPeak - memBefore, memAfter - memBefore
        ))

        window.contentView = nil
        window.orderOut(nil)
        window.close()
    }

    private static func runEdgeCase() {
        let env = Runner.env(dark: false)
        let startSize = NSSize(width: 400, height: 600)
        let window = makeWindow(size: startSize, env: env)
        let host = View(frame: NSRect(origin: .zero, size: startSize))
        host.autoresizingMask = [.width, .height]
        let top = EdgeEffectView(frame: NSRect(x: 0, y: 0, width: 400, height: 80))
        let bottom = EdgeEffectView(frame: NSRect(x: 0, y: 520, width: 400, height: 80))
        host.addSubview(top)
        host.addSubview(bottom)
        window.contentView = host

        func apply(_ size: NSSize) {
            let topRect = NSRect(x: 0, y: 0, width: size.width, height: min(140, size.height * 0.18))
            let bottomRect = NSRect(x: 0, y: size.height - min(140, size.height * 0.18), width: size.width, height: min(140, size.height * 0.18))
            let fade = min(0.5, 60 / max(1, size.width))
            top.frame = topRect
            top.update(
                color: env.palette.background,
                blur: EdgeEffectView.Blur(rect: topRect, edgeSize: 60, radius: 12),
                alpha: 0.75,
                edge: .top,
                edgeSize: 60,
                rect: topRect,
                transition: .immediate,
                horizontalFade: fade
            )
            bottom.frame = bottomRect
            bottom.update(
                color: env.palette.background,
                blur: EdgeEffectView.Blur(rect: bottomRect, edgeSize: 60, radius: 12),
                alpha: 0.75,
                edge: .bottom,
                edgeSize: 60,
                rect: bottomRect,
                transition: .immediate,
                horizontalFade: fade
            )
        }

        apply(startSize)
        CATransaction.flush()
        pump(0.1)
        let memBefore = PerfSide.footprintKB()

        var sizes: [NSSize] = []
        for i in 1 ... 100 { sizes.append(NSSize(width: 400 + CGFloat(i), height: 600)) }
        for i in 1 ... 100 { sizes.append(NSSize(width: 500 - CGFloat(i), height: 600)) }
        for i in 1 ... 100 { sizes.append(NSSize(width: 400, height: 600 + CGFloat(i))) }
        for i in 1 ... 100 { sizes.append(NSSize(width: 400, height: 700 - CGFloat(i))) }

        var stepWalls: [Double] = []
        stepWalls.reserveCapacity(sizes.count)
        var memPeak = memBefore
        let main0 = PerfSide.mainCPUMS()
        let proc0 = PerfSide.cpuMS()
        let counts0 = PerfSide.counts()
        let wallStart = CACurrentMediaTime()

        for (idx, s) in sizes.enumerated() {
            let t0 = CACurrentMediaTime()
            autoreleasepool {
                window.setContentSize(s)
                apply(s)
                window.displayIfNeeded()
                CATransaction.flush()
            }
            stepWalls.append((CACurrentMediaTime() - t0) * 1000)
            if idx % 80 == 79 { memPeak = max(memPeak, PerfSide.footprintKB()) }
        }
        let wallTotal = (CACurrentMediaTime() - wallStart) * 1000
        let mainTotal = PerfSide.mainCPUMS() - main0
        let procTotal = PerfSide.cpuMS() - proc0
        let counts1 = PerfSide.counts()
        let memAfter = PerfSide.footprintKB()
        memPeak = max(memPeak, memAfter)

        let sorted = stepWalls.sorted()
        let steps = Double(sizes.count)
        print(String(
            format: "resize edge: steps=%d mainPerStep=%.3fms wallMean=%.3fms wallP50=%.3fms wallP95=%.3fms wallMax=%.3fms wallTotal=%.1fms mainTotal=%.1fms procTotal=%.1fms mainKInstr=%.1f memPeakDeltaKB=%.0f memAfterDeltaKB=%.0f",
            sizes.count, mainTotal / steps, stepWalls.reduce(0, +) / steps,
            sorted[sorted.count / 2], sorted[min(sorted.count - 1, Int(steps * 0.95))], sorted.last ?? 0,
            wallTotal, mainTotal, procTotal, (counts1.0 - counts0.0) * 1000 / steps,
            memPeak - memBefore, memAfter - memBefore
        ))

        window.contentView = nil
        window.orderOut(nil)
        window.close()
    }

    private final class CountingController: ViewController, LoomSplitPane {
        var resizeCalls = 0
        var hostedLoom: LoomView?
        var splitPaneView: NSView { view }
        var splitPaneIsLoaded: Bool { isLoaded() }
        var splitPaneInsets: NSEdgeInsets { insets }
        func splitPanePrepare(frame: NSRect) { _frameRect = frame }
        func splitPaneSetSlot(leading: CGFloat, trailing: CGFloat) {
            setSlotInsets(leading: leading, trailing: trailing, relayout: true)
        }
        func splitPaneSetSlot(leading: CGFloat, trailing: CGFloat, relayout: Bool) {
            setSlotInsets(leading: leading, trailing: trailing, relayout: relayout)
        }
        override func viewDidResized(_ size: NSSize) {
            resizeCalls += 1
            super.viewDidResized(size)
            if let loom = hostedLoom {
                let w = max(1, size.width - slotLeadingInset - slotTrailingInset)
                loom.frame = NSRect(x: slotLeadingInset, y: 0, width: w, height: size.height)
            }
        }
    }

    private static func runSplitCase() {
        LoomCaches.purge()
        let env = Runner.env(dark: false)
        let startSize = NSSize(width: 550, height: 650)
        let window = makeWindow(size: startSize, env: env)
        let split = LoomSplitView(frame: NSRect(origin: .zero, size: startSize))
        split.autoresizingMask = [.width, .height]
        split.canChangeState = false
        let left = CountingController(frame: NSRect(x: 0, y: 0, width: 200, height: 650))
        let right = CountingController(frame: NSRect(x: 0, y: 0, width: 550, height: 650))
        let trailing = CountingController(frame: NSRect(x: 0, y: 0, width: 280, height: 650))
        _ = left.view
        _ = right.view
        _ = trailing.view
        if let doc = try? LabLoom.compile(settingsSource()), let encoded = try? Document(data: doc.encoded()) {
            let loom = LabLoom.make(encoded, env: env, size: NSSize(width: 350, height: 650), state: [:])
            right.hostedLoom = loom
            right.view.addSubview(loom)
            loom.updateNow()
        }
        split.add(pane: left, proportion: LoomSplitProportion(min: 300, max: 350))
        split.add(pane: right, proportion: LoomSplitProportion(min: 350, max: .greatestFiniteMagnitude))
        window.contentView = split
        split.setTrailing(pane: trailing, width: 280, minimumLeadingWidth: 350, overlayWhenNarrow: true)
        split.layoutSubtreeIfNeeded()
        CATransaction.flush()

        right.resizeCalls = 0
        left.resizeCalls = 0
        trailing.resizeCalls = 0
        let renders0 = right.hostedLoom?.renderer.renders ?? 0

        var widths: [CGFloat] = []
        for i in 1 ... 100 { widths.append(550 + CGFloat(i)) }
        for i in 1 ... 100 { widths.append(650 - CGFloat(i)) }

        var stepWalls: [Double] = []
        stepWalls.reserveCapacity(widths.count)
        let main0 = PerfSide.mainCPUMS()
        let counts0 = PerfSide.counts()
        let wallStart = CACurrentMediaTime()

        notifyLiveStart(split)
        for w in widths {
            let t0 = CACurrentMediaTime()
            autoreleasepool {
                window.setContentSize(NSSize(width: w, height: 650))
                split.layoutSubtreeIfNeeded()
                CATransaction.flush()
            }
            stepWalls.append((CACurrentMediaTime() - t0) * 1000)
        }
        notifyLiveEnd(split)
        let wallTotal = (CACurrentMediaTime() - wallStart) * 1000
        let mainTotal = PerfSide.mainCPUMS() - main0
        let counts1 = PerfSide.counts()
        let sorted = stepWalls.sorted()
        let steps = Double(widths.count)
        let renders = (right.hostedLoom?.renderer.renders ?? 0) - renders0
        print(String(
            format: "resize split: steps=%d mainPerStep=%.3fms wallMean=%.3fms wallP50=%.3fms wallP95=%.3fms wallTotal=%.1fms mainTotal=%.1fms mainKInstr=%.1f rightResizes=%d leftResizes=%d trailingResizes=%d loomRenders=%d",
            widths.count, mainTotal / steps, stepWalls.reduce(0, +) / steps,
            sorted[sorted.count / 2], sorted[min(sorted.count - 1, Int(steps * 0.95))],
            wallTotal, mainTotal, (counts1.0 - counts0.0) * 1000 / steps,
            right.resizeCalls, left.resizeCalls, trailing.resizeCalls, renders
        ))

        window.contentView = nil
        window.orderOut(nil)
        window.close()
    }

    private static func controlsSource() -> String {
        var states: [String] = ["state q = \"\"", "state time = 540"]
        var rows: [String] = [
            "SearchField(\"Search settings\", text: $q).id(\"search\").fillWidth().padding(h: 16, v: 8)",
        ]
        for i in 0 ..< 12 {
            states.append("state f\(i) = \"Value \(i + 1)\"")
            rows.append("""
            HStack(spacing: 8, alignment: .center) {
                Text("Field \(i + 1)").font(size: 13).foreground(.secondary).frame(width: 72).tooltip("Help for field \(i + 1)")
                TextField("Enter value \(i + 1)", text: $f\(i)).frame(height: 24).fillWidth()
                Text("?").font(size: 12, weight: "medium").foreground(.secondary).padding(h: 6, v: 2).tooltip("Detailed tooltip description for option \(i + 1)")
            }.padding(h: 12, v: 6).background(.card).cornerRadius(8).padding(h: 16, v: 3).fillWidth()
            """)
        }
        rows.append("""
        HStack(spacing: 8, alignment: .center) {
            Text("Schedule").font(size: 13).tooltip("Schedule tooltip")
            Spacer()
            TimePicker(time: time).frame(width: 110, height: 28)
        }.padding(h: 12, v: 6).background(.card).cornerRadius(8).padding(h: 16, v: 3).fillWidth()
        """)
        return """
        \(states.joined(separator: "\n"))
        ScrollView {
            VStack(spacing: 0) {
                \(rows.joined(separator: "\n"))
            }.fillWidth()
        }.background(.background).fillWidth().fillHeight()
        """
    }

    static func run(_ target: String) {
        let all = target == "all"
        if all || target == "list" {
            runLoomCase(name: "list", source: listSource(), state: listState(), startWidth: 300, endWidth: 400, height: 800, scrollBy: 20_000, lazyKeep: 10)
        }
        if all || target == "settings" {
            runLoomCase(name: "settings", source: settingsSource(), state: [:], startWidth: 380, endWidth: 480, height: 800)
        }
        if all || target == "grid" {
            runLoomCase(name: "grid", source: gridSource(), state: gridState(), startWidth: 360, endWidth: 460, height: 800, scrollBy: 12_000, lazyKeep: 10)
        }
        if all || target == "controls" {
            runLoomCase(name: "controls", source: controlsSource(), state: [:], startWidth: 360, endWidth: 460, height: 800)
        }
        if all || target == "edge" {
            runEdgeCase()
        }
        if all || target == "split" {
            runSplitCase()
        }
        if target == "main-split" {
            MainSplitLab.bench()
        }
    }
}
