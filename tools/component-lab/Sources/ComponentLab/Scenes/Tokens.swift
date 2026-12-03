import AppKit
import ColorPalette
import LoomCore
import LoomUI
import TGUIKit

enum TokensScene: LabScene {
    static let name = "tokens"
    static let summary = "TGUIKit TokenizedView vs LoomTokenizedView (K-034)"

    static let size = NSSize(width: 360, height: 130)
    static let field = NSRect(x: 10, y: 10, width: 340, height: 30)
    static let names = ["Alice", "Bob Smith", "Charlie Brown", "Dmitry", "Eve", "Frank Sinatra", "Georgia O'Keeffe", "Hannah", "Ivan Petrovich Sidorov", "Jo", "Kate", "Leonardo da Vinci", "Mia", "Nikolai", "Alexander Konstantinovich Konstantinopolsky-Rimsky-Korsakov the Third"]

    static func tokens(_ range: Range<Int>) -> [SearchToken] {
        range.map { SearchToken(name: names[$0 % names.count], uniqueId: Int64($0 + 1)) }
    }

    static func loomTokens(_ range: Range<Int>) -> [LoomInputToken] {
        range.map { LoomInputToken(id: Int64($0 + 1), title: names[$0 % names.count]) }
    }

    static func registerImages() {
        if NSImage(named: "Icon_SearchClear") == nil, let image = NSImage(contentsOf: LabImages.repo.appendingPathComponent("Telegram-Mac/Assets.xcassets/Icon_SearchClear.imageset/ic_delete@2x.png")), let rep = image.representations.first {
            image.size = NSSize(width: CGFloat(rep.pixelsWide) / 2, height: CGFloat(rep.pixelsHigh) / 2)
            image.setName("Icon_SearchClear")
        }
    }

    static func clearImage(_ color: NSColor) -> CGImage {
        registerImages()
        return NSImage(named: "Icon_SearchClear")!.precomposed(color.withAlphaComponent(0.7))
    }

    static func legacyTheme(_ env: LabEnv) -> TokenizedView.Theme {
        TokenizedView.Theme(env.palette)
    }

    final class LegacyHost: NSView {
        override var isFlipped: Bool { true }
        var tokens: TokenizedView?
    }

    static func makeLegacy(_ env: LabEnv, width: CGFloat = field.width) -> TokenizedView {
        SearchScene.labTheme(env)
        registerImages()
        let theme = legacyTheme(env)
        return TokenizedView(frame: NSRect(x: field.minX, y: field.minY, width: width, height: field.height), localizationFunc: { $0 }, placeholderKey: "Search", customTheme: { theme })
    }

    static func legacy(_ env: LabEnv) -> NSView { legacy(env, width: field.width) }

    static func legacy(_ env: LabEnv, width: CGFloat) -> NSView {
        let host = LegacyHost(frame: NSRect(origin: .zero, size: size))
        host.wantsLayer = true
        host.layer?.backgroundColor = env.palette.background.cgColor
        let view = makeLegacy(env, width: width)
        host.addSubview(view)
        host.tokens = view
        return host
    }

