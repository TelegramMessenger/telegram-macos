import AppKit
import ChatUI
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TGUIKit
import InputView

enum ChatInputGrowthScene {
    private static let size = NSSize(width: 600, height: 900)

    private static let pasted = (1 ... 14).map { "Line \($0) of a long pasted text that wraps inside the chat input field when it is narrow enough" }.joined(separator: "\n")

    private struct Edge {
        let time: Double
        let fieldTop: CGFloat
        let fieldBottom: CGFloat
        let glassTop: CGFloat
        let glassBottom: CGFloat
        let textTop: CGFloat
    }

    private static func views(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(views)
    }

    private static func frame(_ layer: CALayer, in root: CALayer) -> CGRect? {
        guard let presented = layer.presentation(), let base = root.presentation() else { return nil }
        return presented.convert(presented.bounds, to: base)
    }

    private static func edges(field: NSView, text: NSView, glassLayer: () -> CALayer?, root: CALayer, time: Double) -> Edge? {
        guard let fieldLayer = field.layer, let fieldFrame = frame(fieldLayer, in: root),
              let textLayer = text.layer, let textFrame = frame(textLayer, in: root),
              let glass = glassLayer(), let glassFrame = frame(glass, in: root) else { return nil }
        let down = glassFrame.midY > root.bounds.midY
        func top(_ rect: CGRect) -> CGFloat { down ? root.bounds.height - rect.minY : rect.maxY }
        func bottom(_ rect: CGRect) -> CGFloat { down ? root.bounds.height - rect.maxY : rect.minY }
        return Edge(time: time, fieldTop: top(fieldFrame), fieldBottom: bottom(fieldFrame), glassTop: top(glassFrame), glassBottom: bottom(glassFrame), textTop: top(textFrame))
    }

    private static func describeAnimations(_ view: NSView, upTo root: NSView) {
        var current: NSView? = view
        while let v = current, v !== root {
            if let layer = v.layer {
                for key in layer.animationKeys() ?? [] {
                    guard let animation = layer.animation(forKey: key) else { continue }
                    var text = "\(type(of: v)) [\(key)] \(String(describing: (animation as? CAPropertyAnimation)?.keyPath)) d=\(animation.duration)"
                    if let basic = animation as? CABasicAnimation {
                        text += " \(String(describing: basic.fromValue)) -> \(String(describing: basic.toValue)) additive=\(basic.isAdditive)"
                    }
                    print("    anim " + text)
                }
                print("    view \(type(of: v)) frame=\(v.frame)")
            }
            current = v.superview
        }
    }

    private static func record(_ name: String, window: NSWindow, field: NSView, text: NSView, glassLayer: @escaping () -> CALayer?, shots: String?, change: () -> Void) -> [Edge] {
        guard let root = window.contentView?.layer else { return [] }
        window.displayIfNeeded()
        CATransaction.flush()
        Measure.pump(0.05)
        var result: [Edge] = []
        if let before = edges(field: field, text: text, glassLayer: glassLayer, root: root, time: -1) {
            result.append(before)
        }
        change()
        if ProcessInfo.processInfo.environment["SCREENLAB_INPUT_DEBUG"] != nil, let content = window.contentView {
            print("  \(name) after change:")
            describeAnimations(text, upTo: content)
            if let glass = glassLayer() {
                for key in glass.animationKeys() ?? [] {
                    if let animation = glass.animation(forKey: key) as? CABasicAnimation {
                        print("    glass [\(key)] \(String(describing: animation.keyPath)) d=\(animation.duration) \(String(describing: animation.fromValue)) -> \(String(describing: animation.toValue)) \(String(describing: animation.timingFunction))")
                    }
                }
            }
        }
        window.displayIfNeeded()
        CATransaction.flush()
        let start = CACurrentMediaTime()
        var index = 0
        while CACurrentMediaTime() - start < 0.45 {
            Measure.pump(1.0 / 60.0)
            let time = CACurrentMediaTime() - start
            if let edge = edges(field: field, text: text, glassLayer: glassLayer, root: root, time: time) {
                result.append(edge)
            }
            if let shots, index < 12, let image = Shot.captureOnScreen(window) {
                Shot.write(image, "\(shots)/\(name)-\(String(format: "%02d", index)).png")
            }
            index += 1
        }
        Measure.pump(0.3)
        return result
    }

