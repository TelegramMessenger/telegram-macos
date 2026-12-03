import AppKit
import ChatUI
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TGUIKit
import InputView

enum ChatInputAccessoryScene {
    private static let size = NSSize(width: 600, height: 900)

    private struct Sample {
        let time: Double
        let field: CGRect
        let text: CGRect
        let glass: CGRect
        let attach: CGRect
        let header: CGRect?
        let headerOpacity: Float
    }

    private static func views(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(views)
    }

    private static func frame(_ layer: CALayer, in root: CALayer) -> CGRect? {
        guard let presented = layer.presentation(), let base = root.presentation() else { return nil }
        return presented.convert(presented.bounds, to: base)
    }

    private static func visible(_ layer: CALayer, in root: CALayer) -> CGRect? {
        guard var rect = frame(layer, in: root) else { return nil }
        var current = layer.superlayer
        while let l = current, l !== root {
            let p = l.presentation() ?? l
            if p.masksToBounds || p.mask != nil, let clip = frame(l, in: root) {
                rect = rect.intersection(clip)
            }
            current = l.superlayer
        }
        return rect.isNull || rect.height <= 0 ? nil : rect
    }

    private static func opacity(_ layer: CALayer) -> Float {
        var value: Float = 1
        var current: CALayer? = layer
        while let l = current {
            let p = l.presentation() ?? l
            value *= p.isHidden ? 0 : p.opacity
            current = l.superlayer
        }
        return value
    }

    private struct Probe {
        let field: NSView
        let text: NSView
        let element: (String) -> CALayer?
        let suffix: (String) -> CALayer?
    }

    private static func sample(_ probe: Probe, root: CALayer, time: Double) -> Sample? {
        guard let fieldLayer = probe.field.layer, let field = frame(fieldLayer, in: root),
              let textLayer = probe.text.layer, let text = frame(textLayer, in: root),
              let glassLayer = probe.element("glass.text"), let glass = DrawnGlass.frame(of: glassLayer, in: root),
              let attachLayer = probe.element("glass.attach"), let attach = DrawnGlass.frame(of: attachLayer, in: root) else { return nil }
        let headerLayer = probe.suffix("dismiss")
        return Sample(time: time, field: field, text: text, glass: glass, attach: attach, header: headerLayer.flatMap { visible($0, in: root) }, headerOpacity: headerLayer.map(opacity) ?? 0)
    }

