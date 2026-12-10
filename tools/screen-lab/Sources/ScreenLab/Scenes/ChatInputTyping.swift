import AppKit
import ChatUI
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TGUIKit
import InputView

enum ChatInputTypingScene {
    private static let size = NSSize(width: 600, height: 900)

    private struct Sample {
        let time: Double
        let field: CGRect
        let text: CGRect
        let textGlass: CGRect
        let attachGlass: CGRect
        let attachIcon: CGRect
    }

    private static func views(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(views)
    }

    private static func frame(_ layer: CALayer, in root: CALayer) -> CGRect? {
        guard let presented = layer.presentation(), let base = root.presentation() else { return nil }
        return presented.convert(presented.bounds, to: base)
    }

    private struct Probe {
        let field: NSView
        let text: NSView
        let element: (String) -> CALayer?
        let attachIconId: String
    }

    private static func sample(_ probe: Probe, root: CALayer, time: Double) -> Sample? {
        guard let fieldLayer = probe.field.layer, let field = frame(fieldLayer, in: root),
              let textLayer = probe.text.layer, let text = frame(textLayer, in: root),
              let textGlassLayer = probe.element("glass.text"), let textGlass = DrawnGlass.frame(of: textGlassLayer, in: root),
              let attachGlassLayer = probe.element("glass.attach"), let attachGlass = DrawnGlass.frame(of: attachGlassLayer, in: root),
              let iconLayer = probe.element(probe.attachIconId), let icon = frame(iconLayer, in: root) else { return nil }
        return Sample(time: time, field: field, text: text, textGlass: textGlass, attachGlass: attachGlass, attachIcon: icon)
    }

    private static func record(_ name: String, window: NSWindow, probe: Probe, steps: [(Double, () -> Void)], tail: Double) -> [Sample] {
        guard let root = window.contentView?.layer else { return [] }
        window.displayIfNeeded()
        CATransaction.flush()
        Measure.pump(0.1)
        var result: [Sample] = []
        var pending = steps
        let start = CACurrentMediaTime()
        let end = (steps.last?.0 ?? 0) + tail
        while CACurrentMediaTime() - start < end {
            let now = CACurrentMediaTime() - start
            while let next = pending.first, next.0 <= now {
                pending.removeFirst()
                next.1()
            }
            Measure.pump(1.0 / 120.0)
            if let value = sample(probe, root: root, time: CACurrentMediaTime() - start) {
                result.append(value)
            }
        }
        Measure.pump(0.3)
        if let value = sample(probe, root: root, time: CACurrentMediaTime() - start) {
            result.append(value)
        }
        return result
    }

    private static func report(_ name: String, _ samples: [Sample]) -> Bool {
        print("chat-input-typing: \(name)")
        for s in samples {
            print(String(format: "  t=%6.3f (top..bottom) field %6.1f..%6.1f glass %6.1f..%6.1f text %6.1f..%6.1f attach %6.1f..%6.1f icon %6.1f..%6.1f",
                         s.time, s.field.minY, s.field.maxY, s.textGlass.minY, s.textGlass.maxY, s.text.minY, s.text.maxY, s.attachGlass.minY, s.attachGlass.maxY, s.attachIcon.minY, s.attachIcon.maxY))
        }
        guard let last = samples.last, samples.count > 4 else {
            print("chat-input-typing: \(name): no samples: FAIL")
            return false
        }
        let tops = samples.map { abs($0.field.minY - $0.textGlass.minY) }.max() ?? 0
        let bottoms = samples.map { max(abs($0.field.maxY - last.field.maxY), abs($0.textGlass.maxY - last.textGlass.maxY)) }.max() ?? 0
        let iconInset = last.attachGlass.maxY - last.attachIcon.maxY
        let attach = samples.map { abs(($0.attachGlass.maxY - $0.attachIcon.maxY) - iconInset) }.max() ?? 0
        var jump: CGFloat = 0
        var textJump: CGFloat = 0
        for (a, b) in zip(samples, samples.dropFirst()) {
            jump = max(jump, abs(b.attachGlass.maxY - a.attachGlass.maxY), abs(b.attachIcon.maxY - a.attachIcon.maxY), abs(b.textGlass.maxY - a.textGlass.maxY))
            textJump = max(textJump, abs((b.text.minY - b.field.minY) - (a.text.minY - a.field.minY)))
        }
        let checks: [(String, CGFloat, CGFloat)] = [
            ("text clip and text glass share their top", tops, 1.5),
            ("bottoms of the clip and the glass stay", bottoms, 1.5),
            ("the text never jumps inside its field between frames", textJump, 1.5),
            ("the attach icon keeps its place on its glass", attach, 2.5),
            ("bottom edges never jump between frames", jump, 1.5),
        ]
        for (check, value, limit) in checks {
            print(String(format: "chat-input-typing: %@: %@: %.1f pt %@", name, check, value, value <= limit ? "ok" : "FAIL"))
        }
        return checks.allSatisfy { $0.1 <= $0.2 }
    }

