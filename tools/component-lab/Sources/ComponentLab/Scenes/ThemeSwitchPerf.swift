import AppKit
import LoomCore
@testable import LoomUI
import TGUIKit

enum ThemeSwitchPerf {
    static let size = NSSize(width: 420, height: 720)

    static let flatSource = """
    state items = []
    ScrollView {
        List {
            for item in items key item.id {
                VStack(spacing: 0) {
                    HStack(spacing: 10, alignment: .top) {
                        Circle().frame(width: 44, height: 44).fill(.accent)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(item.t).font(size: 13, weight: "medium").lineLimit(1)
                                Spacer()
                                Text(item.d).font(size: 11.5).foreground(.secondary)
                            }
                            Text(item.b).font(size: 13).foreground(.secondary).lineLimit(2)
                        }
                    }.padding(leading: 12, trailing: 12, top: 8, bottom: 8).fillWidth()
                    Divider().padding(leading: 66)
                }
            }
        }
    }.frame(width: \(Int(size.width)), height: \(Int(size.height))).background(.card)
    """

    static let richSource = """
    state items = []
    state flag = true
    ScrollView {
        List {
            for item in items key item.id {
                VStack(spacing: 0) {
                    HStack(spacing: 10, alignment: .center) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(spans: item.titleSpans).font(size: 13).lineLimit(1)
                            Text(spans: item.bodySpans).font(size: 13).foreground(.secondary).lineLimit(2)
                        }.fillWidth()
                        Toggle(isOn: $flag)
                    }.padding(leading: 12, trailing: 12, top: 8, bottom: 8).fillWidth()
                    Divider().padding(leading: 12)
                }.background(.card)
            }
        }
    }.frame(width: \(Int(size.width)), height: \(Int(size.height))).background(.background)
    """

    static func flatItems(_ rows: Int) -> Value {
        let shape = LoomShape.of(sorted: ["b", "d", "id", "t"])
        return .list((0 ..< rows).map { i in
            let r = ImageListScroll.textRow(i)
            return .record(LoomRecord(shape: shape, values: [
                .string(r.body),
                .string(String(format: "%02d:%02d", (i / 60) % 24, i % 60)),
                .int(i),
                .string(r.title),
            ]))
        })
    }

    static func richItems(_ rows: Int) -> Value {
        let shape = LoomShape.of(sorted: ["bodySpans", "id", "titleSpans"])
        return .list((0 ..< rows).map { i in
            let r = ImageListScroll.textRow(i)
            let head = "User \(i) "
            let tag = "#\(i % 17)"
            var r0 = LoomRun(location: 0, length: head.utf16.count)
            r0.weight = "semibold"
            var r1 = LoomRun(location: head.utf16.count, length: tag.utf16.count)
            r1.color = .token("accent")
            let titleSpans = LoomParsedSpans(LoomRichText(string: head + tag, runs: [r0, r1]))
            let prefix = "Link "
            var b0 = LoomRun(location: 0, length: prefix.utf16.count)
            b0.color = .token("link")
            b0.link = "https://t.me/\(i)"
            let b1 = LoomRun(location: prefix.utf16.count, length: r.body.utf16.count)
            let bodySpans = LoomParsedSpans(LoomRichText(string: prefix + r.body, runs: [b0, b1]))
            return .record(LoomRecord(shape: shape, values: [.spans(bodySpans), .int(i), .spans(titleSpans)]))
        })
    }

    static func median(_ xs: [Double]) -> Double {
        guard !xs.isEmpty else { return 0 }
        let s = xs.sorted()
        return s[s.count / 2]
    }

    static func pct(_ xs: [Double], _ p: Double) -> Double {
        guard !xs.isEmpty else { return 0 }
        let s = xs.sorted()
        return s[min(s.count - 1, Int(Double(s.count) * p))]
    }

    static let budget = 1000.0 / 120.0

    static func drops(_ ms: Double) -> Int {
        ms > budget ? max(1, Int(ceil(ms / budget)) - 1) : 0
    }

    static func variantTheme(base: LoomTheme, step: Int) -> LoomTheme {
        var t = base
        let accents: [UInt32] = [0x2481cc, 0x3e88f7, 0x2ea043, 0xd97706, 0x9333ea, 0xe11d48]
        let links: [UInt32] = [0x1d6fb8, 0x5ea2ff, 0x22863a, 0xb45309, 0x7e22ce, 0xbe123c]
        let texts: [UInt32] = [0x111111, 0xf2f2f2, 0x161b22, 0xe8edf2, 0x1a1523, 0xf5f0fa]
        t.colors["accent"] = LoomTheme.rgb(accents[step % accents.count])
        t.colors["link"] = LoomTheme.rgb(links[step % links.count])
        t.colors["text"] = LoomTheme.rgb(texts[step % texts.count])
        return t
    }

