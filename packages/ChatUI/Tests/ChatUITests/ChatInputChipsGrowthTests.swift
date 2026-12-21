import AppKit
import ChatModeTypes
import InputDataUI
import InputTextView
import XCTest
import LoomCore
import LoomUI
import TelegramTheme
import LoomAppKit; import FoundationUtils; import Colors
@testable import ChatUI
@testable import ChatInputPanel

final class ChatInputChipsGrowthTests: XCTestCase {
    private struct Rig { let window: NSWindow; let root: NSView; let host: ChatInputDocumentHost; let part: ChatInputPartScreen }
    private struct Drawn: Equatable { let attach: CGPoint; let icon: CGPoint; let chip: CGPoint }

    private func makeRig() throws -> Rig {
        UITestBootstrap.install()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 600), styleMask: [.borderless], backing: .buffered, defer: false); window.isReleasedWhenClosed = false
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 600)); content.wantsLayer = true; window.contentView = content
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 100)); root.wantsLayer = true; content.addSubview(root)
        let env = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let host = try XCTUnwrap(ChatInputDocumentHost(environment: env, frame: root.bounds, textView: InputEditingSession(size: .zero))); root.addSubview(host.view)
        window.orderFrontRegardless()
        let chips = [ChatCustomInputChip(id: "model", title: "GPT 6.2 Sol"), ChatCustomInputChip(id: "effort", title: "Medium")]
        let part = try XCTUnwrap(ChatInputPartScreen.chips(environment: env, size: NSMakeSize(200, ChatInputChipsView.height), items: { chips }))
        part.attach(to: host, role: "chips")
        return Rig(window: window, root: root, host: host, part: part)
    }

    private func place(_ rig: Rig, textHeight: CGFloat, width: CGFloat = 600, hasChips: Bool = true, resize: Bool = true, transition: ContainedViewLayoutTransition) {
        let contentHeight = textHeight + (hasChips ? ChatInputChipsView.height : 0), sendSize = NSMakeSize(32, 32)
        if resize { rig.root.setFrameSize(NSSize(width: width, height: contentHeight + 12)); rig.host.placeComposer(frame: rig.root.bounds, transition: .immediate) }
        let layout = ChatInputDocumentLayout.root(width: width, contentHeight: contentHeight, attachSize: NSMakeSize(40, 40), hasChips: hasChips, inField: false, sendSize: sendSize)
        let field = ChatInputDocumentLayout.field(width: layout.inputFrame("field").width, contentWidth: layout.inputFrame("field").width, contentHeight: contentHeight, textSize: NSMakeSize(400, textHeight), accessorySize: .zero, accessoryShown: false, replyAccessoryHeight: 0, accessoryHeight: 0, staged: false, sendAs: false, richDraftHeight: nil, richDraftSlot: textHeight, expand: nil, entertainment: NSMakeSize(40, 40), hasChips: hasChips, inField: false, sendSize: sendSize)
        rig.host.place(ChatInputDocumentLayout.placements(size: rig.root.bounds.size, root: layout, field: field, visibility: LoomRecord(), extras: ["accessoryShown": false]), order: ChatInputDocumentLayout.order, transition: transition)
    }

    private static func startGeom(_ layer: CALayer) -> (CGPoint, CGSize) {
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

    private static func origin(_ layer: CALayer, upTo top: CALayer, start: Bool) -> CGPoint? {
        var point = CGPoint.zero, current: CALayer? = layer
        while let l = current, l !== top {
            let (pos, size) = start ? startGeom(l) : (l.position, l.bounds.size)
            point.x += pos.x - l.anchorPoint.x * size.width; point.y += pos.y - l.anchorPoint.y * size.height; current = l.superlayer
        }
        return current == nil ? nil : point
    }

    private func layers(_ rig: Rig) throws -> (attach: CALayer, icon: CALayer, chip: CALayer) {
        let attach = try XCTUnwrap(rig.host.view.element(id: rig.part.key + ".attach"))
        let icon = try XCTUnwrap(attach.children.first { $0.kind == .image }), chip = try XCTUnwrap(rig.host.view.element(id: rig.part.key + ".chip0"))
        return (try XCTUnwrap(attach.renderObject as? CALayer), try XCTUnwrap(icon.renderObject as? CALayer), try XCTUnwrap(chip.renderObject as? CALayer))
    }

    private func drawn(_ rig: Rig, start: Bool) throws -> Drawn {
        let top = try XCTUnwrap(rig.host.view.layer), (a, i, c) = try layers(rig)
        return Drawn(attach: try XCTUnwrap(Self.origin(a, upTo: top, start: start)), icon: try XCTUnwrap(Self.origin(i, upTo: top, start: start)), chip: try XCTUnwrap(Self.origin(c, upTo: top, start: start)))
    }

    private func assertStartsWhereDrawn(_ rig: Rig, before: Drawn, _ label: String, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(try drawn(rig, start: true), before, label, file: file, line: line)
        let end = try drawn(rig, start: false), icon = try layers(rig).icon
        XCTAssertTrue(end.chip.x - end.attach.x == before.chip.x - before.attach.x && end.attach.x == before.attach.x && icon.contents != nil && !icon.isHidden && icon.opacity == 1, label, file: file, line: line)
    }

    private func settle(_ rig: Rig) {
        CATransaction.flush(); RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        var pending = [rig.host.view.layer].compactMap { $0 }
        while let l = pending.popLast() { l.removeAllAnimations(); pending.append(contentsOf: l.sublayers ?? []) }
        CATransaction.flush(); RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
    }

    func testTheChipsRowStaysInPlaceWithItsAttachIconWhenTheFieldFirstGrows() throws {
        let motion: ContainedViewLayoutTransition = .animated(duration: 0.2, curve: .easeOut)
        do {
            let rig = try makeRig(); defer { rig.window.close() }
            place(rig, textHeight: 36, transition: .immediate); settle(rig)
            let before = try drawn(rig, start: false); place(rig, textHeight: 54, transition: motion)
            try assertStartsWhereDrawn(rig, before: before, "first growth after immediate")
        }
        do {
            let rig = try makeRig(); defer { rig.window.close() }
            place(rig, textHeight: 36, hasChips: false, transition: .immediate); settle(rig)
            place(rig, textHeight: 36, transition: motion); settle(rig)
            let arrived = try drawn(rig, start: false)
            place(rig, textHeight: 36, width: 590, transition: .immediate); try assertStartsWhereDrawn(rig, before: arrived, "immediate after arrival"); settle(rig)
            place(rig, textHeight: 36, width: 600, transition: .immediate); try assertStartsWhereDrawn(rig, before: arrived, "second immediate"); settle(rig)
            let before = try drawn(rig, start: false); place(rig, textHeight: 54, transition: motion); try assertStartsWhereDrawn(rig, before: before, "first growth"); settle(rig)
            let grown = try drawn(rig, start: false); place(rig, textHeight: 72, transition: motion); try assertStartsWhereDrawn(rig, before: grown, "second growth")
        }
        do {
            let rig = try makeRig(); defer { rig.window.close() }
            place(rig, textHeight: 36, hasChips: false, transition: .immediate); settle(rig)
            place(rig, textHeight: 36, transition: motion)
            let arriving = try drawn(rig, start: false)
            place(rig, textHeight: 36, width: 590, transition: .immediate)
            rig.host.batch { place(rig, textHeight: 54, resize: false, transition: motion); place(rig, textHeight: 54, transition: motion) }
            try assertStartsWhereDrawn(rig, before: arriving, "two-step growth while arriving")
        }
    }
}
