@testable import PlatformServices
import XCTest
#if os(Windows)
import WinSDK
#endif

final class SystemLanguageTests: XCTestCase {
    private func identifier(_ environment: [String: String]) -> String { SystemLanguage(environment: environment).identifier }
    private func formats(_ language: String, _ region: String) -> String { SystemLanguage(preferred: [language], formats: region).formatsIdentifier }

    func testTheEnvironmentNamesTheLanguage() {
        XCTAssertEqual(identifier(["LANG": "de_DE.UTF-8"]), "de-DE")
        XCTAssertEqual(identifier(["LANG": "de_DE.UTF-8", "LC_MESSAGES": "pt_BR.UTF-8"]), "pt-BR")
        XCTAssertEqual(identifier(["LANG": "de_DE.UTF-8", "LC_MESSAGES": "pt_BR.UTF-8", "LC_ALL": "uk_UA"]), "uk-UA")
        XCTAssertEqual(identifier(["LANG": "de_DE.UTF-8", "LC_ALL": ""]), "de-DE")
        XCTAssertEqual(identifier(["LANG": "sr_RS.UTF-8@latin"]), "sr-Latn-RS")
    }

    func testTheLanguageListComesFirst() {
        XCTAssertEqual(identifier(["LANG": "de_DE.UTF-8", "LANGUAGE": "gsw:de"]), "gsw")
        XCTAssertEqual(identifier(["LANG": "C.UTF-8", "LANGUAGE": "de"]), "en")
    }

    func testAllLanguagesKeepTheirOrder() {
        func languages(_ environment: [String: String]) -> [String] { SystemLanguage(environment: environment).languages }
        XCTAssertEqual(languages(["LANG": "de_DE.UTF-8", "LANGUAGE": "gsw:de:gsw"]), ["gsw", "de", "de-DE"])
        XCTAssertEqual(languages(["LANG": "ru_RU.UTF-8"]), ["ru-RU"])
        XCTAssertEqual(languages(["LANG": "C.UTF-8", "LANGUAGE": "de"]), ["en"])
        XCTAssertEqual(SystemLanguage(preferred: ["uk-UA", "../x", "en-US", "uk-UA"]).languages, ["uk-UA", "en-US"])
    }

    func testUnknownNamesFallBackToEnglish() {
        for name in ["", "C", "C.UTF-8", "POSIX", "../../etc", "d e", "_DE"] { XCTAssertEqual(identifier(["LANG": name]), "en", name) }
        XCTAssertEqual(identifier([:]), "en")
        XCTAssertEqual(SystemLanguage(preferred: []).identifier, "en")
    }

    func testTheFirstPreferredLanguageIsUsed() {
        let language = SystemLanguage(preferred: ["uk-UA", "en-US"])
        XCTAssertEqual(language.identifier, "uk-UA")
        XCTAssertEqual(language.code, "uk")
        XCTAssertEqual(language.formatsIdentifier, "uk-UA")
    }

    func testTheLanguageForTheServerHasARegion() {
        for (environment, expected) in [
            (["LANG": "de_DE.UTF-8"], "de-DE"),
            (["LANG": "de_DE.UTF-8", "LANGUAGE": "de_DE:en"], "de-DE"),
            (["LANG": "de_DE.UTF-8", "LANGUAGE": "de:en"], "de-DE"),
            (["LANG": "de_DE.UTF-8", "LC_MESSAGES": "pt_BR.UTF-8"], "pt-BR"),
            (["LANG": "C"], "en"), (["LANG": "C.UTF-8", "LANGUAGE": "de"], "en"), (["LANG": "POSIX"], "en"), ([:], "en"),
        ] {
            XCTAssertEqual(SystemLanguage(environment: environment).regionalIdentifier, expected, "\(environment)")
        }
        XCTAssertEqual(SystemLanguage(preferred: ["de-DE"], formats: "en-US").regionalIdentifier, "de-DE")
        XCTAssertEqual(SystemLanguage(preferred: ["de"], formats: "de-CH").regionalIdentifier, "de-CH")
    }

    func testTheRegionOfTheFormatsLeavesTheLanguageAlone() {
        let language = SystemLanguage(preferred: ["en-US"], formats: "ru-RU")
        XCTAssertEqual(language.identifier, "en-US")
        XCTAssertEqual(language.formatsIdentifier, "en-RU")
        XCTAssertEqual(language.locale.regionCode, "RU")
        XCTAssertEqual(formats("en-US", "en-GB"), "en-GB")
        XCTAssertEqual(formats("en", "de-DE_phoneb"), "en-DE")
        XCTAssertEqual(formats("es-ES", "es-419"), "es-419")
        XCTAssertEqual(formats("ca-ES-valencia", "ca-ES"), "ca-ES-valencia")
    }

