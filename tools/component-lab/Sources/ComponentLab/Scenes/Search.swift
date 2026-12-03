import AppKit
import ColorPalette
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import TGUIKit

enum SearchScene: LabScene {
    static let name = "search"
    static let summary = "TGUIKit SearchView vs LoomSearchView (K-014)"

    static let size = NSSize(width: 320, height: 60)
    static let field = NSRect(x: 10, y: 15, width: 300, height: 30)

    static func asset(_ name: String, _ color: NSColor) -> CGImage {
        let image = NSImage(contentsOf: LabImages.repo.appendingPathComponent("Telegram-Mac/Assets.xcassets/\(name)"))!
        if let rep = image.representations.max(by: { $0.pixelsWide < $1.pixelsWide }) {
            image.size = NSSize(width: CGFloat(rep.pixelsWide) / 2, height: CGFloat(rep.pixelsHigh) / 2)
        }
        return image.precomposed(color)
    }

    static func searchTheme(_ env: LabEnv) -> SearchTheme {
        let p = env.palette
        return SearchTheme(p.grayBackground, asset("Icon_SearchField.imageset/search-icon@2x.png", p.grayIcon), asset("Icon_SearchClear.imageset/ic_delete@2x.png", p.grayIcon), { "Search" }, p.text, p.grayText)
    }

    static func labTheme(_ env: LabEnv) {
        updateTheme(PresentationTheme(colors: env.palette, search: searchTheme(env), inputTheme: presentation.inputTheme))
    }

    final class LegacyHost: NSView {
        override var isFlipped: Bool { true }
        var search: SearchView?
    }

    static func legacy(_ env: LabEnv) -> NSView {
        labTheme(env)
        let host = LegacyHost(frame: NSRect(origin: .zero, size: size))
        host.wantsLayer = true
        host.layer?.backgroundColor = env.palette.background.cgColor
        let view = SearchView(frame: field)
        host.addSubview(view)
        host.search = view
        return host
    }

    static func dump(_ view: NSView, _ depth: Int = 0) {
        let pad = String(repeating: "  ", count: depth)
        let l = view.layer
        print("\(pad)\(type(of: view)) \(view.frame) hidden=\(view.isHidden) flipped=\(view.isFlipped) op=\(l?.opacity ?? -1) r=\(l?.cornerRadius ?? -1) bg=\(l?.backgroundColor.map { "\($0.components ?? [])" } ?? "-") contents=\(l?.contents != nil) gravity=\(l?.contentsGravity.rawValue ?? "")")
        for sub in l?.sublayers ?? [] where !(view.subviews.contains { $0.layer === sub }) {
            print("\(pad)  * layer \(type(of: sub)) \(sub.frame) contents=\(sub.contents != nil) op=\(sub.opacity)")
        }
        view.subviews.forEach { dump($0, depth + 1) }
    }

    static func probe() {
        _ = NSApplication.shared
        let env = Runner.env(dark: false)
        let side = LabSide(origin: NSPoint(x: 40, y: 40), size: size, env: env, tgWindow: true)
        let host = legacy(env) as! LegacyHost
        side.canvas.addSubview(host)
        host.layoutSubtreeIfNeeded()
        pump(0.1)
        print("== none")
        dump(host.search!)
        host.search!.change(state: .Focus, false)
        host.search!.layoutSubtreeIfNeeded()
        pump(0.1)
        print("== focus")
        dump(host.search!)
        host.search!.setString("Hello")
        host.search!.layoutSubtreeIfNeeded()
        pump(0.1)
        print("== text")
        dump(host.search!)
        let input = host.search!.input
        print("input font \(input.font!) container inset \(input.textContainerInset) padding \(input.textContainer!.lineFragmentPadding) typing \(input.typingAttributes)")
    }

    final class LoomHost: NSView {
        override var isFlipped: Bool { true }
        var search: LoomSearchView?
    }

