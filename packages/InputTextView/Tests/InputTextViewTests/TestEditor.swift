import LoomCore
import XCTest
#if os(macOS)
import AppKit
import LoomAppKit

extension PlatformTextEditor {
    var native: MacTextEditor { self as! MacTextEditor }
    var layoutManager: NSLayoutManager? { native.textLayout.manager }
    var undoManager: UndoManager? { native.editor.undoManager }
    var history: EditHistory { EditHistory(manager: native.editor.undoManager!) }
}

struct EditHistory {
    let manager: UndoManager
    var canUndo: Bool { manager.canUndo }
    func undo() { manager.undo() }
    func redo() { manager.redo() }

    func group(_ edits: () -> Void) {
        manager.groupsByEvent = false
        manager.beginUndoGrouping()
        edits()
        manager.endUndoGrouping()
    }
}

final class EditorWindow {
    let window: NSWindow
    var focused: AnyObject? { window.firstResponder }

    init(size: CGSize) {
        window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
    }

    deinit { window.close() }

    var content: LoomHost? { window.contentView }
    func add(_ view: NSView) { window.contentView?.addSubview(view) }
    func focus(_ view: NSView?) { window.makeFirstResponder(view) }
    func press(_ view: any LoomPageView, at point: CGPoint) throws { view.mouseDown(with: try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))) }

    func pressShiftReturn(in view: NSView) throws {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .shift, timestamp: 0, windowNumber: 0, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)
        view.keyDown(with: try XCTUnwrap(event))
    }
}

func clips(_ view: any LoomPageView) -> Bool { view.layer?.masksToBounds ?? true }

func paste(_ text: String, into view: any LoomPageView) throws {
    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    XCTAssertTrue(pasteboard.setString(text, forType: .string))
    XCTAssertEqual((view as? LoomPageHostView)?.readSelection(from: pasteboard), true)
}
#else
import Foundation
import LoomNavigation
import LoomSignalBridge
import PlatformServices
@testable import LoomUI

extension PlatformTextEditor {
    var history: EditHistory { EditHistory(editor: (surface as! any LoomPageView).documentTextInput as! LoomTypesetEditor) }
}

struct EditHistory {
    let editor: LoomTypesetEditor
    var canUndo: Bool { editor.history.canUndo }
    func undo() { _ = editor.performCommand("undo:") }
    func redo() { _ = editor.performCommand("redo:") }

    func group(_ edits: () -> Void) {
        editor.history.beginUndoGrouping()
        edits()
        editor.history.endUndoGrouping()
    }
}

final class EditorWindow {
    let window: PortableWindow
    var focused: AnyObject? { window.focusTarget }

    init(size: CGSize) { window = PortableWindow(size: size) }

    var content: LoomHost? { window.root }
    func add(_ view: LoomHostView) { window.root.addSubview(view) }
    func focus(_ view: (any LoomPageView)?) { _ = window.makeFirstResponder(view) }
    func press(_ view: any LoomPageView, at point: CGPoint) throws { window.sendEvent(DesktopInputEvent(typeMask: PlatformEventKind.mouseDown.mask, kind: .mouseDown, hostWindow: window, clickCount: 1, location: view.convert(point, to: nil))) }

    func pressShiftReturn(in view: any LoomPageView) throws {
        XCTAssertTrue(window.makeFirstResponder(view))
        window.sendEvent(DesktopInputEvent(typeMask: PlatformEventKind.keyDown.mask, kind: .keyDown, hostWindow: window, characters: "\r", charactersIgnoringModifiers: "\r",
                                           keyPress: 36, modifiers: .shift, location: .zero))
    }
}

func clips(_ view: any LoomPageView) -> Bool { view.masksToBounds }

func paste(_ text: String, into view: any LoomPageView) throws {
    defer { Platform.current.pasteboard.declareTypes([]) }
    XCTAssertTrue(Platform.current.pasteboard.setString(text, forType: .string))
    XCTAssertEqual(view.documentTextInput?.performCommand("paste:"), true)
}

extension LoomInputFactoryTests {
    func testTabMovesBetweenHostedAndPlainFieldsWithoutEditing() throws {
        let view = try show(), host = window.window
        func tab(_ modifiers: DesktopKeyModifiers = []) {
            host.sendEvent(DesktopInputEvent(typeMask: PlatformEventKind.keyDown.mask, kind: .keyDown, hostWindow: host,
                                             keyPress: 48, modifiers: modifiers, location: .zero))
        }
        XCTAssertTrue(view.focusField(id: "title", selectAll: false))
        tab()
        XCTAssertEqual(view.focusedFieldId, "about")
        tab(.shift)
        XCTAssertEqual(view.focusedFieldId, "title")
        tab(.shift)
        XCTAssertEqual(view.focusedFieldId, "plain")
        XCTAssertEqual(view.runtime.value(of: "title"), .string("ab"))
        XCTAssertEqual(view.runtime.value(of: "about"), .string("one"))
    }
}
#endif
