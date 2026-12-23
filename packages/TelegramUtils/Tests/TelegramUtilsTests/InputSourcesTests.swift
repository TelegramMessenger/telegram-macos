import FoundationUtils
import PlatformServices
import SwiftSignalKit
import TelegramUtils
import XCTest

final class InputSourcesTests: XCTestCase {
    func testLanguagesFollowTheKeyboardUntilTheSourceIsReleased() {
        let input = Platform.current.input
        weak var released: InputSources?
        var received: [[String]] = []
        do {
            let sources = InputSources()
            released = sources
            _ = sources.value.start(next: { received.append($0) })
            XCTAssertEqual(received.last, [input.keyboardLocale])
            NotificationCenter.default.post(name: input.keyboardSelectionDidChange, object: nil)
            XCTAssertEqual(received.last, input.keyboardLanguages.uniqueElements)
        }
        XCTAssertNil(released)
        NotificationCenter.default.post(name: input.keyboardSelectionDidChange, object: nil)
    }
}
