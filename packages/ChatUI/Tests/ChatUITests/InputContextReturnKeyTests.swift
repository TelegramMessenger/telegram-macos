import PlatformServices
import XCTest
@testable import ChatInputPanel

@MainActor
final class InputContextReturnKeyTests: XCTestCase {
    func testAListLeavesTheNewLineKeysToTheField() {
        let asks = [PlatformModifierFlags.shift, .option, [.shift, .capsLock], [], .command, .capsLock].map {
            InputContextHelper.asksForNewLine(UITestBootstrap.key(36, $0))
        }
        XCTAssertEqual(asks, [true, true, true, false, false, false])
    }
}
