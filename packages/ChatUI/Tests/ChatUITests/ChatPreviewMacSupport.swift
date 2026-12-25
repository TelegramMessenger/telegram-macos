import AppKit
import InlineStickerLayer
import LoomAppKit
import LoomCore
import LoomUI
import XCTest
@testable import ChatUI

final class PreviewParagraphHarness {
    let paragraph: ChatPreviewParagraph
    let window: PreviewPointerWindow
    let host: View
    var view: LoomView { paragraph.view }
    var allowsCopy: Bool
    private(set) var text: TelegramTextLayout?

    init(_ text: TelegramTextLayout? = nil, allowsCopy: Bool = true, shell: Bool = false, prepared: ChatPreviewParagraph.Prepared? = nil) {
        self.paragraph = shell ? ChatPreviewParagraph(shell: true) : ChatPreviewParagraph()
        self.allowsCopy = allowsCopy
        let frame = NSRect(x: 0, y: 0, width: 340, height: 80)
        window = PreviewPointerWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        host = View(frame: frame); window.contentView = host; host.addSubview(paragraph.view)
        if let text { show(text, prepared: prepared) }
    }

    func close() { paragraph.view.removeFromSuperview(); window.contentView = nil; window.close() }
    func show(_ text: TelegramTextLayout, prepared: ChatPreviewParagraph.Prepared? = nil) {
        self.text = text; let allowsCopy = self.allowsCopy
        paragraph.update(text, prepared: prepared ?? ChatPreviewParagraph.prepare(text), selectable: true, allowsCopy: { allowsCopy })
        paragraph.setFrame(CGRect(origin: CGPoint(x: 10, y: 10), size: paragraph.text?.layoutSize ?? .zero), stamp: nil, stampFrame: .zero)
    }
    var body: Element? { view.element(id: "body-ink") }
    func point(_ p: CGPoint) -> CGPoint { let o = body.map { view.rect(of: $0).origin } ?? .zero; return CGPoint(x: o.x + 2 + p.x, y: o.y + 3 + p.y) }
    func point(in r: CGRect) -> CGPoint { point(CGPoint(x: r.midX, y: r.midY)) }
    func point(at range: NSRange) -> CGPoint? { text?.rects(of: range).first.map { point(in: $0) } }
    func event(_ type: NSEvent.EventType, at p: CGPoint, clicks: Int = 1, flags: NSEvent.ModifierFlags = []) -> NSEvent {
        let loc = view.convert(p, to: nil); window.pointer = loc
        return NSEvent.mouseEvent(with: type, location: loc, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
    }
    func click(at p: CGPoint, clicks: Int = 1, flags: NSEvent.ModifierFlags = []) {
        view.mouseDown(with: event(.leftMouseDown, at: p, clicks: clicks, flags: flags))
        view.mouseUp(with: event(.leftMouseUp, at: p, clicks: clicks, flags: flags))
    }
    func rightClick(at p: CGPoint) { view.rightMouseDown(with: event(.rightMouseDown, at: p)) }
}

final class PreviewPointerWindow: Window {
    var pointer: NSPoint = .zero
    var simulatesKeyAppearance = false
    override var isKeyWindow: Bool { simulatesKeyAppearance || super.isKeyWindow }
    override var mouseLocationOutsideOfEventStream: NSPoint { pointer }
    static func host(_ view: NSView, key: Bool = false) -> PreviewPointerWindow {
        let w = PreviewPointerWindow(contentRect: view.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.simulatesKeyAppearance = key; w.contentView = view; return w
    }
    func mouseEvent(_ type: NSEvent.EventType, in view: NSView, at point: CGPoint, clicks: Int = 1) throws -> NSEvent {
        pointer = view.convert(point, to: nil)
        return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: pointer, modifierFlags: [], timestamp: 1, windowNumber: windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1))
    }
    func clickNative(_ view: NSView, at point: CGPoint, clicks: Int = 1) throws {
        view.mouseDown(with: try mouseEvent(.leftMouseDown, in: view, at: point, clicks: clicks))
        view.mouseUp(with: try mouseEvent(.leftMouseUp, in: view, at: point, clicks: clicks))
    }
    func rightClick(_ view: NSView, at point: CGPoint) throws { view.rightMouseDown(with: try mouseEvent(.rightMouseDown, in: view, at: point)) }
}
