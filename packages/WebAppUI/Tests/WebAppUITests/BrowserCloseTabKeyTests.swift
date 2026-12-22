import AppKit
import XCTest
@testable import WebAppUI

final class BrowserCloseTabKeyTests: XCTestCase {
    func testCloseTabFollowsTheLayoutCharacterNotTheKeyPosition() throws {
        func command(_ characters: String, keyCode: UInt16) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode))
        }
        XCTAssertFalse(BrowserStateContext.isCloseTabKey(try command("z", keyCode: 13)))
        XCTAssertTrue(BrowserStateContext.isCloseTabKey(try command("w", keyCode: 6)))
    }
}
