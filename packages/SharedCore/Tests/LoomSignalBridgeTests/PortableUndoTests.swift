import Foundation
import LoomUI
import PlatformServices
import Strings
@testable import LoomSignalBridge
import XCTest

final class PortableUndoTests: XCTestCase {
    func testCommandZReplaysTheHistoryOfTheWindow() {
        let window = PortableWindow(size: CGSize(width: 200, height: 100)), history = UndoManager()
        defer { window.close() }
        var steps: [String] = []
        func change(_ text: String) {
            steps.append(text)
            history.registerUndo(withTarget: window) { _ in change(text == "do" ? "undo" : "do") }
        }
        func press(_ held: DesktopKeyModifiers...) {
            window.sendEvent(DesktopInputEvent(typeMask: PlatformEventKind.keyDown.mask, kind: .keyDown, hostWindow: window, clickCount: 1, characters: "z", charactersIgnoringModifiers: "z", keyPress: KeyboardKey.Z.rawValue, modifiers: DesktopKeyModifiers(held), location: .zero))
        }
        change("do")
        press(.meta)
        XCTAssertEqual(steps, ["do"])
        window.undoHistory = history
        press(.meta, .alt)
        XCTAssertEqual(steps, ["do"])
        press(.meta)
        XCTAssertEqual(steps, ["do", "undo"])
        press(.meta)
        XCTAssertEqual(steps, ["do", "undo"])
        press(.meta, .shift)
        XCTAssertEqual(steps, ["do", "undo", "do"])
    }
}