    struct Settle {
        var cpuMs = 0.0
        var mInstr = 0.0
        var drops = 0
        var longestMs = 0.0
    }

    static func settle(_ seconds: Double) -> Settle {
        var s = Settle()
        let end = CACurrentMediaTime() + seconds
        while CACurrentMediaTime() < end {
            let c0 = PerfSide.mainCPUMS(), i0 = PerfSide.counts().0
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(1.0 / 240))
            let ms = PerfSide.mainCPUMS() - c0
            s.cpuMs += ms
            s.mInstr += PerfSide.counts().0 - i0
            s.drops += drops(ms)
            s.longestMs = max(s.longestMs, ms)
        }
        return s
    }

    struct Scenario {
        var syncMs: [Double] = []
        var syncCPUMs: [Double] = []
        var syncMInstr: [Double] = []
        var settleMInstr: [Double] = []
        var drops = 0
        var longestMs = 0.0
        var postScrollCPUMs: [Double] = []
        var postScrollMInstr = 0.0

        mutating func switchTo(_ apply: () -> Void) {
            let c0 = PerfSide.mainCPUMS(), i0 = PerfSide.counts().0
            let t0 = CACurrentMediaTime()
            apply()
            CATransaction.flush()
            let wall = (CACurrentMediaTime() - t0) * 1000
            let cpu = PerfSide.mainCPUMS() - c0
            let instr = PerfSide.counts().0 - i0
            let s = settle(0.25)
            syncMs.append(wall)
            syncCPUMs.append(cpu)
            syncMInstr.append(instr)
            settleMInstr.append(instr + s.mInstr)
            drops += self.drops(cpu) + s.drops
            longestMs = max(longestMs, cpu, s.longestMs)
        }

        func drops(_ ms: Double) -> Int { ThemeSwitchPerf.drops(ms) }

        mutating func scrollAfter(_ view: LoomView) {
            guard let sc = view.firstScroll() else { return }
            let i0 = PerfSide.counts().0
            for k in 0 ..< 40 {
                let dir: CGFloat = k < 20 ? -37 : 37
                let c0 = PerfSide.mainCPUMS()
                view.scroll(sc, by: dir)
                CATransaction.flush()
                let ms = PerfSide.mainCPUMS() - c0
                postScrollCPUMs.append(ms)
                drops += ThemeSwitchPerf.drops(ms)
                longestMs = max(longestMs, ms)
                let s = settle(0.006)
                drops += s.drops
                longestMs = max(longestMs, s.longestMs)
            }
            postScrollMInstr = PerfSide.counts().0 - i0
        }

        func print(_ p: String) {
            Swift.print("perf \(p)SyncMs=\(median(syncMs))")
            Swift.print("perf \(p)SyncCPUMs=\(median(syncCPUMs))")
            Swift.print("perf \(p)SyncMInstr=\(median(syncMInstr))")
            Swift.print("perf \(p)SettleMInstr=\(median(settleMInstr))")
            Swift.print("perf \(p)Drops=\(Double(drops))")
            Swift.print("perf \(p)LongestMs=\(longestMs)")
            Swift.print("perf \(p)PostScrollP95Ms=\(pct(postScrollCPUMs, 0.95))")
            Swift.print("perf \(p)PostScrollMInstr=\(postScrollMInstr)")
        }
    }

    static func scrollFar(_ view: LoomView, steps: Int) {
        guard let sc = view.firstScroll() else { return }
        for k in 0 ..< steps {
            view.scroll(sc, by: 37)
            if k % 5 == 4 { pump(0.004) }
        }
        CATransaction.flush()
        pump(0.08)
    }

    static func runSide(rows: Int) {
        let lightEnv = Runner.env(dark: false)
        let darkEnv = Runner.env(dark: true)
        let lightTheme = LabLoom.theme(lightEnv)
        let darkTheme = LabLoom.theme(darkEnv)
        guard let flatDoc = try? Document(data: LabLoom.compile(flatSource).encoded()),
              let richDoc = try? Document(data: LabLoom.compile(richSource).encoded()) else {
            print("compile failed")
            return
        }
        let flatData = flatItems(rows)
        let richData = richItems(rows)
        pump(0.15)
        let mem0 = PerfSide.footprintKB()

        let fgHost = LabSide(origin: NSPoint(x: 40, y: 40), size: size, env: lightEnv)
        let fgView = LabLoom.make(flatDoc, env: lightEnv, size: size, state: ["items": flatData])
        fgHost.loomView = fgView
        fgHost.install(fgView)
        fgView.updateNow()

        var hiddenHosts: [LabSide] = []
        var hiddenViews: [LoomView] = []
        for idx in 0 ..< 5 {
            let h = LabSide(origin: NSPoint(x: 480 + CGFloat(idx * 20), y: 40), size: size, env: lightEnv)
            let v = LabLoom.make(flatDoc, env: lightEnv, size: size, state: ["items": flatData])
            h.loomView = v
            h.install(v)
            v.updateNow()
            scrollFar(v, steps: 40)
            if idx < 2 { v.removeFromSuperview() } else { v.isHidden = true }
            hiddenHosts.append(h)
            hiddenViews.append(v)
        }

        scrollFar(fgView, steps: 300)
        let flatSlots = fgView.renderer.themeBindings.count
        let flatLive = fgView.themeBindingCount

        var flat = Scenario()
        var all = Scenario()
        for step in 0 ..< 6 {
            let target = variantTheme(base: step % 2 == 0 ? darkTheme : lightTheme, step: step)
            flat.switchTo { fgView.theme = target }
            all.switchTo { for v in hiddenViews { v.theme = target } }
        }
        flat.scrollAfter(fgView)

        var reveal = Scenario()
        reveal.switchTo {
            for (idx, view) in hiddenViews.enumerated() {
                if idx < 2 { hiddenHosts[idx].canvas.addSubview(view) } else { view.isHidden = false }
                view.updateNow()
            }
        }

        for (idx, view) in hiddenViews.enumerated() {
            if idx < 2 { view.removeFromSuperview() } else { view.isHidden = true }
        }
        var hiddenBurst = Scenario()
        hiddenBurst.switchTo {
            for step in 0 ..< 5 {
                let target = variantTheme(base: step % 2 == 0 ? darkTheme : lightTheme, step: step)
                for view in hiddenViews { view.theme = target }
            }
        }
        var burstReveal = Scenario()
        burstReveal.switchTo {
            for (idx, view) in hiddenViews.enumerated() {
                if idx < 2 { hiddenHosts[idx].canvas.addSubview(view) } else { view.isHidden = false }
                view.updateNow()
            }
        }

        let richHost = LabSide(origin: NSPoint(x: 40, y: 100), size: size, env: lightEnv)
        let richView = LabLoom.make(richDoc, env: lightEnv, size: size, state: ["items": richData])
        richHost.loomView = richView
        richHost.install(richView)
        richView.updateNow()
        scrollFar(richView, steps: 200)
        let richSlots = richView.renderer.themeBindings.count

        var rich = Scenario()
        for step in 0 ..< 6 {
            let target = variantTheme(base: step % 2 == 0 ? darkTheme : lightTheme, step: step)
            rich.switchTo { richView.theme = target }
        }
        rich.scrollAfter(richView)

        let memoryKB = PerfSide.footprintKB() - mem0
        print("perf flatSlots=\(Double(flatSlots))")
        print("perf flatLive=\(Double(flatLive))")
        print("perf richSlots=\(Double(richSlots))")
        flat.print("flat")
        all.print("hidden")
        reveal.print("reveal")
        hiddenBurst.print("hiddenBurst")
        burstReveal.print("burstReveal")
        rich.print("rich")
        print("perf memoryKB=\(memoryKB)")
        fgHost.close()
        richHost.close()
        for h in hiddenHosts { h.close() }
    }

    static func report(rows: Int, runs: Int) -> [String] {
        var samples: [String: [Double]] = [:]
        var order: [String] = []
        for _ in 0 ..< runs {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
            p.arguments = ["--theme-switch-side", String(rows)]
            let pipe = Pipe()
            p.standardOutput = pipe
            try? p.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            for line in String(decoding: data, as: UTF8.self).split(separator: "\n") where line.hasPrefix("perf ") {
                let kv = line.dropFirst(5).split(separator: "=")
                guard kv.count == 2, let d = Double(kv[1]) else { continue }
                let k = String(kv[0])
                if samples[k] == nil { order.append(k) }
                samples[k, default: []].append(d)
            }
        }
        var lines = ["theme-switch-perf (\(rows) rows, \(runs) runs, medians):"]
        for k in order {
            guard let vals = samples[k] else { continue }
            lines.append(String(format: "  %@: %.3f", k, median(vals)))
        }
        return lines
    }
}
