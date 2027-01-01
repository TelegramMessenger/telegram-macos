import AppKit
import HostedRows
import InputDataUI
import LoomUI
import TelegramCore
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private func copied(_ flags: EngineMessage.Flags, _ body: (MountedFallback, any LoomPageView, () -> String?) throws -> Void) throws {
        applyMacEnglishStrings()
        try cardContext { context, peer, _ in
            var copied: String?
            let loom = LoomMediaTestContext(account: context.account, accountManager: context.accountManager)
            loom.loomUI = LoomUIEnvironment {
                var context = LoomUIContext(theme: .light, localize: { $0 })
                context.copyAttributedText = { copied = $0.string; return true }
                context.textMenu = { copied = $1.text }
                return context
            }
            let fallback = try mountedFallback(CGSize(width: 460, height: 0), peer: peer, context: loom, flags: flags)
            defer { fallback.window.close() }
            try body(fallback, fallback.preview.view) {
                copied = nil
                _ = fallback.preview.view.tryToPerform(NSSelectorFromString("copy:"), with: nil)
                return copied
            }
        }
    }

    private func mouse(_ type: NSEvent.EventType, _ point: CGPoint, _ view: NSView, _ window: NSWindow) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 1, windowNumber: window.windowNumber,
                                         context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    private func dragOverBoth(_ fallback: MountedFallback, _ view: any LoomPageView) throws {
        let item = fallback.item, from = CGPoint(x: item.bodyFrame.minX + 1, y: item.bodyFrame.minY + 8)
        let to = CGPoint(x: item.updateFrame.maxX - 1, y: item.updateFrame.midY)
        for (type, point) in [(NSEvent.EventType.leftMouseDown, from), (.leftMouseDragged, to), (.leftMouseUp, to)] {
            let event = try mouse(type, point, view, fallback.window)
            switch type {
            case .leftMouseDown: view.mouseDown(with: event)
            case .leftMouseDragged: view.mouseDragged(with: event)
            default: view.mouseUp(with: event)
            }
            view.updateNow()
        }
    }

    func testFallbackSelectsOverBothTextsAndKeepsTheSelection() throws {
        try copied(.Incoming) { fallback, view, copy in
            let item = fallback.item, update = try XCTUnwrap(item.updateLayout?.value.string)
            try dragOverBoth(fallback, view)
            XCTAssertEqual(copy(), fallback.caption + "\n" + update)
            let arrow = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.shift, .numericPad, .function], timestamp: 2, windowNumber: fallback.window.windowNumber,
                                                       context: nil, characters: "\u{F702}", charactersIgnoringModifiers: "\u{F702}", isARepeat: false, keyCode: 123))
            XCTAssertTrue(view.window?.firstResponder === view)
            for _ in 0 ... update.count { fallback.window.sendEvent(arrow) }
            XCTAssertEqual(copy(), String(fallback.caption.dropLast()))
            _ = item.makeSize(255, oldWidth: 460)
            XCTAssertTrue(fallback.preview.bind(item, in: CGRect(x: 12, y: 20, width: 255, height: item.height), animated: false))
            XCTAssertEqual(copy(), String(fallback.caption.dropLast()))
        }
    }

    func testProtectedFallbackSpeaksOpensLinksAndNeverCopies() throws {
        try copied([.Incoming, .CopyProtected]) { fallback, view, copy in
            let interactions = fallback.item.textLayout.label.interactions, previous = interactions.processURL
            defer { interactions.processURL = previous }
            var opened = 0
            interactions.processURL = { _ in opened += 1 }
            view.updateNow()
            let group = try XCTUnwrap(view.accessibilityChildren()?.first as? NSAccessibilityElement)
            XCTAssertEqual(group.accessibilityLabel(), fallback.caption)
            var spoken = group.accessibilityChildren() as? [NSAccessibilityElement] ?? []
            spoken += spoken.flatMap { $0.accessibilityChildren() as? [NSAccessibilityElement] ?? [] }
            let link = try XCTUnwrap(spoken.first { $0.accessibilityRole() == .link && $0.accessibilityLabel() == "Alice" })
            XCTAssertTrue(link.accessibilityPerformPress())
            XCTAssertEqual(opened, 1)

            try dragOverBoth(fallback, view)
            XCTAssertNil(copy())
            XCTAssertNil(view.selectedPageText)
            XCTAssertNil(view.validRequestor(forSendType: .string, returnType: nil))
            let item = NSMenuItem(title: "Copy", action: NSSelectorFromString("copy:"), keyEquivalent: "c")
            XCTAssertEqual((view as? NSUserInterfaceValidations)?.validateUserInterfaceItem(item), false)
            view.rightMouseDown(with: try mouse(.rightMouseDown, CGPoint(x: fallback.item.bodyFrame.minX + 4, y: fallback.item.bodyFrame.minY + 8), view, fallback.window))
            XCTAssertNil(copy())
        }
    }
}