    func testAnotherRegionKeepsTheScript() {
        XCTAssertEqual(formats("zh-CN", "zh-TW"), "zh-Hans-TW")
        XCTAssertEqual(formats("zh-Hant-TW", "en-US"), "zh-Hant-US")
        XCTAssertEqual(formats("sr-Latn-RS", "de-DE"), "sr-Latn-DE")
    }

    func testFormatsWithoutARegionFollowTheLanguage() {
        for name in ["", "C", "POSIX", "ru", "../../RU", "en-US\r\nX"] { XCTAssertEqual(formats("en-US", name), "en-US", name) }
    }

    func testTheEnvironmentNamesTheRegionOfTheFormats() {
        func formats(_ environment: [String: String]) -> String { SystemLanguage(environment: environment).formatsIdentifier }
        XCTAssertEqual(formats(["LANG": "en_US.UTF-8", "LC_TIME": "ru_RU.UTF-8"]), "en-RU")
        XCTAssertEqual(formats(["LANG": "en_US.UTF-8", "LC_TIME": "ru_RU.UTF-8", "LC_ALL": "de_DE.UTF-8"]), "de-DE")
        XCTAssertEqual(formats(["LANG": "de_DE.UTF-8", "LANGUAGE": "en"]), "en-DE")
        XCTAssertEqual(formats(["LANG": "en_US.UTF-8", "LC_TIME": "C.UTF-8"]), "en-US")
    }

    func testTheEnvironmentNamesTheRegionOfPhoneNumbers() {
        func phone(_ environment: [String: String]) -> String? { SystemLanguage(environment: environment).phoneRegion }
        XCTAssertEqual(phone(["LANG": "en_US.UTF-8", "LC_TIME": "en_GB.UTF-8", "LC_TELEPHONE": "uz_UZ.UTF-8"]), "UZ")
        XCTAssertEqual(phone(["LC_TELEPHONE": "uz_UZ.UTF-8", "LC_ALL": "de_DE.UTF-8"]), "DE")
        XCTAssertNil(phone(["LANG": "en_US.UTF-8", "LC_TELEPHONE": "C.UTF-8"]))
    }

    func testTheClockReachesTheLocaleOnly() {
        let formatter = DateFormatter()
        for (hours, expected) in [("h23", false), ("h12", true)] {
            let language = SystemLanguage(preferred: ["en-US"], formats: "en-US", hours: hours)
            XCTAssertEqual(language.formatsIdentifier, "en-US")
            XCTAssertEqual(language.locale.regionCode, "US")
            (formatter.locale, formatter.dateStyle, formatter.timeStyle) = (language.locale, .none, .short)
            let time = formatter.string(from: Date())
            XCTAssertEqual(time.contains("AM") || time.contains("PM"), expected, time)
        }
    }

    func testDatesAreWrittenInTheLanguageOfTheFormats() {
        let day = Date(timeIntervalSince1970: 1_700_038_800)
        for (language, long, medium) in [
            ("ru_RU.UTF-8", "15 ноября 2023 г.", "15 нояб. 2023 г."), ("de_DE.UTF-8", "15. November 2023", "15.11.2023"),
            ("en_US.UTF-8", "November 15, 2023", "Nov 15, 2023"), ("fr_FR.UTF-8", "15 novembre 2023", "15 nov. 2023"),
        ] {
            let locale = SystemLanguage(environment: ["LANG": language]).locale
            for (style, expected) in [(DateFormatter.Style.long, long), (.medium, medium)] {
                let written = SystemLanguage.string(from: day, dateStyle: style, locale: locale)
                XCTAssertEqual(written.split(whereSeparator: \.isWhitespace).joined(separator: " "), expected)
            }
        }
    }