    static func run(benchmark: Bool = false, formatted: Bool = false) -> Bool {
        Bootstrap.install()
        _ = LabLoom.environment
        LabAccount.seed([ChatHistoryScene.peer, ChatHistoryScene.other])
        LabAccount.open()
        LabChatHooks.install()
        ChatBubbleCorpus.applyTheme(dark: ProcessInfo.processInfo.environment["SCREENLAB_DARK"] != nil, wallpaper: "gradient", bubbled: true)
        ChatInputUIHooks.install(.placeholder)
        guard let context = LabAccount.context else { return false }
        let peer = ChatHistoryScene.peer
        var peerView: PeerView?
        let observation = (context.account.viewTracker.peerView(peer.id) |> take(1) |> deliverOnMainQueue).start(next: { peerView = $0 })
        guard Measure.spin(until: { peerView != nil }), let peerView else { return false }
        observation.dispose()
        let history = ChatOpenLoomBench.messages(count: 30, peer: peer, forwardSource: ChatHistoryScene.other, accountPeerId: context.peerId)

        let window = Window(contentRect: NSRect(origin: NSMakePoint(80, 40), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.backgroundColor = .black
        window.contentView = View(frame: NSRect(origin: .zero, size: size))
        window.level = .floating
        window.orderFrontRegardless()
        defer { window.close() }
        guard let root = window.contentView else { return false }
        Measure.pump(0.3)

        return ChatOpenLoomBench.withDrawnChat {
            guard let bench = ChatOpenLoomBench(context: context, peer: peer, peerView: peerView, messages: history, frame: root.bounds, pinned: false) else { return false }
            root.addSubview(bench.view)
            guard Measure.spin(until: {
                window.displayIfNeeded()
                return bench.firstViewportReady
            }) else { return false }
            Measure.pump(0.6)
            let input = bench.view.inputView
            guard let field = views(input).first(where: { String(describing: type(of: $0)) == "ChatInputDocumentFieldHost" }) else {
                print("chat-input-typing: no field host")
                return false
            }
            let looms = views(bench.view).compactMap { $0 as? LoomView }
            let element: (String) -> CALayer? = { id in
                let glass = id.hasPrefix("glass.")
                for loom in looms {
                    guard let top = loom.runtime.root else { continue }
                    var found: CALayer?
                    top.forEachDescendant { e in
                        guard found == nil, e.style.id == id, !glass || e.style.backdrop != .null else { return }
                        found = e.renderObject as? CALayer
                    }
                    if let found {
                        return found
                    }
                }
                return nil
            }
            let iconIds = (1 ... 40).map { "k\($0).icon" }.filter { element($0) != nil }
            guard let attachIconId = iconIds.min(by: { (element($0)?.frame.minX ?? .infinity) < (element($1)?.frame.minX ?? .infinity) }) else {
                print("chat-input-typing: no attach icon")
                return false
            }
            let text = input.textView.inputView
            let probe = Probe(field: field, text: text, element: element, attachIconId: attachIconId)
            window.makeFirstResponder(text)
            if benchmark {
                let draft = "Meet me at the west-side entrance after work."
                guard text.string.isEmpty else { return false }
                let prefix = formatted ? "Meet Alice at noon. Read the link and bring notes. " : ""
                let attributes: [ChatTextInputAttribute] = formatted ? [.bold(5 ..< 10), .spoiler(14 ..< 18), .url(29 ..< 33, "https://example.org"), .italic(44 ..< 49)] : []
                if formatted {
                    let state = ChatTextInputState(inputText: prefix, selectionRange: prefix.utf16.count ..< prefix.utf16.count, attributes: attributes)
                    text.insertText(state.attributedString(), replacementRange: text.selectedRange())
                    Measure.pump(0.2)
                    guard text.string == prefix, chatTextAttributes(from: text.attributedString()).sorted() == attributes.sorted() else { return false }
                }
                var instructions = 0.0
                for character in draft {
                    let key = String(character)
                    let selection = text.selectedRange()
                    let start = Measure.counters().instructions
                    text.insertText(key, replacementRange: selection)
                    instructions += Measure.counters().instructions - start
                    Measure.pump(0.04)
                }
                print("typing mainMInstrPerKey=\(instructions / Double(draft.count)) keys=\(draft.count)")
                return instructions > 0 && text.string == prefix + draft && chatTextAttributes(from: text.attributedString()).sorted() == attributes.sorted()
            }
            func insert(_ string: String) -> () -> Void {
                { text.insertText(string, replacementRange: text.selectedRange()) }
            }
            func delete() -> () -> Void {
                { text.deleteBackward(nil) }
            }
            var results: [Bool] = []
            let interval = Double(ProcessInfo.processInfo.environment["SCREENLAB_TYPING_INTERVAL"] ?? "") ?? 0.12
            let words = record("type", window: window, probe: probe, steps: [(0, insert("asdas"))], tail: 0.4)
            results.append(report("typing one line", words))
            let grow = record("grow", window: window, probe: probe, steps: (0 ..< 6).map { (Double($0) * interval, insert("\n")) }, tail: 0.5)
            results.append(report("newlines up to seven lines", grow))
            let shrink = record("shrink", window: window, probe: probe, steps: (0 ..< 6).map { (Double($0) * interval, delete()) }, tail: 0.5)
            results.append(report("deleting back to one line", shrink))
            let slow = record("slow", window: window, probe: probe, steps: (0 ..< 4).map { (Double($0) * 0.4, insert("\n")) }, tail: 0.5)
            results.append(report("newlines one by one", slow))
            bench.view.removeFromSuperview()
            return results.allSatisfy { $0 }
        }
    }
}

enum DrawnGlass {
    static func frame(of member: CALayer, in root: CALayer) -> CGRect? {
        guard let base = root.presentation(), let presented = member.presentation() else { return nil }
        let target = presented.convert(presented.bounds, to: base)
        var best: (rect: CGRect, score: CGFloat)?
        func walk(_ layer: CALayer) {
            if String(describing: type(of: layer)) == "CASDFElementLayer", let p = layer.presentation(), p.opacity > 0.01 {
                let rect = p.convert(p.bounds, to: base)
                let score = abs(rect.minX - target.minX) + abs(rect.width - target.width) + abs(rect.midY - target.midY) * 0.25
                if abs(rect.minX - target.minX) < 3, score < (best?.score ?? .infinity) {
                    best = (rect, score)
                }
            }
            layer.sublayers?.forEach(walk)
        }
        walk(root)
        return best?.rect
    }
}
