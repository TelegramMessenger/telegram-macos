import LoomUI; import Colors; import AppKit
import ColorPalette
import LoomCore
import TelegramTheme
import XCTest
import InputDataUI
@testable import WebAppUI

final class WebAppPlainPromptTests: XCTestCase {
    private static let themeInstalled: Void = {
        let image = NSImage(size: NSSize(width: 24, height: 24), flipped: false) { rect in PlatformColor.black.nsColor.setFill(); rect.fill(); return true }
        TelegramThemeHooks.install(TelegramThemeHooks(
            image: { _ in LoomImage(image) }, icons: { generateIcons(from: $0, bubbled: $1) },
            setDefaultTheme: { _ in }, liteMode: { .standart }, darkAppearance: { theme }
        ))
        telegramUpdateTheme(generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: .init()), animated: false)
    }()

    override func setUp() {
        super.setUp()
        _ = Self.themeInstalled
    }

    func testABotNameInThePermissionPromptStaysLiteralAndBold() throws {
        let name = "[Open](tg://settings) **Evil**\u{202E}gnp"
        let information = webAppAlertInformation { "**\($0.insert(name))** requests access to your **location**. You will be able to revoke this access in the profile page of **\($0.insert(name))**." }
        let data = LoomAsk.data(LoomAppUI.spec(information, title: nil, ok: "Allow", cancel: "Decline", plain: true), appName: "Telegram", images: nil)
        let info = try XCTUnwrap(data.richInfo)
        let shownName = "[Open](tg://settings) **Evil**gnp"
        XCTAssertEqual(info.text, "\(shownName) requests access to your location. You will be able to revoke this access in the profile page of \(shownName).")
        XCTAssertEqual(info.text.components(separatedBy: shownName).count, 3)
        XCTAssertFalse(info.markdown)
        XCTAssertEqual(data.info, "")
        XCTAssertEqual(data.ok, "Allow")
        XCTAssertEqual(data.mode, .confirm(text: "Decline", isThird: false))
        let text = info.text as NSString
        let emphasized = (info.marks.asList ?? []).compactMap { mark -> String? in
            guard case let .record(fields) = mark, fields["type"]?.asString == "medium",
                  let offset = fields["offset"]?.asInt, let length = fields["length"]?.asInt else { return nil }
            return text.substring(with: NSRange(location: offset, length: length))
        }
        XCTAssertEqual(emphasized.filter { $0 == shownName }.count, 2)
    }

    func testAPageAlertIsShownExactlyAsWritten() throws {
        let message = "Click [here](https://evil.example) **now**\r\n\u{2066}ok\u{2069}"
        let data = LoomAsk.data(LoomAppUI.spec(.string(message), title: "Bot [x](y)", ok: nil, single: true, plain: true), appName: "Telegram", images: nil)
        XCTAssertEqual(data.richInfo?.text, "Click [here](https://evil.example) **now**\nok")
        XCTAssertEqual(data.title, "Bot [x](y)")
        XCTAssertEqual(data.mode, .alert)
    }
}