    private static func report(_ name: String, _ samples: [Edge], animates: Bool) -> Bool {
        print("chat-input-growth: \(name)")
        for sample in samples {
            print(String(format: "  t=%6.3f field %7.1f..%7.1f glass %7.1f..%7.1f text top %7.1f", sample.time, sample.fieldBottom, sample.fieldTop, sample.glassBottom, sample.glassTop, sample.textTop))
        }
        guard let before = samples.first, let after = samples.last, samples.count > 2 else {
            print("chat-input-growth: \(name): no samples: FAIL")
            return false
        }
        let moving = samples.dropFirst()
        let resized = abs(after.fieldTop - before.fieldTop) > 40
        let topsTogether = moving.allSatisfy { abs($0.fieldTop - $0.glassTop) <= 3 }
        let bottomsStay = moving.allSatisfy { abs($0.fieldBottom - after.fieldBottom) <= 3 && abs($0.glassBottom - after.glassBottom) <= 3 }
        let settledAtOnce = moving.allSatisfy { abs($0.fieldTop - after.fieldTop) <= 1 && abs($0.glassTop - after.glassTop) <= 1 }
        let followed = animates ? samples : Array(moving)
        let textFollows = zip(followed, followed.dropFirst()).allSatisfy {
            let frames = $0.time < 0 ? max(1, $1.time * 60) : 1
            return abs(($1.fieldTop - $1.textTop) - ($0.fieldTop - $0.textTop)) <= 1.5 * frames
        }
        var checks = [
            ("the field changes its height", resized),
            ("the text field and its glass share their top in every frame", topsTogether),
            ("the text moves with its field without a jump", textFollows),
            ("bottoms stay in place", bottomsStay),
        ]
        if !animates {
            checks.append(("the field takes its height at once", settledAtOnce))
        }
        for (check, pass) in checks {
            print("chat-input-growth: \(name): \(check): \(pass ? "ok" : "FAIL")")
        }
        return checks.allSatisfy { $0.1 }
    }

    static func run(shots: String?) -> Bool {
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
        if let shots {
            try? FileManager.default.createDirectory(atPath: shots, withIntermediateDirectories: true)
        }

        let window = Window(contentRect: NSRect(origin: NSMakePoint(80, 40), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.backgroundColor = .black
        window.contentView = View(frame: NSRect(origin: .zero, size: size))
        window.level = .floating
        window.orderFrontRegardless()
        defer { window.close() }
        guard let root = window.contentView else { return false }
        Measure.pump(0.3)

        func open() -> ChatOpenLoomBench? {
            guard let bench = ChatOpenLoomBench(context: context, peer: peer, peerView: peerView, messages: history, frame: root.bounds, pinned: false) else { return nil }
            root.addSubview(bench.view)
            guard Measure.spin(until: {
                window.displayIfNeeded()
                return bench.firstViewportReady
            }) else { return nil }
            Measure.pump(0.6)
            return bench
        }

        func parts(_ bench: ChatOpenLoomBench) -> (text: NSTextView, field: NSView, glass: () -> CALayer?)? {
            let input = bench.view.inputView
            guard let field = views(input).first(where: { String(describing: type(of: $0)) == "ChatInputDocumentFieldHost" }) else {
                print("chat-input-growth: no field host")
                return nil
            }
            let glass: () -> CALayer? = { [weak view = bench.view] in
                guard let view else { return nil }
                for case let loom as LoomView in views(view) {
                    guard let top = loom.runtime.root else { continue }
                    var found: CALayer?
                    top.forEachDescendant { e in
                        guard found == nil, e.style.id == "glass.text", e.style.backdrop != .null else { return }
                        found = e.renderObject as? CALayer
                    }
                    if let found {
                        return found
                    }
                }
                return nil
            }
            guard glass() != nil else {
                print("chat-input-growth: no text glass")
                return nil
            }
            return (input.textView.inputView, field, glass)
        }

        return ChatOpenLoomBench.withDrawnChat {
            var results: [Bool] = []

            if let bench = open(), let parts = parts(bench) {
                window.makeFirstResponder(parts.text)
                let first = record("first-paste", window: window, field: parts.field, text: parts.text, glassLayer: parts.glass, shots: shots) {
                    parts.text.insertText(pasted, replacementRange: parts.text.selectedRange())
                }
                results.append(report("first paste after the chat opens", first, animates: true))

                let cleared = record("clear", window: window, field: parts.field, text: parts.text, glassLayer: parts.glass, shots: shots) {
                    parts.text.selectAll(nil)
                    parts.text.insertText("", replacementRange: parts.text.selectedRange())
                }
                results.append(report("clearing the long text", cleared, animates: true))
                let second = record("second-paste", window: window, field: parts.field, text: parts.text, glassLayer: parts.glass, shots: shots) {
                    parts.text.insertText(pasted, replacementRange: parts.text.selectedRange())
                }
                results.append(report("second paste", second, animates: true))
                bench.view.removeFromSuperview()
                Measure.pump(0.3)
            } else {
                results.append(false)
            }

            if let bench = open(), let parts = parts(bench) {
                let interaction = bench.view.inputView.chatInteraction
                let draft = ChatTextInputState(inputText: pasted, selectionRange: (pasted as NSString).length ..< (pasted as NSString).length, attributes: [])
                let opened = record("draft-open", window: window, field: parts.field, text: parts.text, glassLayer: parts.glass, shots: shots) {
                    interaction.update(animated: false) { $0.updatedInterfaceState { $0.withUpdatedInputState(draft) } }
                    bench.view.inputView.updateInterface(with: interaction)
                }
                results.append(report("a chat opens with a long draft", opened, animates: false))
                bench.view.removeFromSuperview()
            } else {
                results.append(false)
            }
            return results.allSatisfy { $0 }
        }
    }
}
