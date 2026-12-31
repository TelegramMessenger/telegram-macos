import InputDataUI
import LoomApp
import LoomTelegram
import PlatformServices
import TelegramCore
import TelegramUtils
import XCTest
@testable import SettingsUI

final class BirthdayTextTests: XCTestCase {
    func testTheProfileWritesEveryBirthdayAsTheSharedFormatterDoes() throws {
        UITestBootstrap.install()
        let source = settingsLoomScreen("settings.editAccountInfo")
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let frame = CGRect(x: 0, y: 0, width: 320, height: 480)
        var dates: [TelegramBirthday] = [TelegramBirthday(day: 29, month: 2, year: 2000), TelegramBirthday(day: 29, month: 2, year: 1900), TelegramBirthday(day: 31, month: 4, year: nil), TelegramBirthday(day: 29, month: 2, year: nil)]
        for month in Int32(1)...12 {
            for (day, year) in [(1, 1900), (28, 1969), (15, 1970), (27, 2004), (9, 2026)] as [(Int32, Int32)] {
                dates.append(TelegramBirthday(day: day, month: month, year: year))
                dates.append(TelegramBirthday(day: day, month: month, year: nil))
            }
        }
        for date in dates {
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource("account.profile") { _, _, update in
                update(["firstName": "Ada", "cachedProfile": ["birthday": ["day": .int(Int(date.day)), "month": .int(Int(date.month)), "year": date.year.map { .int(Int($0)) } ?? .null]]])
                return {}
            }
            libraries.implementSource("app.locale") { _, _, update in
                update(["language": "en", "region": .string(SystemLanguage.formats.regionCode ?? "")])
                return {}
            }
            let screen = try XCTUnwrap(LoomEmbeddedScreen(source, environment: environment, account: nil, frame: frame, libraries: libraries, automaticallyUpdatesAppearance: false, prefetchImages: false))
            screen.platformView.updateNow()
            guard case let .record(fields)? = screen.slotValue("data") else { return XCTFail("no profile") }
            XCTAssertEqual(fields["birthday"]?.text, date.formatted, "\(date.day).\(date.month).\(String(describing: date.year))")
        }
    }
}