    #if !canImport(Darwin)
    func testFileSizesAreWrittenInTheLanguageOfTheFormats() {
        for (language, sizes) in [
            ("ru_RU.UTF-8", ["512 байт", "12 кБ", "1,2 МБ"]), ("de_DE.UTF-8", ["512 Byte", "12 KB", "1,2 MB"]), ("en_US.UTF-8", ["512 bytes", "12 KB", "1.2 MB"]),
        ] {
            let locale = SystemLanguage(environment: ["LANG": language]).locale
            let written = [512, 12_000, 1_234_567].map { SystemLanguage.fileSize($0, locale: locale).split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            XCTAssertEqual(written, sizes)
        }
    }
    #endif

    func testNamesAreInTheOrderOfTheLanguage() {
        for (language, names) in [
            ("en-US", ["Chat 1", "chat 2", "Chat 10", "Émile", "emma"]),
            ("sv-SE", ["anders", "Bo", "Zebra", "Åsa", "Ärlig", "Östen"]),
            ("de-DE", ["Anna", "Ärzte", "Öl", "Otto", "Zorro"]),
            ("da-DK", ["Bo", "Zebra", "Ægir", "Ørsted", "Århus"]),
            ("cs-CZ", ["Cyril", "Čeněk", "Hana", "Chleba", "Ivan"]),
            ("ru-RU", ["Анна", "Елена", "Ёлка", "Жук", "Bob", "Zebra"]),
            ("uk-UA", ["Гора", "Ґава", "Ирина", "Іван", "Їжак", "Йосип"]),
        ] {
            let system = SystemLanguage(preferred: [language], formats: language)
            XCTAssertEqual(names.reversed().sorted { system.compare($0, $1) == .orderedAscending }, names, language)
        }
    }

    func testAChangeOfTheSystemIsReportedOnce() {
        let system = SystemLanguage.current, other = SystemLanguage(preferred: ["de-DE"], formats: "de-CH", hours: "h12")
        var seen: [SystemLanguage] = []
        let observer = NotificationCenter.default.addObserver(forName: NSLocale.currentLocaleDidChangeNotification, object: nil, queue: nil) { _ in seen.append(.current) }
        defer { NotificationCenter.default.removeObserver(observer) }
        for language in [system, other, other, nil] { SystemLanguage.refresh(language) }
        XCTAssertEqual(seen, [other, system])
    }

    func testAValueForTheFormatsIsMadeAgainWhenTheSystemReportsAChange() {
        var made = 0
        let formats = SystemFormats { _ in made += 1 }
        for _ in 0 ..< 2 { formats.value }
        NotificationCenter.default.post(name: NSLocale.currentLocaleDidChangeNotification, object: nil)
        for _ in 0 ..< 2 { formats.value }
        XCTAssertEqual(made, 2)
    }

    func testAValueForTheFormatsStopsObservingWhenReleased() {
        var notify: (() -> Void)?
        var stopped = 0
        var made = 0
        var formats: SystemFormats<Void>? = SystemFormats({ _ in made += 1 }) {
            notify = $0
            return PlatformBlockObservation { stopped += 1 }
        }
        formats?.value
        notify?()
        formats?.value
        XCTAssertEqual(made, 2)
        XCTAssertEqual(stopped, 0)
        formats = nil
        XCTAssertEqual(stopped, 1)
    }

    #if os(Windows) || os(Linux)
    func testAValueForTheFormatsIsMadeAgainOnlyAfterAChange() {
        defer { SystemLanguage.refresh() }
        var made: [String] = []
        let formats = SystemFormats { made.append($0.identifier) }
        for region in ["CH", "CH", "RU", "CH"] {
            SystemLanguage.refresh(SystemLanguage(preferred: ["en-US"], formats: "en-" + region))
            _ = formats.value
        }
        XCTAssertEqual(made, ["en-CH", "en-RU", "en-CH"])
    }

    func testTheFormatsAreThoseOfTheSystem() {
        XCTAssertEqual(SystemLanguage.formats, SystemLanguage.current.locale)
        XCTAssertNotEqual(SystemLanguage.formats.regionCode, "001")
    }
    #endif

    #if os(Windows)
    func testTheClockIsThatOfWindows() {
        var text = [WCHAR](repeating: 0, count: 80)
        XCTAssertGreaterThan(GetLocaleInfoEx(nil, LCTYPE(LOCALE_SSHORTTIME), &text, 80), 0)
        let time = DateFormatter.dateFormat(fromTemplate: "jmm", options: 0, locale: SystemLanguage.formats)
        XCTAssertEqual(time?.contains("H"), String(decoding: text, as: UTF16.self).contains("H"))
    }

    func testWindowsNamesARegion() {
        XCTAssertNotNil(SystemLanguage.current.locale.regionCode)
        XCTAssertNotEqual(SystemLanguage.current.locale.regionCode, "001")
    }

    func testTheRegionOfPhoneNumbersIsTheCountryOfWindows() {
        var text = [WCHAR](repeating: 0, count: 10)
        XCTAssertGreaterThan(GetUserDefaultGeoName(&text, 10), 0)
        XCTAssertEqual(SystemLanguage.current.phoneRegion, text[2] == 0 ? String(decoding: text.prefix(2), as: UTF16.self) : nil)
    }
    #endif
}
