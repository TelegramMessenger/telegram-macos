import AppKit
import LoomCore
import LoomUI
import SwiftSignalKit
import TGUIKit

enum ImageListScroll {
    static let size = NSSize(width: 420, height: 720)
    static let rowHeight: CGFloat = 96
    static let photoFrame = NSRect(x: 16, y: 8, width: 120, height: 80)

    static func photoData(_ i: Int) -> Data {
        let w = 360, h = 240
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        let hue = CGFloat(i % 12) / 12
        let a = NSColor(hue: hue, saturation: 0.6, brightness: 0.85, alpha: 1).cgColor, b = NSColor(hue: 1 - hue, saturation: 0.5, brightness: 0.6, alpha: 1).cgColor
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [a, b] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: w, y: h), options: [])
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.85))
        ctx.fillEllipse(in: CGRect(x: 20 + (i % 7) * 40, y: 40 + (i % 3) * 50, width: 60, height: 60))
        if ProcessInfo.processInfo.environment["LAB_SMOOTH_PHOTOS"] == nil, let base = ctx.data {
            let px = base.assumingMemoryBound(to: UInt8.self)
            var x = UInt64(i &* 2_654_435_761 &+ 17)
            for row in 0 ..< h {
                for col in 0 ..< w * 4 where col % 4 != 3 {
                    x = x &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                    let p = px + row * ctx.bytesPerRow + col
                    p.pointee = UInt8(clamping: Int(p.pointee) + Int((x >> 59)) * 6 - 45)
                }
            }
        }
        let data = NSMutableData()
        let dest = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        CGImageDestinationFinalize(dest)
        return data as Data
    }

    static let palette = (0 ..< 64).map(photoData)

    static func data(_ i: Int) -> Data { palette[i % palette.count] }

    static func pipeline() -> LoomImagePipeline {
        let p = LoomImagePipeline()
        if ProcessInfo.processInfo.environment["LAB_BAKED"] != nil {
            p.register("photo:", baking: { name, size, scale, options, deliver in
                let i = Int(name.dropFirst(6)) ?? 0
                LoomImagePipeline.background {
                    let corners = ImageCorners(topLeft: .Corner(options.topLeft), topRight: .Corner(options.topRight), bottomLeft: .Corner(options.bottomLeft), bottomRight: .Corner(options.bottomRight))
                    let arguments = TransformImageArguments(corners: corners, imageSize: NSSize(width: 360, height: 240), boundingSize: size, intrinsicInsets: NSEdgeInsets(), scale: scale)
                    deliver(ImagesScene.legacyRender(arguments, ImageRenderData(nil, data(i), true))?.generateImage(), true)
                }
                return nil
            })
            return p
        }
        p.register("photo:") { name, _, _, deliver in
            let i = Int(name.dropFirst(6)) ?? 0
            LoomImagePipeline.background { deliver(ImagesScene.decode(data(i)), true) }
            return nil
        }
        return p
    }

    static func loomSource(_ rows: Int) -> String {
        """
        state count = \(rows)
        ScrollView {
            List {
                for i in range(count) {
                    HStack(spacing: 0) { Image("photo:\\(i)").frame(width: 120, height: 80).cornerRadius(8) }.padding(leading: 16, top: 8, bottom: 8).frame(height: 96, alignment: .leading)
                }
            }
        }.frame(width: \(Int(size.width)), height: \(Int(size.height))).background(.card)
        """
    }

    static func mainThreadCPU() -> Double {
        var info = thread_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<thread_basic_info_data_t>.size / MemoryLayout<integer_t>.size)
        let port = pthread_mach_thread_np(pthread_self())
        let kr = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { thread_info(port, thread_flavor_t(THREAD_BASIC_INFO), $0, &count) } }
        guard kr == KERN_SUCCESS else { return 0 }
        return Double(info.user_time.seconds + info.system_time.seconds) * 1000 + Double(info.user_time.microseconds + info.system_time.microseconds) / 1000
    }

    static func shown(_ layer: CALayer, in rect: CGRect, root: CALayer) -> (Int, Int) {
        var total = 0, filled = 0
        func walk(_ l: CALayer) {
            let f = l.convert(l.bounds, to: root)
            if abs(f.width - photoFrame.width) < 0.5, abs(f.height - photoFrame.height) < 0.5, rect.intersects(f) {
                total += 1
                if l.contents != nil { filled += 1 }
            }
            l.sublayers?.forEach(walk)
        }
        walk(layer)
        return (filled, total)
    }

    static let words = ["message", "photo", "channel", "group", "secret", "chat", "sticker", "voice", "video", "call", "folder", "archive", "reply", "forward", "pinned", "story", "premium", "gift", "privacy", "settings", "notification", "contact", "online", "recently", "typing", "draft", "media", "link", "file", "location"]

    static func sentence(_ i: Int, words count: Int) -> String {
        var out: [String] = []
        var x = UInt64(i &* 2_654_435_761 &+ 97)
        for _ in 0 ..< count {
            x = x &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            out.append(words[Int((x >> 33) % UInt64(words.count))])
        }
        return out.joined(separator: " ")
    }

    static func textRow(_ i: Int) -> (title: String, body: String) {
        ("\(sentence(i, words: 2).capitalized) \(i)", sentence(i + 7, words: 6 + (i * 7) % 34))
    }

    static let textWidth = size.width - 32

    static func textState(_ rows: Int) -> Value {
        .list((0 ..< rows).map { i in
            let r = textRow(i)
            return .record(["id": .int(i), "t": .string(r.title), "b": .string(r.body)])
        })
    }

    static let textSource = """
    state items = []
    ScrollView {
        List {
            for item in items key item.id {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.t).font(size: 13, weight: "medium").lineLimit(1)
                    Text(item.b).font(size: 13).foreground(.secondary)
                }.padding(leading: 16, trailing: 16, top: 8, bottom: 8).fillWidth()
            }
        }
    }.frame(width: \(Int(size.width)), height: \(Int(size.height))).background(.card)
    """

    enum Kind: String {
        case photo, text, fling
        var defaultRows: Int { self == .photo ? 1000 : self == .text ? 2000 : 10_000 }
        var defaultSteps: Int { self == .fling ? 1200 : 600 }
    }

    static func flingDeltas(_ steps: Int) -> [CGFloat] {
        var out: [CGFloat] = []
        var fling = 0
        while out.count < steps {
            let direction: CGFloat = fling % 4 == 3 ? -1 : 1
            var v: CGFloat = fling % 2 == 0 ? 240 : 140
            while v > 2 && out.count < steps {
                out.append(direction * v.rounded())
                v *= 0.965
            }
            fling += 1
        }
        return out
    }

    static func blank(_ layer: CALayer, in rect: CGRect, root: CALayer, kind: Kind, loom: Bool) -> (Int, Int) {
        var total = 0, empty = 0
        func walk(_ l: CALayer) {
            let f = l.convert(l.bounds, to: root)
            if kind == .photo {
                if abs(f.width - photoFrame.width) < 0.5, abs(f.height - photoFrame.height) < 0.5, rect.intersects(f) {
                    total += 1
                    if l.contents == nil { empty += 1 }
                }
            } else if rect.intersects(f), f.height >= 10 {
                let drawn = loom ? String(describing: type(of: l)).contains("FlatLayer") : l is TextViewLayer
                if drawn {
                    total += 1
                    if l.contents == nil { empty += 1 }
                }
            }
            l.sublayers?.forEach(walk)
        }
        walk(layer)
        return (total - empty, total)
    }

    static func run(side: String, rows: Int, steps: Int, kind: Kind) {
        let env = Runner.env(dark: false)
        let host = LabSide(origin: NSPoint(x: 40, y: 40), size: size, env: env)
        if kind == .photo { _ = palette.count }
        let compiled: Data? = (try? LabLoom.compile(kind == .photo ? loomSource(rows) : textSource)).map { Data($0.encoded()) }
        pump(0.3)
        let mem0 = PerfSide.footprintKB()
        let t0 = CACurrentMediaTime()
        var step: (CGFloat) -> Void = { _ in }
        var root: NSView = host.canvas
        weak var weakLoom: LoomView?
        guard side == "loom" else { print("scroll: the legacy side is retired"); return }
        guard let bytes = compiled, let doc = try? Document(data: bytes) else { print("compile failed"); return }
        autoreleasepool {
            let state: [String: Value] = kind == .photo ? [:] : ["items": textState(rows)]
            let view = LabLoom.make(doc, env: env, size: size, state: state, images: kind == .photo && ProcessInfo.processInfo.environment["LAB_NO_IMAGES"] == nil ? pipeline() : nil)
            if let keep = ProcessInfo.processInfo.environment["LAB_LAZY_KEEP"].flatMap(Double.init) { view.lazyKeep = CGFloat(keep) }
            host.loomView = view
            host.install(view)
            view.updateNow()
            weakLoom = view
            let scroller = view.firstScroll()
            step = { dy in if let scroller { view.scroll(scroller, by: dy) } }
            root = view
        }
        CATransaction.flush()
        let create = (CACurrentMediaTime() - t0) * 1000
        pump(0.6)
        let memCreated = PerfSide.footprintKB() - mem0
        let deltas: [CGFloat] = kind == .fling ? flingDeltas(steps) : (0 ..< steps).map { $0 % 300 == 299 ? -37 * 299 : 37 }
        var frames: [Double] = []
        var frameCPU: [Double] = []
        var checkCPU: Double = 0
        var checkCounts: (Double, Double) = (0, 0)
        let cpu0 = mainThreadCPU()
        let counts0 = PerfSide.counts(), proc0 = PerfSide.processCounts(), procCPU0 = PerfSide.cpuMS()
        let wall0 = CACurrentMediaTime()
        var checks: [(Int, Int)] = []
        var blankFrames = 0
        let checkEvery = kind == .fling ? 2 : 50
        for k in 0 ..< steps {
            let c0 = PerfSide.mainCPUMS()
            let s0 = CACurrentMediaTime()
            autoreleasepool {
                step(deltas[k])
                CATransaction.flush()
            }
            frames.append((CACurrentMediaTime() - s0) * 1000)
            let next = s0 + 1.0 / 120
            while CACurrentMediaTime() < next { RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: max(0, next - CACurrentMediaTime()))) }
            let c1 = PerfSide.mainCPUMS()
            frameCPU.append(c1 - c0)
            if k % checkEvery == checkEvery - 1, let layer = root.layer {
                let n0 = PerfSide.counts()
                autoreleasepool {
                    let r = blank(layer, in: CGRect(origin: .zero, size: size), root: layer, kind: kind, loom: side == "loom")
                    checks.append(r)
                    if r.0 < r.1 { blankFrames += 1 }
                }
                let n1 = PerfSide.counts()
                checkCounts.0 += n1.0 - n0.0
                checkCounts.1 += n1.1 - n0.1
                checkCPU += PerfSide.mainCPUMS() - c1
            }
        }
        let wall = (CACurrentMediaTime() - wall0) * 1000
        if let lv = weakLoom { print(String(format: "perf idleWork=%.3f", lv.metrics.idleWork / Double(steps))); print(String(format: "info idle realize %.1f layout %.1f render %.1f ms, %d passes, %d renders", lv.metrics.idleRealize, lv.metrics.idleLayout, lv.metrics.idleRender, lv.metrics.idlePasses, lv.metrics.idleRenders)) }
        let cpu = mainThreadCPU() - cpu0 - checkCPU
        let counts1 = PerfSide.counts(), proc1 = PerfSide.processCounts(), procCPU1 = PerfSide.cpuMS()
        pump(0.5)
        let counts2 = PerfSide.counts(), proc2 = PerfSide.processCounts()
        let memScrolled = PerfSide.footprintKB() - mem0
        let sorted = frames.sorted()
        func pct(_ p: Double) -> Double { sorted[min(sorted.count - 1, Int(Double(sorted.count) * p))] }
        let filled = checks.reduce(0) { $0 + $1.0 }, total = checks.reduce(0) { $0 + $1.1 }
        let budget = 1000.0 / 120
        print("perf create=\(create)")
        print("perf stepMedian=\(pct(0.5))")
        print("perf stepP95=\(pct(0.95))")
        print("perf stepMax=\(sorted.last ?? 0)")
        print("perf over8ms=\(Double(frames.filter { $0 > budget }.count))")
        print("perf frameCPUMax=\(frameCPU.max() ?? 0)")
        print("perf frameCPUOver8ms=\(Double(frameCPU.filter { $0 > budget }.count))")
        for (label, lo, hi) in [("0-1", 0.0, 1.0), ("1-2", 1.0, 2.0), ("2-4", 2.0, 4.0), ("4-8", 4.0, budget), ("8+", budget, Double.infinity)] {
            print("perf hist\(label)=\(Double(frameCPU.filter { $0 >= lo && $0 < hi }.count))")
        }
        print("perf mainCPUPerFrame=\(cpu / Double(steps))")
        print("perf mainCPUShare=\(cpu / wall * 100)")
        print("perf mainKInstrPerFrame=\((counts1.0 - counts0.0 - checkCounts.0) * 1000 / Double(steps))")
        print("perf mainKCyclesPerFrame=\((counts1.1 - counts0.1 - checkCounts.1) * 1000 / Double(steps))")
        print("perf procKInstrPerFrame=\((proc1.0 - proc0.0 - checkCounts.0) * 1000 / Double(steps))")
        print("perf procCPUPerFrame=\((procCPU1 - procCPU0 - checkCPU) / Double(steps))")
        print("perf afterProcMInstr=\(proc2.0 - proc1.0)")
        print("perf afterMInstr=\(counts2.0 - counts1.0)")
        print("perf afterMCycles=\(counts2.1 - counts1.1)")
        print("perf memoryCreated=\(memCreated)")
        print("perf memoryScrolled=\(memScrolled)")
        if side == "loom" { print("perf imageCacheKB=\(Double(LoomCaches.imageBytes) / 1024)") }
        print("perf shown=\(total > 0 ? Double(filled) / Double(total) * 100 : -1)")
        print("perf blankChecks=\(Double(blankFrames))")
        print("perf layers=\(Double(root.layer.map(PerfSide.countLayers) ?? 0))")
        step = { _ in }
        root = host.canvas
        if side == "loom" {
            autoreleasepool { host.close() }
            pump(0.3)
            print("perf released=\(weakLoom == nil ? 1 : 0)")
        }
    }

    static func compare(rows: Int, steps: Int, runs: Int, kind: Kind) -> [String] {
        let what: String
        switch kind {
        case .photo: what = "\(rows) rows of 120x80 photos (corner 8, synthetic loader), \(steps) steps of 37 pt at 120 Hz; Loom ScrollView { List } + Image(\"photo:i\")"
        case .text: what = "\(rows) text rows (medium title + 1-4 wrapped lines), \(steps) steps of 37 pt at 120 Hz; Loom ScrollView { List } + Text rows"
        case .fling: what = "\(rows) text rows, \(steps) frames of momentum flings (240/140 pt per frame decaying 3.5% a frame, every fourth fling up) at 120 Hz; per-frame main-thread CPU histogram"
        }
        var lines = ["scroll lab (\(kind.rawValue)): " + what]
        let keys: [(String, String)] = [("create", "ms"), ("stepMedian", "ms"), ("stepP95", "ms"), ("stepMax", "ms"), ("over8ms", "frames"), ("frameCPUMax", "ms"), ("frameCPUOver8ms", "frames"), ("hist0-1", "frames"), ("hist1-2", "frames"), ("hist2-4", "frames"), ("hist4-8", "frames"), ("hist8+", "frames"), ("mainCPUPerFrame", "ms"), ("mainCPUShare", "%"), ("mainKInstrPerFrame", "K"), ("mainKCyclesPerFrame", "K"), ("procKInstrPerFrame", "K"), ("procCPUPerFrame", "ms"), ("afterProcMInstr", "M"), ("afterMInstr", "M"), ("afterMCycles", "M"), ("memoryCreated", "KB"), ("memoryScrolled", "KB"), ("shown", "%"), ("blankChecks", ""), ("layers", "")]
        for run in 0 ..< runs {
            var results: [String: [String: Double]] = [:]
            for side in ["loom"] {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
                p.arguments = ["--scroll-side", side, String(rows), String(steps), kind.rawValue]
                let pipe = Pipe()
                p.standardOutput = pipe
                try? p.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                let out = String(decoding: data, as: UTF8.self)
                var r: [String: Double] = [:]
                for line in out.split(separator: "\n") where line.hasPrefix("perf ") {
                    let kv = line.dropFirst(5).split(separator: "=")
                    if kv.count == 2, let d = Double(kv[1]) { r[String(kv[0])] = d }
                }
                results[side] = r
            }
            let m = results["loom"] ?? [:]
            lines.append("run \(run + 1): loom")
            for (key, unit) in keys {
                lines.append(String(format: "  %@: %.3f %@", key, m[key] ?? -1, unit))
            }
            if let released = m["released"] { lines.append("  loom view released: \(released == 1 ? "yes" : "NO")") }
        }
        return lines
    }
}