    static func loomStyle(_ env: LabEnv) -> LoomSearchView.Style {
        let t = searchTheme(env)
        return LoomSearchView.Style(background: t.backgroundColor.cgColor, searchImage: t.searchImage, clearImage: t.clearImage, placeholder: t.placeholder(), textColor: t.textColor, placeholderColor: t.placeholderColor)
    }

    static func loomWrap(_ root: LoomView, _ env: LabEnv) -> NSView {
        let host = LoomHost(frame: NSRect(origin: .zero, size: size))
        host.wantsLayer = true
        host.layer?.backgroundColor = env.palette.background.cgColor
        let view = LoomSearchView(frame: field, style: loomStyle(env))
        host.addSubview(view)
        host.search = view
        return host
    }

    static let backPage = "Rect().fill(.background).frame(width: \(Int(size.width)), height: \(Int(size.height)))"

    static func focus(_ animated: Bool) -> LabInput {
        .act(legacy: { root in (root as? LegacyHost)?.search?.change(state: .Focus, animated) }, loom: { wrap in (wrap as? LoomHost)?.search?.change(state: .focus, animated: animated) })
    }

    static func cancel(_ animated: Bool) -> LabInput {
        .act(legacy: { root in (root as? LegacyHost)?.search?.cancel(animated) }, loom: { wrap in (wrap as? LoomHost)?.search?.cancel(animated) })
    }

    static func typed(_ text: String) -> LabInput {
        .act(legacy: { root in (root as? LegacyHost)?.search?.setString(text) }, loom: { wrap in (wrap as? LoomHost)?.search?.setString(text) })
    }

    static func clearTap() -> LabInput {
        .act(legacy: { root in (root as? LegacyHost)?.search?.cancelSearch() }, loom: { wrap in (wrap as? LoomHost)?.search?.cancelSearch() })
    }

