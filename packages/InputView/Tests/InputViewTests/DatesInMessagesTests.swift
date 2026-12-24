import Foundation
import TelegramCore
import XCTest
@testable import ChatInputText

final class DatesInMessagesTests: XCTestCase {
    private func dates(in text: String) -> [String] {
        ChatTextInputState(inputText: text, selectionRange: 0 ..< 0, attributes: []).messageTextEntities(extractDates: true).compactMap { entity in
            guard case let .FormattedDate(format, date) = entity.type else { return nil }
            return (text as NSString).substring(with: NSRange(entity.range)) + (format == .relative ? " = relative" : " = \(date)")
        }
    }

    func testAMessageWithADayAndATime() throws {
        let setting = "AutomaticDateDetectionEnabled1TGGrowingTextView", saved = UserDefaults.standard.object(forKey: setting), calendar = Calendar(identifier: .gregorian)
        defer { UserDefaults.standard.set(saved, forKey: setting) }
        UserDefaults.standard.set(true, forKey: setting)
        let tomorrow = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: Date()).flatMap { calendar.date(bySettingHour: 18, minute: 30, second: 0, of: $0) })
        XCTAssertEqual(dates(in: "See you tomorrow at 18:30"), ["tomorrow at 18:30 = \(Int(tomorrow.timeIntervalSince1970))"])
        XCTAssertEqual(dates(in: "Back in 5 minutes"), ["in 5 minutes = relative"])
        XCTAssertEqual(dates(in: "See you tomorrow"), [])
        UserDefaults.standard.set(false, forKey: setting)
        XCTAssertEqual(dates(in: "See you tomorrow at 18:30"), [])
    }
}