    static func dump(_ view: NSView, _ depth: Int = 0) {
        let pad = String(repeating: "  ", count: depth)
        let l = view.layer
        print("\(pad)\(type(of: view)) \(view.frame) bounds=\(view.bounds) hidden=\(view.isHidden) flipped=\(view.isFlipped) op=\(l?.opacity ?? -1) r=\(l?.cornerRadius ?? -1) curve=\(l?.cornerCurve.rawValue ?? "") aa=\(l?.edgeAntialiasingMask.rawValue ?? 99) cls=\(l.map { String(describing: type(of: $0)) } ?? "") grp=\(l?.allowsGroupOpacity ?? false) sup=\(l?.superlayer === view.superview?.layer) mask=\(l?.masksToBounds ?? false) bg=\(l?.backgroundColor.map { "\($0.components ?? [])" } ?? "-") contents=\(l?.contents != nil) scale=\(l?.contentsScale ?? 0)")
        for sub in l?.sublayers ?? [] where !(view.subviews.contains { $0.layer === sub }) {
            print("\(pad)  * layer \(type(of: sub)) \(sub.frame) contents=\(sub.contents != nil) op=\(sub.opacity) bg=\(sub.backgroundColor.map { "\($0.components ?? [])" } ?? "-")")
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
        print("== empty")
        dump(host.tokens!)
        host.tokens!.addTokens(tokens: tokens(0..<2), animated: false); host.tokens!.removeTokens(uniqueIds: [], animated: false)
        host.layoutSubtreeIfNeeded()
        pump(0.3)
        print("== five")
        dump(host.tokens!)
        host.tokens!.addTokens(tokens: tokens(2..<12), animated: false); host.tokens!.removeTokens(uniqueIds: [], animated: false)
        let t = host.tokens!
        (t.contentView as? TGClipView)?.scroll(to: NSPoint(x: 0, y: max(0, t.documentView!.frame.height - t.frame.height)), animated: false)
        pump(0.05)
        print("== scrolled doc \(t.documentView!.frame) scrollerStyle \(t.scrollerStyle.rawValue)")
        if let s = t.verticalScroller {
            print("scroller \(s.frame) knobProportion \(s.knobProportion) value \(s.doubleValue) alpha \(s.alphaValue)")
            for l in s.layer?.sublayers ?? [] { print("  layer \(l.frame) r=\(l.cornerRadius) curve=\(l.cornerCurve.rawValue) op=\(l.opacity) bg=\(l.backgroundColor.map { "\($0.components ?? [])" } ?? "-") anims=\(l.animationKeys() ?? [])") }
            for i in 0..<8 {
                pump(0.25)
                print("t=\(Double(i + 1) * 0.25) " + (s.layer?.sublayers ?? []).map { "op=\($0.presentation()?.opacity ?? $0.opacity) frame=\($0.frame)" }.joined(separator: " | "))
            }
        }
    }

    final class LoomHost: NSView {
        override var isFlipped: Bool { true }
        var tokens: LoomTokenizedView?
    }

    static func loomStyle(_ env: LabEnv) -> LoomTokenizedView.Style {
        let p = env.palette
        return LoomTokenizedView.Style(background: p.background, grayBackground: p.grayBackground, textColor: p.text, grayTextColor: p.grayText, underSelectColor: p.underSelectedColor, accentColor: p.accent, accentSelectColor: p.accentSelect, redColor: p.redUI, clearImage: clearImage(p.underSelectedColor), placeholder: "Search")
    }

    static func loomWrap(_ root: LoomView, _ env: LabEnv) -> NSView { loomWrap(root, env, width: field.width) }

    static func loomWrap(_ root: LoomView, _ env: LabEnv, width: CGFloat) -> NSView {
        let host = LoomHost(frame: NSRect(origin: .zero, size: size))
        host.wantsLayer = true
        host.layer?.backgroundColor = env.palette.background.cgColor
        let view = LoomTokenizedView(frame: NSRect(x: field.minX, y: field.minY, width: width, height: field.height), style: loomStyle(env))
        host.addSubview(view)
        host.tokens = view
        return host
    }

    static let backPage = "Rect().fill(.background).frame(width: \(Int(size.width)), height: \(Int(size.height)))"

    static func act(_ legacy: @escaping (TokenizedView) -> Void, _ loom: @escaping (LoomTokenizedView) -> Void) -> LabInput {
        .act(legacy: { root in (root as? LegacyHost)?.tokens.map(legacy) }, loom: { wrap in (wrap as? LoomHost)?.tokens.map(loom) })
    }

    static func add(_ range: Range<Int>, animated: Bool) -> LabInput {
        act({ $0.addTokens(tokens: tokens(range), animated: animated); $0.removeTokens(uniqueIds: [], animated: animated) }, { $0.addTokens(loomTokens(range), animated: animated) })
    }

    static func remove(_ ids: [Int64], animated: Bool) -> LabInput {
        act({ $0.removeTokens(uniqueIds: ids, animated: animated) }, { $0.removeTokens(ids, animated: animated) })
    }

    static func legacyScrollToEnd() -> LabInput {
        act({ t in
            guard let clip = t.contentView as? TGClipView, let doc = t.documentView else { return }
            clip.scroll(to: NSPoint(x: 0, y: max(0, doc.frame.height - t.frame.height)), animated: false)
            t.verticalScroller?.isHidden = true
        }, { t in
            for l in t.layer?.sublayers ?? [] where l.frame.width == 6 { l.isHidden = true }
        })
    }

    static func removeSmooth(_ ids: [Int64]) -> LabInput {
        act({ t in
            let before = t.frame.height
            t.removeTokens(uniqueIds: ids, animated: true)
            let clip = t.contentView
            guard t.frame.height < before else { return }
            let after = clip.frame.size
            clip.setFrameSize(NSSize(width: after.width, height: before))
            clip._change(size: after, animated: true)
        }, { $0.removeTokens(ids, animated: true) })
    }

    static func typed(_ text: String) -> LabInput {
        act({ $0.setString(text) }, { $0.setString(text) })
    }

    static func failed(_ ids: [Int64]) -> LabInput {
        act({ $0.markAsFailed(ids, animated: false) }, { $0.markAsFailed(ids, animated: false) })
    }

    static func command(_ selector: Selector) -> LabInput {
        act({ t in
            guard let input = t.responder as? NSTextView else { return }
            _ = t.textView(input, doCommandBy: selector)
        }, { t in
            _ = t.perform(command: selector)
        })
    }

    static func focus() -> LabInput {
        .act(legacy: { root in
            guard let t = (root as? LegacyHost)?.tokens else { return }
            root.window?.makeFirstResponder(t.responder)
        }, loom: { wrap in
            guard let t = (wrap as? LoomHost)?.tokens else { return }
            wrap.window?.makeFirstResponder(t.responder)
        })
    }

    static func variant(_ name: String, width: CGFloat = field.width, inputs: [LabInput] = [], animate: LabInput? = nil) -> LabVariant {
        var v = LabVariant(name: name, size: size, legacy: { legacy($0, width: width) }, loom: backPage)
        v.tgWindow = true
        v.loomWrap = { loomWrap($0, $1, width: width) }
        v.inputs = inputs
        v.animate = animate
        return v
    }

    static func record(_ range: Range<Int>) -> Value {
        .list(range.map { .record(["id": .int($0 + 1), "title": .string(names[$0 % names.count])]) })
    }

    static func elementVariant(_ name: String, tokens range: Range<Int>, text: String = "", failed: [Int] = [], change: Range<Int>? = nil) -> LabVariant {
        var v = LabVariant(name: name, size: size, legacy: { env in
            let host = legacy(env)
            guard let t = (host as? LegacyHost)?.tokens else { return host }
            t.addTokens(tokens: tokens(range), animated: false)
            t.removeTokens(uniqueIds: [], animated: false)
            if !text.isEmpty { t.setString(text) }
            if !failed.isEmpty { t.markAsFailed(failed.map(Int64.init), animated: false) }
            return host
        }, loom: "ZStack(alignment: .topLeading) { VStack { TokenField(\"Search\", text: $q, tokens: toks, failed: bad).frame(width: \(Int(field.width))) }.padding(leading: \(Int(field.minX)), top: \(Int(field.minY))) }.background(.card).frame(width: \(Int(size.width)), height: \(Int(size.height)), alignment: .topLeading)")
        v.decls = "state toks = []\nstate q = \"\"\nstate bad = []"
        v.state = ["toks": record(range), "q": .string(text), "bad": .list(failed.map { .int($0) })]
        v.tgWindow = true
        if let change {
            let next = record(change)
            v.animate = .act(legacy: { root in
                guard let t = (root as? LegacyHost)?.tokens else { return }
                let now = Set(range.map { Int64($0 + 1) }), then = Set(change.map { Int64($0 + 1) })
                t.addTokens(tokens: change.filter { !now.contains(Int64($0 + 1)) }.map { SearchToken(name: names[$0 % names.count], uniqueId: Int64($0 + 1)) }, animated: true)
                t.removeTokens(uniqueIds: Array(now.subtracting(then)), animated: true)
            }, loom: { root in
                guard let view = root as? LoomView else { return }
                view.runtime.set("toks", next)
                view.updateNow()
            })
        }
        return v
    }

    static func variants() -> [LabVariant] {
        [
            variant("empty"),
            variant("one", inputs: [add(0..<1, animated: false)]),
            variant("three", inputs: [add(0..<3, animated: false)]),
            variant("wrap", inputs: [add(0..<5, animated: false)]),
            variant("many", inputs: [add(0..<12, animated: false), legacyScrollToEnd()]),
            variant("long-name", inputs: [add(8..<9, animated: false), add(15..<16, animated: false)]),
            variant("text", inputs: [add(0..<2, animated: false), typed("Hello")]),
            variant("empty-text", inputs: [typed("Hello")]),
            variant("selected", inputs: [add(0..<3, animated: false), command(#selector(NSResponder.deleteBackward(_:)))]),
            variant("selected-left", inputs: [add(0..<3, animated: false), command(#selector(NSResponder.moveLeft(_:))), command(#selector(NSResponder.moveLeft(_:)))]),
            variant("failed", inputs: [add(0..<3, animated: false), failed([2])]),
            variant("failed-selected", inputs: [add(0..<3, animated: false), failed([3]), command(#selector(NSResponder.moveLeft(_:)))]),
            variant("removed", inputs: [add(0..<4, animated: false), remove([2], animated: false)]),
            variant("removed-all", inputs: [add(0..<2, animated: false), remove([1, 2], animated: false)]),
            variant("delete-selected", inputs: [add(0..<3, animated: false), command(#selector(NSResponder.deleteBackward(_:))), command(#selector(NSResponder.deleteBackward(_:)))]),
            variant("add-anim", inputs: [add(0..<2, animated: false)], animate: add(2..<3, animated: true)),
            variant("add-first-anim", animate: add(0..<1, animated: true)),
            variant("add-wrap-anim", inputs: [add(0..<4, animated: false)], animate: add(4..<5, animated: true)),
            variant("remove-anim", inputs: [add(0..<3, animated: false)], animate: removeSmooth([2])),
            variant("fail-shake", inputs: [add(0..<3, animated: false)], animate: failed([2])),
            variant("truncated", inputs: [add(0..<1, animated: false), add(14..<15, animated: false)]),
            variant("narrow-wrap", width: 280, inputs: [add(0..<5, animated: false)]),
            variant("narrow-text", width: 280, inputs: [add(0..<3, animated: false), typed("Hello")]),
            elementVariant("element-empty", tokens: 0..<0),
            elementVariant("element-wrap", tokens: 0..<5),
            elementVariant("element-text", tokens: 0..<2, text: "Hello"),
            elementVariant("element-failed", tokens: 0..<3, failed: [2]),
            elementVariant("element-add-anim", tokens: 0..<2, change: 0..<3),
            elementVariant("element-wrap-anim", tokens: 0..<4, change: 0..<5),
            {
                var v = elementVariant("element-perf-add", tokens: 0..<5)
                v.perfLegacyUpdate = { root in
                    guard let t = (root as? LegacyHost)?.tokens else { return }
                    t.addTokens(tokens: tokens(5..<6), animated: true)
                    t.removeTokens(uniqueIds: [], animated: true)
                }
                v.perfLegacyRevert = { root in (root as? LegacyHost)?.tokens?.removeTokens(uniqueIds: [6], animated: true) }
                v.perfLoomUpdate = ["toks": record(0..<6)]
                return v
            }(),
            variant("remove-anim-legacy-clip", inputs: [add(0..<3, animated: false)], animate: remove([2], animated: true)),
            variant("remove-last-anim", inputs: [add(0..<1, animated: false)], animate: remove([1], animated: true)),
            variant("unwrap-anim", inputs: [add(0..<5, animated: false)], animate: remove([1], animated: true)),
        ]
    }
}

extension TokensScene {
    static let perfKeys: [(String, String)] = [
        ("create", "ms to create N fields with 5 tokens, add and commit"),
        ("createMInstr", "M main-thread instructions for that"),
        ("settleMInstr", "M main-thread instructions in the 0.3 s after"),
        ("addMInstr", "M main-thread instructions per animated token add (layout, commit)"),
        ("addAfterMInstr", "M main-thread instructions in the 0.3 s after the adds"),
        ("removeMInstr", "M main-thread instructions per animated token remove"),
        ("removeAfterMInstr", "M main-thread instructions in the 0.3 s after the removes"),
        ("typeMInstr", "M main-thread instructions per setString"),
        ("selectMInstr", "M main-thread instructions per Backspace selection"),
        ("failMInstr", "M main-thread instructions per markAsFailed"),
        ("memory", "KB footprint for N fields"),
        ("idleMInstr", "M main-thread instructions over 2 s idle"),
        ("layers", "layers per field"),
        ("views", "views per field"),
        ("released", "fields freed after removal"),
    ]

    static func perfReport(count: Int) {
        var results: [String: [String: Double]] = [:]
        for side in ["legacy", "loom"] {
            var runs: [[String: Double]] = []
            for _ in 0..<3 {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
                p.arguments = ["--tokens-perf-side", side, String(count)]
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
            var median: [String: Double] = [:]
            for key in Set(runs.flatMap { $0.keys }) {
                let v = runs.compactMap { $0[key] }.sorted()
                median[key] = v.isEmpty ? nil : v[v.count / 2]
            }
            results[side] = median
        }
        let l = results["legacy"] ?? [:], m = results["loom"] ?? [:]
        print("tokens perf x\(count) (median of 3 runs): legacy vs loom")
        for (key, unit) in perfKeys {
            let a = l[key] ?? -1, b = m[key] ?? -1
            let ratio = a > 0 ? String(format: " (%.2fx)", b / a) : ""
            print(String(format: "  %@: %.3f vs %.3f %@%@", key, a, b, unit, ratio))
        }
    }

    static func perfSide(_ side: String, count: Int) {
        let env = Runner.env(dark: false)
        SearchScene.labTheme(env)
        registerImages()
        let legacy = side == "legacy"
        let rowH: CGFloat = 70
        let host = LabSide(origin: NSPoint(x: 40, y: 40), size: NSSize(width: 380, height: rowH * CGFloat(count) + 20), env: env, tgWindow: true)
        let style = loomStyle(env)
        let theme = legacyTheme(env)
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
        var legacyFields: [TokenizedView] = []
        var loomFields: [LoomTokenizedView] = []
        func flush() {
            host.canvas.layoutSubtreeIfNeeded()
            host.canvas.displayIfNeeded()
            CATransaction.flush()
        }
        func measure(_ body: () -> Void) -> Double {
            let c0 = PerfSide.counts().0
            autoreleasepool(invoking: body)
            return PerfSide.counts().0 - c0
        }
        func idle(_ seconds: Double) -> Double {
            let c0 = PerfSide.counts().0
            autoreleasepool { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
            return PerfSide.counts().0 - c0
        }
        let t = CACurrentMediaTime()
        let createInstr = measure {
            for i in 0..<count {
                let frame = NSRect(x: 10, y: 10 + CGFloat(i) * rowH, width: 340, height: 30)
                if legacy {
                    let v = TokenizedView(frame: frame, localizationFunc: { $0 }, placeholderKey: "Search", customTheme: { theme })
                    host.canvas.addSubview(v)
                    v.addTokens(tokens: tokens(0..<5), animated: false)
                    v.removeTokens(uniqueIds: [], animated: false)
                    legacyFields.append(v)
                } else {
                    let v = LoomTokenizedView(frame: frame, style: style)
                    host.canvas.addSubview(v)
                    v.addTokens(loomTokens(0..<5), animated: false)
                    loomFields.append(v)
                }
            }
            flush()
        }
        let createMS = (CACurrentMediaTime() - t) * 1000
        let settle = idle(0.3)
        let memory = PerfSide.footprintKB() - mem0
        let layers = (Double(host.canvas.layer.map(PerfSide.countLayers) ?? 0) - layers0) / Double(count)
        let views = (Double(PerfSide.countViews(host.canvas)) - views0) / Double(count)
        let idleInstr = idle(2)
        let n = Double(count)
        let add = measure {
            for i in 0..<count {
                if legacy {
                    legacyFields[i].addTokens(tokens: tokens(5..<6), animated: true)
                    legacyFields[i].removeTokens(uniqueIds: [], animated: true)
                } else {
                    loomFields[i].addTokens(loomTokens(5..<6), animated: true)
                }
            }
            flush()
        } / n
        let addAfter = idle(0.3)
        let remove = measure {
            for i in 0..<count {
                if legacy { legacyFields[i].removeTokens(uniqueIds: [3], animated: true) } else { loomFields[i].removeTokens([3], animated: true) }
            }
            flush()
        } / n
        let removeAfter = idle(0.3)
        let type = measure {
            for i in 0..<count {
                if legacy { legacyFields[i].setString("Hello") } else { loomFields[i].setString("Hello") }
            }
            flush()
        } / n
        autoreleasepool {
            for i in 0..<count {
                if legacy { legacyFields[i].setString("") } else { loomFields[i].setString("") }
            }
            flush()
            pump(0.1)
        }
        let select = measure {
            for i in 0..<count {
                if legacy {
                    let f = legacyFields[i]
                    if let input = f.responder as? NSTextView { _ = f.textView(input, doCommandBy: #selector(NSResponder.deleteBackward(_:))) }
                } else {
                    loomFields[i].perform(command: #selector(NSResponder.deleteBackward(_:)))
                }
            }
            flush()
        } / n
        let fail = measure {
            for i in 0..<count {
                if legacy { legacyFields[i].markAsFailed([2], animated: false) } else { loomFields[i].markAsFailed([2], animated: false) }
            }
            flush()
        } / n
        autoreleasepool { pump(0.5) }
        var checks: [() -> Bool] = []
        autoreleasepool {
            for v in legacyFields { weak var w = v; checks.append { w == nil }; v.removeFromSuperview() }
            for v in loomFields { weak var w = v; checks.append { w == nil }; v.removeFromSuperview() }
            legacyFields.removeAll()
            loomFields.removeAll()
            CATransaction.flush()
        }
        autoreleasepool { pump(2) }
        let freed = Double(checks.filter { $0() }.count) / Double(max(1, checks.count))
        let values: [String: Double] = ["create": createMS, "createMInstr": createInstr, "settleMInstr": settle, "addMInstr": add, "addAfterMInstr": addAfter, "removeMInstr": remove, "removeAfterMInstr": removeAfter, "typeMInstr": type, "selectMInstr": select, "failMInstr": fail, "memory": memory, "idleMInstr": idleInstr, "layers": layers, "views": views, "released": freed]
        for (k, v) in values { print("perf \(k)=\(v)") }
    }
}