    static func escape() -> LabInput {
        .act(legacy: { root in
            guard let s = (root as? LegacyHost)?.search else { return }
            if !s.textView(s.input, doCommandBy: #selector(NSResponder.cancelOperation(_:))) {
                s.setString("")
                _ = s.changeResponder()
            }
        }, loom: { wrap in
            guard let s = (wrap as? LoomHost)?.search, let input = s.subviews.compactMap({ ($0 as? NSClipView)?.documentView as? NSTextView }).first else { return }
            _ = s.textView(input, doCommandBy: #selector(NSResponder.cancelOperation(_:)))
        })
    }

    static func setWidth(_ width: CGFloat) -> LabInput {
        .act(legacy: { root in (root as? LegacyHost)?.search?.setFrameSize(NSSize(width: width, height: field.height)) }, loom: { wrap in (wrap as? LoomHost)?.search?.setFrameSize(NSSize(width: width, height: field.height)) })
    }

    static func leftOriented() -> LabInput {
        .act(legacy: { root in
            guard let s = (root as? LegacyHost)?.search else { return }
            s.isLeftOrientated = true
            s.needsLayout = true
            s.layoutSubtreeIfNeeded()
        }, loom: { wrap in (wrap as? LoomHost)?.search?.isLeftOriented = true })
    }

    static func resign() -> LabInput {
        .act(legacy: { root in root.window?.makeFirstResponder(nil) }, loom: { wrap in wrap.window?.makeFirstResponder(nil) })
    }

    static func variant(_ name: String, inputs: [LabInput] = [], animate: LabInput? = nil) -> LabVariant {
        var v = LabVariant(name: name, size: size, legacy: legacy, loom: backPage)
        v.tgWindow = true
        v.loomWrap = loomWrap
        v.inputs = inputs
        v.animate = animate
        return v
    }

    static func variants() -> [LabVariant] {
        [
            variant("idle"),
            variant("focus", inputs: [focus(false)]),
            variant("text", inputs: [focus(false), typed("Hello world")]),
            variant("long-text", inputs: [focus(false), typed("A rather long search query that does not fit into the field at all")]),
            variant("focus-anim", animate: focus(true)),
            variant("cancel-anim", inputs: [focus(false)], animate: cancel(true)),
            variant("cancel-text", inputs: [focus(false), typed("Hello")], animate: cancel(true)),
            variant("clear-text", inputs: [focus(false), typed("Hello"), typed("")]),
            variant("resign-empty", inputs: [focus(false)], animate: resign()),
            variant("resign-text", inputs: [focus(false), typed("Hello"), resign()]),
            variant("clear-tap-text", inputs: [focus(false), typed("Hello")], animate: clearTap()),
            variant("clear-tap-empty", inputs: [focus(false)], animate: clearTap()),
            variant("escape-text", inputs: [focus(false), typed("Hello")], animate: escape()),
            variant("narrow", inputs: [setWidth(181)]),
            variant("narrow-focus", inputs: [setWidth(181), focus(false), typed("Narrow")]),
            variant("left", inputs: [leftOriented()]),
            variant("left-focus-anim", inputs: [leftOriented()], animate: focus(true)),
        ] + rowVariants()
    }

    static let rowSize = NSSize(width: 360, height: 50)

    static func legacyRow(_ env: LabEnv) -> NSView {
        labTheme(env)
        let host = LegacyHost(frame: NSRect(origin: .zero, size: rowSize))
        host.wantsLayer = true
        host.layer?.backgroundColor = env.palette.background.cgColor
        let view = SearchView(frame: NSRect(x: 0, y: 0, width: rowSize.width - 20, height: 30))
        host.addSubview(view)
        view.setFrameSize(NSSize(width: rowSize.width - 28, height: 30))
        view.center()
        host.search = view
        return host
    }

    static func legacyTintRow(_ env: LabEnv) -> NSView {
        let host = legacyRow(env) as! LegacyHost
        let p = env.palette
        let chrome: NSColor? = p.isDark ? nil : p.text
        host.search?.searchTheme = SearchTheme(p.grayBackground, asset("Icon_SearchField.imageset/search-icon@2x.png", chrome ?? p.grayIcon), asset("Icon_SearchClear.imageset/ic_delete@2x.png", p.grayIcon), { "Search" }, p.text, chrome ?? p.grayText)
        return host
    }

    static func tintVariant(_ name: String, inputs: [LabInput] = []) -> LabVariant {
        var v = LabVariant(name: name, size: rowSize, legacy: legacyTintRow, loom: "ZStack(alignment: .topLeading) { SearchField(\"Search\", text: $q).id(\"q\").tint(\"text|none\").frame(width: \(Int(rowSize.width) - 28), height: 30).margin(leading: 14, top: 10) }.background(.card).frame(width: \(Int(rowSize.width)), height: \(Int(rowSize.height)))")
        v.decls = "state q = \"\""
        v.tgWindow = true
        v.inputs = inputs
        return v
    }

    static func legacyGlassRow(_ env: LabEnv) -> NSView {
        let host = legacyTintRow(env) as! LegacyHost
        guard let search = host.search, let theme = search.searchTheme else { return host }
        search.searchTheme = SearchTheme(env.palette.vibrant.mixedWith(NSColor(0x000000), alpha: 0.1), theme.searchImage, theme.clearImage, { "Search" }, theme.textColor, theme.placeholderColor)
        return host
    }

    static func glassVariant(_ name: String, inputs: [LabInput] = []) -> LabVariant {
        var v = LabVariant(name: name, size: rowSize, legacy: legacyGlassRow, loom: "ZStack(alignment: .topLeading) { ZStack(alignment: .topLeading) { Rect().fill(\"#75757530\").frame(height: 30).fillWidth().cornerRadius(15, curve: \"continuous\"); SearchField(\"Search\", text: $q).id(\"q\").frame(height: 30).fillWidth().background(\"#00000000\").tint(\"text|none\").cornerRadius(15) }.frame(width: \(Int(rowSize.width) - 28), height: 30).margin(leading: 14, top: 10) }.background(.card).frame(width: \(Int(rowSize.width)), height: \(Int(rowSize.height)))")
        v.decls = "state q = \"\""
        v.tgWindow = true
        v.inputs = inputs
        return v
    }

    static func rowSearch(_ root: NSView) -> LoomSearchView? {
        var found: LoomSearchView?
        func visit(_ v: NSView) {
            if found != nil { return }
            if let s = v as? LoomSearchView { found = s; return }
            v.subviews.forEach(visit)
        }
        visit(root)
        return found
    }

    static func rowAct(legacy: @escaping (SearchView) -> Void, loom: @escaping (LoomSearchView, LoomView) -> Void) -> LabInput {
        .act(legacy: { root in (root as? LegacyHost)?.search.map(legacy) }, loom: { root in
            guard let s = rowSearch(root), let view = root as? LoomView ?? s.superview as? LoomView else { return }
            loom(s, view)
            view.updateNow()
        })
    }

    static func rowVariant(_ name: String, inputs: [LabInput] = [], animate: LabInput? = nil) -> LabVariant {
        var v = LabVariant(name: name, size: rowSize, legacy: legacyRow, loom: "VStack(spacing: 0) { SearchRow(text: $q, id: \"q\", placeholder: \"Search\") }.background(.card).frame(width: \(Int(rowSize.width)), height: \(Int(rowSize.height)))")
        v.decls = "state q = \"\""
        v.tgWindow = true
        v.inputs = inputs
        v.animate = animate
        return v
    }

    static func rowVariants() -> [LabVariant] {
        let focusNow = rowAct(legacy: { $0.change(state: .Focus, false) }, loom: { s, _ in s.change(state: .focus, animated: false) })
        let focusAnim = rowAct(legacy: { $0.change(state: .Focus, true) }, loom: { s, _ in s.change(state: .focus, animated: true) })
        let type = rowAct(legacy: { $0.setString("English") }, loom: { s, _ in s.setString("English") })
        let cancelAnim = rowAct(legacy: { $0.cancel(true) }, loom: { s, _ in s.cancel(true) })
        let clearTap = rowAct(legacy: { $0.cancelSearch() }, loom: { s, _ in s.cancelSearch() })
        let responder = rowAct(legacy: { s in _ = s.window?.makeFirstResponder(s.input) }, loom: { _, view in _ = view.window?.makeFirstResponder(view.firstTextInputResponder()) })
        let slot = LabInput.act(legacy: { root in (root as? LegacyHost)?.search?.setString("Deutsch") }, loom: { root in
            guard let view = root as? LoomView ?? rowSearch(root)?.superview as? LoomView else { return }
            view.runtime.set("q", .string("Deutsch"))
            view.updateNow()
        })
        let escape = rowAct(legacy: { s in
            s.setString("")
            _ = s.changeResponder()
        }, loom: { s, _ in
            guard let input = s.subviews.compactMap({ ($0 as? NSClipView)?.documentView as? NSTextView }).first else { return }
            _ = s.textView(input, doCommandBy: #selector(NSResponder.cancelOperation(_:)))
        })
        let resign = LabInput.act(legacy: { root in root.window?.makeFirstResponder(nil) }, loom: { root in root.window?.makeFirstResponder(nil) })
        return [
            rowVariant("row-idle"),
            rowVariant("row-focus", inputs: [focusNow]),
            rowVariant("row-text", inputs: [focusNow, type]),
            rowVariant("row-slot-text", inputs: [focusNow, slot]),
            rowVariant("row-focus-anim", animate: focusAnim),
            rowVariant("row-responder-anim", animate: responder),
            rowVariant("row-cancel-anim", inputs: [focusNow], animate: cancelAnim),
            rowVariant("row-clear-tap", inputs: [focusNow, type], animate: clearTap),
            rowVariant("row-escape", inputs: [focusNow, type], animate: escape),
            rowVariant("row-resign-text", inputs: [focusNow, type, resign]),
            tintVariant("tint-idle"),
            tintVariant("tint-focus", inputs: [focusNow]),
            tintVariant("tint-text", inputs: [focusNow, type]),
            glassVariant("glass-idle"),
            glassVariant("glass-text", inputs: [focusNow, type]),
            {
                var v = rowVariant("row-perf-type", inputs: [focusNow])
                v.perfLegacyUpdate = { root in (root as? LegacyHost)?.search?.setString("English") }
                v.perfLegacyRevert = { root in (root as? LegacyHost)?.search?.setString("") }
                v.perfLoomAction = { lv in
                    lv.runtime.set("q", .string("English"))
                    lv.updateNow()
                    lv.window?.displayIfNeeded()
                }
                return v
            }(),
        ]
    }
}

extension SearchScene {
    static let mainThread = mach_thread_self()

    static func mainCPUMS() -> Double {
        var info = thread_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { thread_info(mainThread, thread_flavor_t(THREAD_BASIC_INFO), $0, &count) } }
        guard r == KERN_SUCCESS else { return 0 }
        return Double(info.user_time.seconds + info.system_time.seconds) * 1000 + Double(info.user_time.microseconds + info.system_time.microseconds) / 1000
    }

    static func perfReport(count: Int) {
        var results: [String: [String: Double]] = [:]
        for side in ["legacy", "loom"] {
            var runs: [[String: Double]] = []
            for _ in 0..<3 {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
                p.arguments = ["--search-perf-side", side, String(count)]
                let pipe = Pipe()
                p.standardOutput = pipe
                try? p.run()
                p.waitUntilExit()
                var r: [String: Double] = [:]
                for line in String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n") where line.hasPrefix("perf ") {
                    let kv = line.dropFirst(5).split(separator: "=")
                    if kv.count == 2, let d = Double(kv[1]) { r[String(kv[0])] = d }
                }
                runs.append(r)
            }
            var best: [String: Double] = [:]
            for key in Set(runs.flatMap { $0.keys }) {
                best[key] = runs.compactMap { $0[key] }.min()
            }
            results[side] = best
        }
        let l = results["legacy"] ?? [:], m = results["loom"] ?? [:]
        print("search perf x\(count) (minimum of 3 runs): legacy vs loom")
        for (key, unit) in [("create", "ms to create, add and commit \(count) fields"), ("settleCPU", "ms CPU of the blocked run loop in the 0.3 s after creation"), ("focus", "ms per animated focus"), ("type", "ms per setString"), ("cancel", "ms per animated cancel"), ("focusAnimCPU", "ms process CPU of the blocked run loop in the 0.35 s after a focus"), ("focusAnimMainCPU", "ms main-thread CPU in the 0.35 s after a focus"), ("cycleCPU", "ms process CPU per focus, type, cancel cycle with its waits (1.1 s)"), ("cycleMainCPU", "ms main-thread CPU per cycle"), ("memory", "KB for \(count) fields"), ("idleCPU", "ms/2s with the fields idle"), ("idleMainCPU", "ms/2s main thread with the fields idle"), ("layers", "layers per field"), ("views", "views per field"), ("released", "fields freed after removal")] {
            let a = l[key] ?? -1, b = m[key] ?? -1
            let ratio = a > 0 ? String(format: " (%.2fx)", b / a) : ""
            print(String(format: "  %@: %.3f vs %.3f %@%@", key, a, b, unit, ratio))
        }
    }

