import AppKit
import ChatModeTypes
import FoundationUtils
import InputDataUI
import InputTextView
import XCTest
import LoomCore
import LoomUI
import LoomAppKit; import Colors
@testable import ChatUI
@testable import ChatInputPanel

private func startGeom(_ layer: CALayer) -> (CGPoint, CGSize) {
    var pos = layer.position, size = layer.bounds.size
    for key in layer.animationKeys() ?? [] {
        guard let anim = layer.animation(forKey: key) as? CABasicAnimation, let path = anim.keyPath else { continue }
        if path == "position", let f = (anim.fromValue as? NSValue)?.pointValue { pos = anim.isAdditive ? CGPoint(x: pos.x + f.x, y: pos.y + f.y) : f }
        else if path == "position.x", let f = (anim.fromValue as? NSNumber).map({ CGFloat($0.doubleValue) }) { pos.x = anim.isAdditive ? pos.x + f : f }
        else if path == "position.y", let f = (anim.fromValue as? NSNumber).map({ CGFloat($0.doubleValue) }) { pos.y = anim.isAdditive ? pos.y + f : f }
        else if !anim.isAdditive, path == "bounds", let f = (anim.fromValue as? NSValue)?.rectValue { size = f.size }
        else if !anim.isAdditive, path == "bounds.size", let f = (anim.fromValue as? NSValue)?.sizeValue { size = f }
    }
    return (pos, size)
}

func composerOrigin(_ layer: CALayer, upTo top: CALayer, start: Bool) -> CGPoint? {
    var point = layer.convert(layer.bounds, to: top).origin, current: CALayer? = layer
    while let l = current, l !== top {
        guard let parent = l.superlayer else { return nil }; current = parent
        if start {
            let (pos, size) = startGeom(l), anchor = l.anchorPoint, previous = parent.convert(l.position, to: top)
            let next = parent.convert(CGPoint(x: pos.x + (l.bounds.width - size.width) * anchor.x, y: pos.y + (l.bounds.height - size.height) * anchor.y), to: top)
            point.x += next.x - previous.x; point.y += next.y - previous.y
        }
    }
    return current == nil ? nil : point
}

final class ChatInputChipsGrowthTests: XCTestCase {
    private struct Rig { let window: NSWindow; let host: ChatInputDocumentHost; let part: ChatInputPartScreen }
    private struct Drawn: Equatable { let attach: CGPoint; let icon: CGPoint; let chip: CGPoint }

    private func makeRig() throws -> Rig {
        UITestBootstrap.install()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 600), styleMask: [.borderless], backing: .buffered, defer: false); window.isReleasedWhenClosed = false
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 600)); content.wantsLayer = true; window.contentView = content
        let env = composerEnvironment(), host = try ChatInputDocumentHost.inScene(env, size: content.bounds.size, frame: NSRect(x: 0, y: 500, width: 600, height: 100)); content.addSubview(host.view)
        window.orderFrontRegardless()
        let chips = [ChatCustomInputChip(id: "model", title: "GPT 6.2 Sol"), ChatCustomInputChip(id: "effort", title: "Medium")]
        let part = try XCTUnwrap(ChatInputPartScreen.chips(environment: env, size: NSMakeSize(200, ChatInputChipsView.height), items: { chips }))
        part.attach(to: host, role: "chips")
        return Rig(window: window, host: host, part: part)
    }

    private func place(_ rig: Rig, textHeight: CGFloat, width: CGFloat = 600, hasChips: Bool = true, resize: Bool = true, motion: Value = .null) {
        let contentHeight = textHeight + (hasChips ? ChatInputChipsView.height : 0)
        if resize { rig.host.composerFrame = NSRect(x: 0, y: 588 - contentHeight, width: width, height: contentHeight + 12) }
        rig.host.planningRuntime.handle("compose", [["w": loomD(width), "h": loomD(rig.host.composerBounds.height), "attach": 40, "chips": .bool(hasChips), "kind": "normal", "draft": 0, "minimum": 0, "maximum": 500, "measured": loomD(textHeight), "accessoryH": 0], motion, .null])
        rig.host.place(motion: motion)
    }

    private func icon(_ rig: Rig) throws -> CALayer { try XCTUnwrap(rig.host.view.attachmentLayer(id: rig.part.key + ".attach")) }

    private func drawn(_ rig: Rig, start: Bool) throws -> Drawn {
        let view = rig.host.view, top = try XCTUnwrap(view.layer), chip = try XCTUnwrap(view.attachmentLayers(id: rig.part.key + ".chip0").first)
        let attach = try XCTUnwrap(view.pageRect(id: rig.part.key + ".attach"))
        return Drawn(attach: attach.origin, icon: try XCTUnwrap(composerOrigin(icon(rig), upTo: top, start: start)), chip: try XCTUnwrap(composerOrigin(chip, upTo: top, start: start)))
    }

    private func assertStartsWhereDrawn(_ rig: Rig, before: Drawn, _ label: String, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(try drawn(rig, start: true), before, label, file: file, line: line)
        let end = try drawn(rig, start: false), icon = try icon(rig)
        XCTAssertTrue(end.chip.x - end.attach.x == before.chip.x - before.attach.x && end.attach.x == before.attach.x && icon.contents != nil && !icon.isHidden && icon.opacity == 1, label, file: file, line: line)
    }

    private func settle(_ rig: Rig) {
        CATransaction.flush(); RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        var pending = [rig.host.view.layer].compactMap { $0 }
        while let l = pending.popLast() { l.removeAllAnimations(); pending.append(contentsOf: l.sublayers ?? []) }
        CATransaction.flush(); RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
    }

    func testTheChipsRowStaysInPlaceWithItsAttachIconWhenTheFieldFirstGrows() throws {
        let motion: Value = ["duration": 0.2, "curve": "easeOut"]
        do {
            let rig = try makeRig(); defer { rig.window.close() }
            place(rig, textHeight: 36); settle(rig)
            let before = try drawn(rig, start: false); place(rig, textHeight: 54, motion: motion)
            try assertStartsWhereDrawn(rig, before: before, "first growth after immediate")
        }
        do {
            let rig = try makeRig(); defer { rig.window.close() }
            place(rig, textHeight: 36, hasChips: false); settle(rig)
            place(rig, textHeight: 36, motion: motion); settle(rig)
            let arrived = try drawn(rig, start: false)
            place(rig, textHeight: 36, width: 590); try assertStartsWhereDrawn(rig, before: arrived, "immediate after arrival"); settle(rig)
            place(rig, textHeight: 36, width: 600); try assertStartsWhereDrawn(rig, before: arrived, "second immediate"); settle(rig)
            let before = try drawn(rig, start: false); place(rig, textHeight: 54, motion: motion); try assertStartsWhereDrawn(rig, before: before, "first growth"); settle(rig)
            let grown = try drawn(rig, start: false); place(rig, textHeight: 72, motion: motion); try assertStartsWhereDrawn(rig, before: grown, "second growth")
        }
        do {
            let rig = try makeRig(); defer { rig.window.close() }
            place(rig, textHeight: 36, hasChips: false); settle(rig)
            place(rig, textHeight: 36, motion: motion)
            let arriving = try drawn(rig, start: false)
            place(rig, textHeight: 36, width: 590)
            rig.host.batch { place(rig, textHeight: 54, resize: false, motion: motion); place(rig, textHeight: 54, motion: motion) }
            try assertStartsWhereDrawn(rig, before: arriving, "two-step growth while arriving")
        }
    }
}
