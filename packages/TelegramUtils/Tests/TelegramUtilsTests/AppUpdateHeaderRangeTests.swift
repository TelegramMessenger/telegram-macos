@testable import TelegramUtils
import XCTest

final class AppUpdateHeaderRangeTests: XCTestCase {
    func testTheBoldHeaderEndsAtTheFirstLineInUTF16Units() {
        let english = "Telegram was updated to version 12.4\n\n— Fixes"
        XCTAssertEqual(appUpdateHeaderRange(english), 0 ..< 36)
        let russian = "Telegram обновлён до версии 12.4\n\n— Исправления"
        XCTAssertEqual(appUpdateHeaderRange(russian), 0 ..< 32)
        let chinese = "Telegram 已更新至 12.4\n\n— 修复"
        XCTAssertEqual(appUpdateHeaderRange(chinese), 0 ..< 18)
        let emoji = "🎉 Telegram 12.4\nNotes"
        XCTAssertEqual(appUpdateHeaderRange(emoji), 0 ..< 16)
    }

    func testTheRangeStaysInsideTheText() {
        for text in ["Telegram обновлён до версии 12.4\n\n— Исправления", "Telegram 已更新至 12.4\n\n— 修复", "🎉 Telegram 12.4\nNotes"] {
            let range = appUpdateHeaderRange(text)!
            XCTAssertLessThan(range.upperBound, text.utf16.count)
            XCTAssertEqual((text as NSString).character(at: range.upperBound), 0x0A)
        }
    }

    func testTextWithoutANewlineHasNoHeader() {
        XCTAssertNil(appUpdateHeaderRange("Telegram 12.4"))
    }
}