    static func perfSide(_ side: String, count: Int) {
        let env = Runner.env(dark: false)
        labTheme(env)
        let legacy = side == "legacy"
        let host = LabSide(origin: NSPoint(x: 40, y: 40), size: NSSize(width: 640, height: 40 * CGFloat(count) + 20), env: env, tgWindow: true)
        let style = loomStyle(env)
        CATransaction.flush()
        pump(0.3)
        let warm = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 20))
        host.canvas.addSubview(warm)
        host.window.makeFirstResponder(warm)
        warm.string = "warm"
        host.canvas.displayIfNeeded()
        CATransaction.flush()
        pump(0.3)
        host.window.makeFirstResponder(nil)
        warm.removeFromSuperview()
        CATransaction.flush()
        pump(3)
        let layers0 = Double(host.canvas.layer.map(PerfSide.countLayers) ?? 0)
        let views0 = Double(PerfSide.countViews(host.canvas))
        let mem0 = PerfSide.footprintKB()
        var legacyFields: [SearchView] = []
        var loomFields: [LoomSearchView] = []
        var createMS = 0.0
        let rows = ProcessInfo.processInfo.environment["SEARCH_ROWS"] != nil
        var rowView: LoomView?
        var rowData: Data?
        if rows && !legacy {
            var source = (0..<count).map { "state q\($0) = \"\"" }.joined(separator: "\n")
            source += "\nVStack(spacing: 0) { " + (0..<count).map { "SearchRow(text: $q\($0), id: \"q\($0)\", placeholder: \"Search\")" }.joined(separator: "; ") + " }.background(.card).frame(width: 328)"
            rowData = try! LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app).encoded()
        }
        autoreleasepool {
            let t = CACurrentMediaTime()
            if let rowData {
                let view = LoomView(document: try! Document(data: rowData), context: LoomUIContext(theme: LabLoom.theme(env), localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 328, height: 50 * CGFloat(count)), images: LabImageSource(env.images), trust: .app)
                host.canvas.addSubview(view)
                view.updateNow()
                rowView = view
                loomFields = view.subviews.compactMap { $0 as? LoomSearchView }
            }
            for i in 0..<count where !(rows && !legacy) {
                let frame = NSRect(x: 10, y: 10 + CGFloat(i) * 40, width: 300, height: 30)
                if legacy {
                    let v = SearchView(frame: frame)
                    host.canvas.addSubview(v)
                    legacyFields.append(v)
                } else {
                    let v = LoomSearchView(frame: frame, style: style)
                    host.canvas.addSubview(v)
                    loomFields.append(v)
                }
            }
            host.canvas.layoutSubtreeIfNeeded()
            host.canvas.displayIfNeeded()
            CATransaction.flush()
            createMS = (CACurrentMediaTime() - t) * 1000
        }
        let s0 = PerfSide.cpuMS()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        let settle = PerfSide.cpuMS() - s0
        let memory = PerfSide.footprintKB() - mem0
        let layers = (Double(host.canvas.layer.map(PerfSide.countLayers) ?? 0) - layers0) / Double(count)
        let views = (Double(PerfSide.countViews(host.canvas)) - views0) / Double(count)
        let c1 = PerfSide.cpuMS()
        let m1 = mainCPUMS()
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        let idle = PerfSide.cpuMS() - c1
        print("perf idleMainCPU=\(mainCPUMS() - m1)")
        if let loops = ProcessInfo.processInfo.environment["SEARCH_TYPE_LOOP"].flatMap(Int.init) {
            if legacy { legacyFields[0].change(state: .Focus, false) } else { loomFields[0].change(state: .focus, animated: false) }
            let start = CACurrentMediaTime()
            let c0 = PerfSide.cpuMS()
            defer { print(String(format: "perf typeLoop=%.4f typeLoopCPU=%.4f", (CACurrentMediaTime() - start) * 1000 / Double(loops), (PerfSide.cpuMS() - c0) / Double(loops))) }
            for i in 0..<loops {
                autoreleasepool {
                    let text = i % 2 == 0 ? "Hello world" : "Hello"
                    if legacy { legacyFields[0].setString(text) } else { loomFields[0].setString(text) }
                    host.canvas.layoutSubtreeIfNeeded()
                    host.canvas.displayIfNeeded()
                    CATransaction.flush()
                }
            }
            return
        }
        if let loops = ProcessInfo.processInfo.environment["SEARCH_FOCUS_LOOP"].flatMap(Int.init) {
            for i in 0..<loops {
                autoreleasepool {
                    let k = i % count
                    if legacy { legacyFields[k].change(state: .Focus, true) } else { loomFields[k].change(state: .focus, animated: true) }
                    CATransaction.flush()
                    if legacy { legacyFields[k].cancel(false) } else { loomFields[k].cancel(false) }
                    CATransaction.flush()
                }
            }
            exit(0)
        }
        var focusMS = 0.0, typeMS = 0.0, cancelMS = 0.0, focusCPU = 0.0, focusMainCPU = 0.0, cycleCPU = 0.0, cycleMainCPU = 0.0
        let n = min(count, 10)
        for i in 0..<n {
            let cycle0 = PerfSide.cpuMS()
            let cycleMain0 = mainCPUMS()
            autoreleasepool {
                let t = CACurrentMediaTime()
                if legacy { legacyFields[i].change(state: .Focus, true) } else { loomFields[i].change(state: .focus, animated: true) }
                CATransaction.flush()
                focusMS += (CACurrentMediaTime() - t) * 1000
            }
            let c0 = PerfSide.cpuMS()
            let fm0 = mainCPUMS()
            RunLoop.current.run(until: Date().addingTimeInterval(0.35))
            focusCPU += PerfSide.cpuMS() - c0
            focusMainCPU += mainCPUMS() - fm0
            autoreleasepool {
                let t = CACurrentMediaTime()
                if legacy { legacyFields[i].setString("Hello world") } else { loomFields[i].setString("Hello world") }
                host.canvas.layoutSubtreeIfNeeded()
                host.canvas.displayIfNeeded()
                CATransaction.flush()
                typeMS += (CACurrentMediaTime() - t) * 1000
                if ProcessInfo.processInfo.environment["LAB_SEARCH_TYPES"] != nil { print(String(format: "perf typeEach=%.3f", (CACurrentMediaTime() - t) * 1000)) }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            autoreleasepool {
                let t = CACurrentMediaTime()
                if legacy { legacyFields[i].cancel(true) } else { loomFields[i].cancel(true) }
                CATransaction.flush()
                cancelMS += (CACurrentMediaTime() - t) * 1000
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.35))
            cycleCPU += PerfSide.cpuMS() - cycle0
            cycleMainCPU += mainCPUMS() - cycleMain0
        }
        var checks: [() -> Bool] = []
        autoreleasepool {
            for v in legacyFields { weak var w = v; checks.append { w == nil }; v.removeFromSuperview() }
            for v in loomFields { weak var w = v; checks.append { w == nil }; v.removeFromSuperview() }
            if let view = rowView { weak var w = view; checks.append { w == nil }; view.removeFromSuperview() }
            rowView = nil
            legacyFields.removeAll()
            loomFields.removeAll()
            CATransaction.flush()
        }
        pump(0.5)
        let freed = Double(checks.filter { $0() }.count) / Double(max(1, checks.count))
        print("perf create=\(createMS)")
        print("perf settleCPU=\(settle)")
        print("perf focus=\(focusMS / Double(n))")
        print("perf type=\(typeMS / Double(n))")
        print("perf cancel=\(cancelMS / Double(n))")
        print("perf focusAnimCPU=\(focusCPU / Double(n))")
        print("perf focusAnimMainCPU=\(focusMainCPU / Double(n))")
        print("perf cycleCPU=\(cycleCPU / Double(n))")
        print("perf cycleMainCPU=\(cycleMainCPU / Double(n))")
        print("perf memory=\(memory)")
        print("perf idleCPU=\(idle)")
        print("perf layers=\(layers)")
        print("perf views=\(views)")
        print("perf released=\(freed)")
    }
}
