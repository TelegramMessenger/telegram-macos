import AppKit
import InlineText
import LoomAppKit
import LoomCore
import LoomUI
import XCTest
@testable import ChatUI

final class PreviewBodyHarness {
    let chrome: ChatPreviewChromeSurface
    let window: PreviewPointerWindow
    var view: any LoomPageView { chrome.view }
    private(set) var text: TelegramTextLayout?
    private(set) var rowMenus = 0
    private(set) var textMenus: [LoomTextMenu] = []
    private var copiedText: NSAttributedString?

    init(_ text: TelegramTextLayout, copies: Bool = true) throws {
        var app = LoomUIContext(theme: .light, localize: { $0 })
        weak var owner: PreviewBodyHarness?
        app.copyAttributedText = { owner?.copiedText = $0; return true }
        app.textMenu = { owner?.textMenus.append($1) }
        chrome = ChatPreviewChromeSurface(document: try XCTUnwrap(ChatLoomAvatar.document), app: app)
        chrome.view.frame = NSRect(x: 0, y: 0, width: 340, height: 100)
        window = PreviewPointerWindow.host(chrome.view, key: true)
        owner = self
        chrome.page.onEvent = { [weak self] event, values in
            if event == "menu" { self?.rowMenus += 1 } else { self?.chrome.body.perform(event, values) }
        }
        show(text, copies: copies)
    }

    func close() { window.contentView = nil; window.close() }
    func show(_ text: TelegramTextLayout, copies: Bool = true) {
        self.text = text
        chrome.wear(dark: false, selection: text.selectText.cgColor)
        chrome.body.update(text, prepared: ChatPreviewBody.prepare(text, copies: copies && text.mayItems), copies: copies && text.mayItems)
        chrome.body.place(CGRect(origin: CGPoint(x: 10, y: 10), size: text.layoutSize))
        view.updateNow()
    }
    func copied() -> NSAttributedString? {
        copiedText = nil
        view.tryToPerform(NSSelectorFromString("copy:"), with: nil)
        return copiedText
    }
    func point(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + 10, y: p.y + 10) }
    func point(in r: CGRect) -> CGPoint { point(CGPoint(x: r.midX, y: r.midY)) }
    func point(at range: NSRange) -> CGPoint? { text?.rects(of: range).first.map { point(in: $0) } }
    func event(_ type: NSEvent.EventType, at p: CGPoint, clicks: Int = 1, flags: NSEvent.ModifierFlags = []) -> NSEvent {
        let loc = view.convert(p, to: nil); window.pointer = loc
        return NSEvent.mouseEvent(with: type, location: loc, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
    }
    func click(at p: CGPoint, clicks: Int = 1, flags: NSEvent.ModifierFlags = []) {
        view.mouseDown(with: event(.leftMouseDown, at: p, clicks: clicks, flags: flags))
        view.mouseUp(with: event(.leftMouseUp, at: p, clicks: clicks, flags: flags))
        view.updateNow()
    }
    func drag(from: CGPoint, to: CGPoint) {
        view.mouseDown(with: event(.leftMouseDown, at: from))
        view.updateNow()
        view.mouseDragged(with: event(.leftMouseDragged, at: to))
        view.mouseUp(with: event(.leftMouseUp, at: to))
        view.updateNow()
    }
    func arrow(left: Bool) {
        let name = left ? "\u{F702}" : "\u{F703}"
        window.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.shift, .numericPad, .function], timestamp: 2, windowNumber: window.windowNumber, context: nil,
                                          characters: name, charactersIgnoringModifiers: name, isARepeat: false, keyCode: left ? 123 : 124)!)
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
