import LoomSignalBridge
import XCTest
@testable import ChatInputPanel

final class ChatComposerTextViewPoolTests: XCTestCase {
    func testASpareFieldIsMadeAfterThePauseAndNotAtOnce() {
        Hosts.prepare()
        let size = CGSize(width: 100, height: 50)
        _ = ChatComposerTextViewPool.take(size: size)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        XCTAssertNil(ChatComposerTextViewPool.take(size: size))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.6))
        XCTAssertNotNil(ChatComposerTextViewPool.take(size: size))
    }
}
