import LoomCore
import LoomTelegram
import TelegramCore
import TelegramUtils
import XCTest
@testable import SettingsUI

final class BirthdayTextTests: XCTestCase {
    func testTheProfileWritesEveryBirthdayAsTheSharedFormatterDoes() throws {
        #if os(Linux)
        let environment = ProcessInfo.processInfo.environment
        let language = ["LC_ALL", "LC_TIME", "LANG"].lazy.compactMap { environment[$0] }.first { !$0.isEmpty } ?? "C"
        try XCTSkipIf(language.hasPrefix("C") || language == "POSIX", "Without a system language Loom and SystemLanguage fall back to different locales")
        #endif
        let document = try settingsLoomScreen("settings.editAccountInfo").bundledDocument()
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
            let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
            guard case let .record(fields)? = runtime.value(of: "data") else { return XCTFail("no profile") }
            XCTAssertEqual(fields["birthday"]?.text, date.formatted, "\(date.day).\(date.month).\(String(describing: date.year))")
        }
    }
}
