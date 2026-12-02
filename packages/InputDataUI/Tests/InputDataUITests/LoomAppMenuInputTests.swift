import AppKit
import LoomUI
import TGUIKit
import XCTest
@testable import InputDataUI

final class LoomAppMenuInputTests: XCTestCase {
    private final class KeyWindow: Window {
        override var isKeyWindow: Bool { true }
    }

    func testMenusUseLegacyKeyboardPrioritiesUntilTheyClose() throws {
        UITestBootstrap.install()
        let previousContext = LoomAppMenuHooks.context
        LoomAppMenuHooks.context = { _ in LoomUIContext(theme: .light, localize: { $0 }) }
        let frame = NSRect(x: 200, y: 200, width: 420, height: 300)
        let window = KeyWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let anchor = NSView(frame: NSRect(origin: .zero, size: frame.size))
        window.contentView = anchor
        window.makeKeyAndOrderFront(nil)
        defer {
            AppMenu.closeAll()
            window.close()
            LoomAppMenuHooks.context = previousContext
        }

        let owner = NSObject()
        var received: [String] = []
        window.set(handler: { _ in received.append("delete"); return .invoked }, with: owner, for: .Delete, priority: .low)
        window.set(handler: { _ in received.append("tab"); return .invoked }, with: owner, for: .Tab, priority: .high)
        window.set(handler: { _ in received.append("command-down"); return .invoked }, with: owner, for: .DownArrow, priority: .low, modifierFlags: [.command])
        func send(_ code: UInt16, _ characters: String, flags: NSEvent.ModifierFlags = []) throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
            NSApp.sendEvent(event)
        }
        let openingEvent = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: 100, y: 180), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        for mode in [AppMenu.AppearMode.click, .hover] {
            var pickCount = 0
            let menu = ContextMenu()
            menu.addItem(ContextMenuItem("Reply", handler: { pickCount += 1 }))
            LoomAppMenu(menu: menu, appearMode: mode).show(event: openingEvent, view: anchor)
            XCTAssertTrue(menu.isShown)

            try send(51, "\u{7f}")
            try send(51, "\u{7f}", flags: .option)
            try send(48, "\t")
            try send(125, "\u{f701}", flags: .command)
            XCTAssertEqual(received, ["command-down"])
            XCTAssertTrue(menu.isShown)
            try send(125, "\u{f701}")
            try send(36, "\r")
            XCTAssertEqual(pickCount, 1)
            XCTAssertFalse(menu.isShown)

            LoomAppMenu(menu: menu, appearMode: mode).show(event: openingEvent, view: anchor)
            XCTAssertTrue(menu.isShown)
            try send(53, "\u{1b}")
            XCTAssertFalse(menu.isShown)
            XCTAssertEqual(pickCount, 1)
            try send(51, "\u{7f}", flags: .option)
            try send(48, "\t")
            XCTAssertEqual(received, ["command-down", "delete", "tab"])
            received.removeAll()
        }

        window.copyhandler = { received.append("parent-copy") }
        let oldest = ContextMenu()
        oldest.addItem(ContextMenuItem("Copy Older", handler: { received.append("older-copy") }, keyEquivalent: .cmdc))
        let newest = ContextMenu()
        let copied = expectation(description: "The newest menu receives Edit → Copy")
        newest.addItem(ContextMenuItem("Copy Newest", handler: {
            received.append("newest-copy")
            copied.fulfill()
        }, keyEquivalent: .cmdc))
        LoomAppMenu(menu: oldest).show(event: openingEvent, view: anchor)
        LoomAppMenu(menu: newest).show(event: openingEvent, view: anchor)
        XCTAssertTrue(oldest.isShown)
        XCTAssertTrue(newest.isShown)
        window.copyFromFirstResponder(window)
        wait(for: [copied], timeout: 1)
        XCTAssertFalse(oldest.isShown)
        XCTAssertFalse(newest.isShown)
        window.copyFromFirstResponder(window)
        XCTAssertEqual(received, ["newest-copy", "parent-copy"])
    }
}
