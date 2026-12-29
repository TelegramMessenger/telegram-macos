#if !canImport(AppKit)
import LoomCore
import LoomSignalBridge
import LoomUI
import PlatformServices
import XCTest
@testable import GalleryUI

final class GalleryBackButtonTests: XCTestCase {
    private func press(_ code: UInt16, in window: PortableWindow) throws -> KeyHandlerResult? {
        let event = DesktopInputEvent(typeMask: PlatformEventKind.keyDown.mask, kind: .keyDown, hostWindow: window, characters: "", charactersIgnoringModifiers: "", keyPress: code, modifiers: .holding([]), location: .zero)
        return window.router.key(try XCTUnwrap(event.loomEvent), isKeyWindow: { true })
    }

    func testTheMouseBackButtonLeavesTheViewerAsEscapeDoes() throws {
        let window = PortableWindow(size: CGSize(width: 400, height: 300)), owner = NSObject()
        var left = 0
        window.setGalleryKeyHandler({ _ in left += 1; return .invoked }, with: owner, for: .Escape)
        XCTAssertEqual(try press(53, in: window), .invoked)
        XCTAssertEqual(left, 1)
        XCTAssertEqual(try press(LoomKeyNames.pointerBack, in: window), .invoked)
        XCTAssertEqual(left, 2)
        window.removeAllHandlers(for: owner)
        XCTAssertNotEqual(try press(LoomKeyNames.pointerBack, in: window), .invoked)
        XCTAssertEqual(left, 2)
    }

    func testOnlyEscapeIsJoinedByTheBackButton() throws {
        let window = PortableWindow(size: CGSize(width: 400, height: 300)), owner = NSObject()
        var presses = 0
        window.setGalleryKeyHandler({ _ in presses += 1; return .invoked }, with: owner, for: .Space)
        window.setGalleryKeyHandler({ _ in presses += 1; return .invoked }, with: owner, for: .Escape, modifierFlags: [.command])
        XCTAssertNotEqual(try press(LoomKeyNames.pointerBack, in: window), .invoked)
        XCTAssertEqual(presses, 0)
    }
}
#endif
