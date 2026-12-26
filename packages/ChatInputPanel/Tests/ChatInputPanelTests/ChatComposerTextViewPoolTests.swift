import Foundation
import LoomUI
import TelegramTheme
import XCTest
@testable import ChatInputPanel

final class ChatComposerTextViewPoolTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        TelegramThemeHooks.install(TelegramThemeHooks(image: { _ in LoomImage(size: CGSize(width: 1, height: 1)) }, liteMode: { .standart }))
    }

    func testASpareFieldIsMadeAfterThePauseAndNotAtOnce() {
        let size = CGSize(width: 100, height: 50)
        _ = ChatComposerTextViewPool.take(size: size)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        XCTAssertNil(ChatComposerTextViewPool.take(size: size))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.6))
        XCTAssertNotNil(ChatComposerTextViewPool.take(size: size))
    }
}