    private static func record(window: NSWindow, probe: Probe, change: () -> Void, tail: Double) -> [Sample] {
        guard let root = window.contentView?.layer else { return [] }
        window.displayIfNeeded()
        CATransaction.flush()
        Measure.pump(0.1)
        var result: [Sample] = []
        if let value = sample(probe, root: root, time: -1) {
            result.append(value)
        }
        let start = CACurrentMediaTime()
        change()
        while CACurrentMediaTime() - start < tail {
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
        print("chat-input-accessory: \(name)")
        for s in samples {
            let header = s.header.map { String(format: "%6.1f..%6.1f a=%.2f", $0.minY, $0.maxY, s.headerOpacity) } ?? String(format: "- a=%.2f", s.headerOpacity)
            print(String(format: "  t=%6.3f (top..bottom) glass %6.1f..%6.1f field %6.1f..%6.1f text %6.1f..%6.1f attach %6.1f..%6.1f header %@",
                         s.time, s.glass.minY, s.glass.maxY, s.field.minY, s.field.maxY, s.text.minY, s.text.maxY, s.attach.minY, s.attach.maxY, header))
        }
        guard let first = samples.first, let last = samples.last, samples.count > 4 else {
            print("chat-input-accessory: \(name): no samples: FAIL")
            return false
        }
        let resized = abs(first.glass.height - last.glass.height)
        let bottoms = samples.map { max(abs($0.glass.maxY - last.glass.maxY), abs($0.field.maxY - last.field.maxY), abs($0.attach.maxY - last.attach.maxY)) }.max() ?? 0
        let frameInterval = 1.0 / 60.0
        let tops = samples.map { sample -> CGFloat in
            samples.filter { abs($0.time - sample.time) <= frameInterval + 0.001 }.map { abs($0.field.minY - sample.glass.minY) }.min() ?? 0
        }.max() ?? 0
        let outside = samples.map { s -> CGFloat in
            guard let header = s.header, s.headerOpacity > 0.05 else { return 0 }
            return max(0, s.glass.minY - header.minY)
        }.max() ?? 0
        let overlap = samples.map { s -> CGFloat in
            guard let header = s.header, s.headerOpacity > 0.3 else { return 0 }
            return max(0, header.maxY - s.text.minY)
        }.max() ?? 0
        let checks: [(String, CGFloat, CGFloat)] = [
            ("the bottom edge, the text glass and the attach button stay", bottoms, 1.0),
            ("the drawn glass matches the text clip's top within one display frame", tops, 3.0),
            ("the visible header never sticks out above the glass", outside, 1.0),
            ("a header more than 30% opaque never covers the text", overlap, 1.0),
        ]
        print(String(format: "chat-input-accessory: %@: the glass changes its height by %.1f pt %@", name, resized, resized > 20 ? "ok" : "FAIL"))
        for (check, value, limit) in checks {
            print(String(format: "chat-input-accessory: %@: %@: %.1f pt %@", name, check, value, value <= limit ? "ok" : "FAIL"))
        }
        return resized > 20 && checks.allSatisfy { $0.1 <= $0.2 }
    }

    static func run() -> Bool {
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
        guard let edited = history.filter({ !$0.text.isEmpty }).min(by: { $0.text.count < $1.text.count }) else { return false }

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
                print("chat-input-accessory: no field host")
                return false
            }
            let looms = { views(bench.view).compactMap { $0 as? LoomView } }
            func find(_ match: @escaping (Element) -> Bool) -> CALayer? {
                for loom in looms() {
                    guard let top = loom.runtime.root else { continue }
                    var found: CALayer?
                    top.forEachDescendant { e in
                        guard found == nil, match(e) else { return }
                        found = e.renderObject as? CALayer
                    }
                    if let found {
                        return found
                    }
                }
                return nil
            }
            let probe = Probe(field: field, text: input.textView.inputView, element: { id in
                find { $0.style.id == id && (!id.hasPrefix("glass.") || $0.style.backdrop != .null) }
            }, suffix: { suffix in
                find { $0.style.id.hasSuffix(suffix) }
            })
            let interaction = input.chatInteraction
            var results: [Bool] = []
            interaction.update(animated: false) { $0.withEditMessage(edited) }
            Measure.pump(0.4)
            interaction.cancelEditing(true)
            Measure.pump(0.4)
            let open = record(window: window, probe: probe, change: {
                interaction.update(animated: true) { $0.withEditMessage(edited) }
            }, tail: 0.5)
            results.append(report("the edit header opens", open))
            let close = record(window: window, probe: probe, change: {
                interaction.cancelEditing(true)
            }, tail: 0.5)
            results.append(report("the edit header closes", close))
            for delta: CGFloat in [-160, 160] {
                let resized = record(window: window, probe: probe, change: {
                    bench.view.setFrameSize(NSSize(width: bench.view.frame.width, height: bench.view.frame.height + delta))
                    bench.view.layoutSubtreeIfNeeded()
                }, tail: 0.3)
                guard let last = resized.last else {
                    results.append(false)
                    continue
                }
                let offset = max(abs(last.field.minY - last.glass.minY), abs(last.field.maxY - last.glass.maxY), abs(last.text.maxY - last.field.maxY + 7))
                let name = delta < 0 ? "the chat gets shorter" : "the chat gets taller"
                print(String(format: "chat-input-accessory: %@: the field and its drawn glass stay together: %.1f pt %@", name, offset, offset <= 1 ? "ok" : "FAIL"))
                results.append(offset <= 1)
            }
            bench.view.removeFromSuperview()
            return results.allSatisfy { $0 }
        }
    }
}
