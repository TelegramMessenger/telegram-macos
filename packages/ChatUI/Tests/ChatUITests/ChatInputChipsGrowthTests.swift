import AppKit
import ChatModeTypes
import InputDataUI
import InputTextView
import XCTest
import LoomCore
import LoomTelegram
import LoomUI
import TelegramTheme
import TGUIKit
@testable import ChatUI

final class ChatInputChipsGrowthTests: XCTestCase {
    private struct Rig {
        let window: NSWindow
        let root: NSView
        let host: ChatInputDocumentHost
        let part: ChatInputDocumentPart
        let chips: ChatInputChipsLoomHost
    }

    private func makeRig() throws -> Rig {
        UITestBootstrap.install()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 600))
        content.wantsLayer = true
        window.contentView = content
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 100))
        root.wantsLayer = true
        content.addSubview(root)
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let host = try XCTUnwrap(ChatInputDocumentHost(environment: environment, root: root, textView: UITextView(frame: .zero), fieldHost: ChatInputDocumentFieldHost(frame: .zero)))
        root.addSubview(host.view)
        window.orderFrontRegardless()
        let presentation = theme
        let chips = [ChatCustomInputChip(id: "model", title: "GPT 6.2 Sol"), ChatCustomInputChip(id: "effort", title: "Medium")]
        let chipsHost = try XCTUnwrap(ChatInputChipsLoomHost(environment: environment, chips: chips, attach: presentation.icons.chat_input_attach, attachLabel: "Attach", theme: presentation, size: NSMakeSize(200, ChatInputChipsView.height)))
        chipsHost.screen.attach(to: host, role: "chips")
        let part = try XCTUnwrap(chipsHost.screen.part)
        return Rig(window: window, root: root, host: host, part: part, chips: chipsHost)
    }

    private func place(_ rig: Rig, textHeight: CGFloat, width: CGFloat = 600, hasChips: Bool = true, resize: Bool = true, transition: ContainedViewLayoutTransition) {
        let chipsHeight = hasChips ? ChatInputChipsView.height : 0
        let contentHeight = textHeight + chipsHeight
        let sendSize = NSMakeSize(32, 32)
        if resize { rig.root.setFrameSize(NSSize(width: width, height: contentHeight + 12)) }
        let layout = ChatInputDocumentLayout.root(ChatInputRootLoomLayout.Input(width: width, keyboardShown: false, bottomHeight: 0, contentHeight: contentHeight, edge: 12, gap: 10, inputBottomInset: 12, glassBottomMargin: 12, keyboardInset: 3, keyboardSide: 13, botMenu: nil, attachSize: NSMakeSize(40, 40), hasChips: hasChips, inField: false, sendSize: sendSize, fieldInset: 4, fieldHeight: 32, chipsHeight: ChatInputChipsView.height))
        let field = ChatInputDocumentLayout.field(ChatInputDocumentLayout.Field(width: layout.field.width, contentWidth: layout.field.width, contentHeight: contentHeight, textSize: NSMakeSize(400, textHeight), accessorySize: .zero, accessoryShown: false, replyAccessoryHeight: 0, accessoryHeight: 0, staged: false, sendAs: false, richDraftHeight: nil, richDraftSlot: textHeight, expand: nil, entertainment: NSMakeSize(40, 40), hasChips: hasChips, inField: false, sendSize: sendSize))
        var extras = ChatInputDocumentLayout.Extras()
        extras.accessoryShown = false
        let placements = ChatInputDocumentLayout.placements(size: rig.root.bounds.size, root: layout, field: field, visibility: ChatInputDocumentLayout.Visibility(), extras: extras)
        rig.host.place(placements, order: ChatInputDocumentLayout.order, transition: transition)
    }

    private static func startPosition(_ layer: CALayer) -> CGPoint {
        var position = layer.position
        for key in layer.animationKeys() ?? [] {
            guard let animation = layer.animation(forKey: key) as? CABasicAnimation, let path = animation.keyPath else { continue }
            let from = animation.fromValue as? NSValue
            switch path {
            case "position":
                if let from = from?.pointValue {
                    if animation.isAdditive { position.x += from.x; position.y += from.y } else { position = from }
                }
            case "position.x":
                if let from = (animation.fromValue as? NSNumber).map({ CGFloat($0.doubleValue) }) { position.x = animation.isAdditive ? position.x + from : from }
            case "position.y":
                if let from = (animation.fromValue as? NSNumber).map({ CGFloat($0.doubleValue) }) { position.y = animation.isAdditive ? position.y + from : from }
            default:
                break
            }
        }
        return position
    }

    private static func startSize(_ layer: CALayer) -> CGSize {
        var size = layer.bounds.size
        for key in layer.animationKeys() ?? [] {
            guard let animation = layer.animation(forKey: key) as? CABasicAnimation, !animation.isAdditive, let path = animation.keyPath else { continue }
            if path == "bounds", let from = (animation.fromValue as? NSValue)?.rectValue { size = from.size }
            if path == "bounds.size", let from = (animation.fromValue as? NSValue)?.sizeValue { size = from }
        }
        return size
    }

    private static func origin(_ layer: CALayer, upTo top: CALayer, start: Bool) -> CGPoint? {
        var point = CGPoint.zero
        var current: CALayer? = layer
        while let l = current, l !== top {
            let position = start ? startPosition(l) : l.position
            let size = start ? startSize(l) : l.bounds.size
            point.x += position.x - l.anchorPoint.x * size.width
            point.y += position.y - l.anchorPoint.y * size.height
            current = l.superlayer
        }
        return current == nil ? nil : point
    }

    private struct Drawn: Equatable {
        let attach: CGPoint
        let icon: CGPoint
        let chip: CGPoint
    }

    private func layers(_ rig: Rig) throws -> (attach: CALayer, icon: CALayer, chip: CALayer) {
        let attach = try XCTUnwrap(rig.host.view.element(id: rig.part.key + ".attach"))
        let icon = try XCTUnwrap(attach.children.first { $0.kind == .image })
        let chip = try XCTUnwrap(rig.host.view.element(id: rig.part.key + ".chip0"))
        return (try XCTUnwrap(attach.renderObject as? CALayer), try XCTUnwrap(icon.renderObject as? CALayer), try XCTUnwrap(chip.renderObject as? CALayer))
    }

    private func drawn(_ rig: Rig, start: Bool) throws -> Drawn {
        let top = try XCTUnwrap(rig.host.view.layer)
        let (attach, icon, chip) = try layers(rig)
        return Drawn(attach: try XCTUnwrap(Self.origin(attach, upTo: top, start: start)),
                     icon: try XCTUnwrap(Self.origin(icon, upTo: top, start: start)),
                     chip: try XCTUnwrap(Self.origin(chip, upTo: top, start: start)))
    }

    private func assertStartsWhereDrawn(_ rig: Rig, before: Drawn, _ label: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let start = try drawn(rig, start: true)
        XCTAssertEqual(start, before, "\(label): the chips row must start where it was drawn", file: file, line: line)
        let end = try drawn(rig, start: false)
        XCTAssertEqual(end.chip.x - end.attach.x, before.chip.x - before.attach.x, "\(label): the chips keep their place after the attach slot", file: file, line: line)
        XCTAssertEqual(end.attach.x, before.attach.x, "\(label): the chips row never moves sideways", file: file, line: line)
        let icon = try layers(rig).icon
        XCTAssertNotNil(icon.contents, "\(label): the attach icon stays drawn", file: file, line: line)
        XCTAssertFalse(icon.isHidden, label, file: file, line: line)
        XCTAssertEqual(icon.opacity, 1, label, file: file, line: line)
    }

    private func settle(_ rig: Rig) {
        CATransaction.flush()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        var pending: [CALayer] = [rig.host.view.layer].compactMap { $0 }
        while let layer = pending.popLast() {
            layer.removeAllAnimations()
            pending.append(contentsOf: layer.sublayers ?? [])
        }
        CATransaction.flush()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
    }

    func testTheChipsRowStaysInPlaceWithItsAttachIconWhenTheFieldFirstGrows() throws {
        let motion: ContainedViewLayoutTransition = .animated(duration: 0.2, curve: .easeOut)
        do {
            let rig = try makeRig()
            defer { rig.window.close() }
            place(rig, textHeight: 36, transition: .immediate)
            settle(rig)
            let before = try drawn(rig, start: false)
            place(rig, textHeight: 54, transition: motion)
            try assertStartsWhereDrawn(rig, before: before, "first growth after an immediate layout")
        }
        do {
            let rig = try makeRig()
            defer { rig.window.close() }
            place(rig, textHeight: 36, hasChips: false, transition: .immediate)
            settle(rig)
            place(rig, textHeight: 36, transition: motion)
            settle(rig)
            let arrived = try drawn(rig, start: false)
            place(rig, textHeight: 36, width: 590, transition: .immediate)
            try assertStartsWhereDrawn(rig, before: arrived, "an immediate layout after the chips arrived animated")
            settle(rig)
            place(rig, textHeight: 36, width: 600, transition: .immediate)
            try assertStartsWhereDrawn(rig, before: arrived, "a second immediate layout")
            settle(rig)
            let before = try drawn(rig, start: false)
            place(rig, textHeight: 54, transition: motion)
            try assertStartsWhereDrawn(rig, before: before, "first growth after the chips arrived animated")
            settle(rig)
            let grown = try drawn(rig, start: false)
            place(rig, textHeight: 72, transition: motion)
            try assertStartsWhereDrawn(rig, before: grown, "second growth")
        }
        do {
            let rig = try makeRig()
            defer { rig.window.close() }
            place(rig, textHeight: 36, hasChips: false, transition: .immediate)
            settle(rig)
            place(rig, textHeight: 36, transition: motion)
            let arriving = try drawn(rig, start: false)
            place(rig, textHeight: 36, width: 590, transition: .immediate)
            rig.host.batch {
                place(rig, textHeight: 54, resize: false, transition: motion)
                place(rig, textHeight: 54, transition: motion)
            }
            try assertStartsWhereDrawn(rig, before: arriving, "growth in two steps while the chips are still arriving")
        }
    }
}
