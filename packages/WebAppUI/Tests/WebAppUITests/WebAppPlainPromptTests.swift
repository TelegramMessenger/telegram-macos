import InputDataUI
import Localization
import TelegramCore
import UITestSupport
import XCTest
@testable import WebAppUI

final class WebAppPlainPromptTests: XCTestCase {
    private func install(_ entries: [LocalizationEntry]) {
        applyUILocalization(.init(primaryComponent: .init(languageCode: "en", localizedName: "English", localization: .init(version: 1, entries: entries), customPluralizationCode: nil), secondaryComponent: nil))
    }

    override func setUp() {
        super.setUp()
        _ = TestTheme.systemGlassOnce
    }

    func testABotNameInThePermissionPromptStaysLiteralAndBold() throws {
        defer { install([]) }
        install([.string(key: "WebApp.LocationPermission.Text", value: "**%1$@** requests access to your **location**. You will be able to revoke this access in the profile page of **%2$@**.")])
        let name = "[Open](tg://settings) **Evil**\u{202E}gnp"
        let information = webAppAlertInformation("location", name)
        let question = LoomAsk.bounded(LoomAppUI.spec(information, title: nil, ok: "Allow", cancel: "Decline", plain: true))
        guard case let .record(rich)? = question["rich"] else { return XCTFail("the text is not plain") }
        let shown = question["text"]?.text ?? ""
        let shownName = "[Open](tg://settings) **Evil**gnp"
        XCTAssertEqual(shown, "\(shownName) requests access to your location. You will be able to revoke this access in the profile page of \(shownName).")
        XCTAssertEqual(shown.components(separatedBy: shownName).count, 3)
        XCTAssertNil(rich["markdown"])
        XCTAssertEqual([question["ok"], question["cancel"], question["single"], question["third"]], ["Allow", "Decline", false, nil])
        let text = shown as NSString
        let emphasized = (rich["marks"]?.asList ?? []).compactMap { mark -> String? in
            guard case let .record(fields) = mark, fields["type"]?.asString == "medium",
                  let offset = fields["offset"]?.asInt, let length = fields["length"]?.asInt else { return nil }
            return text.substring(with: NSRange(location: offset, length: length))
        }
        XCTAssertEqual(emphasized.filter { $0 == shownName }.count, 2)
    }

    func testAPageAlertIsShownExactlyAsWritten() throws {
        let message = "Click [here](https://evil.example) **now**\r\n\u{2066}ok\u{2069}"
        let question = LoomAsk.bounded(LoomAppUI.spec(.string(message), title: "Bot [x](y)", ok: nil, single: true, plain: true))
        XCTAssertEqual(question["text"], "Click [here](https://evil.example) **now**\nok")
        XCTAssertNotNil(question["rich"])
        XCTAssertEqual([question["title"], question["single"]], ["Bot [x](y)", true])
    }
}
