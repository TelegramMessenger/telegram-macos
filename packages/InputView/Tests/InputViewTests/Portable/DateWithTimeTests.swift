import Foundation
import XCTest
@testable import InputView
#if canImport(ChatInputText)
@testable import ChatInputText
#endif

final class DateWithTimeTests: XCTestCase {
    private let reference = DateWithTimeTests.date("2026-12-23 12:00")

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()

    private static func date(_ text: String) -> Date { formatter.date(from: text)! }

    private static let words = try! DateWords(language: "ru", days: ["today": 0, "tomorrow": 1, "day after tomorrow": 2, "yesterday": -1, "сегодня": 0, "завтра": 1, "послезавтра": 2, "вчера": -1, "позавчера": -2], evenings: ["tonight": 0], hours: ["часов", "часа", "час", "ч"])

    private func found(_ text: String, at reference: Date? = nil, words: DateWords = DateWithTimeTests.words) -> [String] {
        extractDates(from: text, referenceDate: reference ?? self.reference, words: words).map { (text as NSString).substring(with: NSRange($0.range)) + " = " + Self.formatter.string(from: $0.date) }
    }

    private func check(_ cases: [(String, String)], words: DateWords = DateWithTimeTests.words, line: UInt = #line) {
        for (text, date) in cases { XCTAssertEqual(found(text, words: words), ["\(text) = \(date)"], text, line: line) }
    }

    func testDaysAndMonthsInWords() {
        check([
            ("25 December at 18:30", "2026-12-25 18:30"), ("December 25, 2027 at 6:30 pm", "2027-12-25 18:30"), ("Dec 25th, 18:30", "2026-12-25 18:30"),
            ("25th of December 18:30", "2026-12-25 18:30"), ("25 декабря в 18:30", "2026-12-25 18:30"), ("25 декабря 2027 года в 18:30", "2027-12-25 18:30"),
            ("25 дек. 2027 г., в 18:30", "2027-12-25 18:30"), ("5 мая в 9 утра", "2027-05-05 09:00"), ("5 SEPT 2027 9:05", "2027-09-05 09:05"), ("31 Декабря в 23.59", "2026-12-31 23:59"),
        ])
    }

    func testDaysAndMonthsInNumbers() {
        check([
            ("25.12.2026 18:30", "2026-12-25 18:30"), ("25.12.26 в 18:30", "2026-12-25 18:30"), ("2026-12-25 18:30", "2026-12-25 18:30"), ("25.12 в 18:30", "2026-12-25 18:30"),
            ("12/25/2026 6:30 PM", "2026-12-25 18:30"), ("25/12/2026 18:30", "2026-12-25 18:30"), ("05/05/2027 at 10:00", "2027-05-05 10:00"),
        ])
        XCTAssertEqual(found("план:\n25.12 в 18:30"), ["25.12 в 18:30 = 2026-12-25 18:30"])
    }

    func testRelativeDays() {
        check([
            ("today at 18:30", "2026-12-23 18:30"), ("tomorrow at 9:00", "2026-12-24 09:00"), ("day after tomorrow at 9:00", "2026-12-25 09:00"), ("yesterday at 9:00", "2026-12-22 09:00"),
            ("tonight at 9", "2026-12-23 21:00"), ("tonight at 9:30 pm", "2026-12-23 21:30"), ("tomorrow morning at 9", "2026-12-24 09:00"), ("tomorrow night at 10", "2026-12-24 22:00"),
            ("сегодня в 18:30", "2026-12-23 18:30"), ("завтра в 18:30", "2026-12-24 18:30"), ("послезавтра в 9:00", "2026-12-25 09:00"), ("вчера в 9:00", "2026-12-22 09:00"),
            ("позавчера в 9:00", "2026-12-21 09:00"), ("завтра вечером в 7", "2026-12-24 19:00"), ("Завтра днём в 2", "2026-12-24 14:00"),
        ])
    }

    func testWeekdaysMeanTheNextOne() {
        check([
            ("Friday at 18:30", "2026-12-25 18:30"), ("пятницу в 18:30", "2026-12-25 18:30"), ("Tuesday, 18:30", "2026-12-29 18:30"), ("воскресенье в 10:00", "2026-12-27 10:00"),
            ("Wednesday at 11:00", "2026-12-30 11:00"), ("Wednesday at 12:01", "2026-12-23 12:01"), ("Friday evening at 7", "2026-12-25 19:00"),
        ])
    }

    func testAWeekdayMustFitItsDate() {
        check([("Friday, 25 December at 18:30", "2026-12-25 18:30"), ("пятницу, 25 декабря, в 18:30", "2026-12-25 18:30")])
        XCTAssertEqual(found("Monday, 25 December at 18:30"), [])
    }

    func testHoursWithAPartOfTheDay() {
        check([
            ("tomorrow at 9 am", "2026-12-24 09:00"), ("tomorrow 9pm", "2026-12-24 21:00"), ("tomorrow at 9 p.m.", "2026-12-24 21:00"), ("tomorrow at 12 am", "2026-12-24 00:00"),
            ("tomorrow at 12:15 pm", "2026-12-24 12:15"), ("tomorrow at 9:00 in the evening", "2026-12-24 21:00"), ("tomorrow at 3 in the afternoon", "2026-12-24 15:00"),
            ("завтра в 9 утра", "2026-12-24 09:00"), ("завтра в 2 дня", "2026-12-24 14:00"), ("завтра в 7 часов вечера", "2026-12-24 19:00"), ("завтра в 3 ночи", "2026-12-24 03:00"),
            ("завтра в 7:30 вечера", "2026-12-24 19:30"), ("завтра в 18 часов", "2026-12-24 18:00"), ("завтра в 18", "2026-12-24 18:00"), ("завтра в 12 дня", "2026-12-24 12:00"),
        ])
    }

    func testTimeBeforeTheDay() {
        check([
            ("18:30 on 25 December", "2026-12-25 18:30"), ("9pm tomorrow", "2026-12-24 21:00"), ("18:30, 25 декабря", "2026-12-25 18:30"),
            ("18:30 в пятницу", "2026-12-25 18:30"), ("9:30 am on Friday", "2026-12-25 09:30"),
        ])
    }

    func testOnlyTheDateIsMarked() {
        XCTAssertEqual(found("👋 Встречаемся в пятницу в 18:30, не опаздывай!"), ["пятницу в 18:30 = 2026-12-25 18:30"])
        XCTAssertEqual(found("Call me (tomorrow at 9:00)."), ["tomorrow at 9:00 = 2026-12-24 09:00"])
        XCTAssertEqual(found("25 December 18:30\n26 December 19:00"), ["25 December 18:30 = 2026-12-25 18:30", "26 December 19:00 = 2026-12-26 19:00"])
        XCTAssertEqual(found("Завтра в 18.30 встречаемся"), ["Завтра в 18.30 = 2026-12-24 18:30"])
        XCTAssertEqual(found("18:30 25 December 19:00"), ["18:30 25 December = 2026-12-25 18:30"])
        XCTAssertEqual(found("in 5 minutes or tomorrow at 9:00").count, 2)
    }

    func testAMissingYearIsTheClosestOne() {
        XCTAssertEqual(found("5 January at 10:00"), ["5 January at 10:00 = 2027-01-05 10:00"])
        XCTAssertEqual(found("20 December at 10:00"), ["20 December at 10:00 = 2026-12-20 10:00"])
        XCTAssertEqual(found("30 December at 10:00", at: Self.date("2027-01-05 12:00")), ["30 December at 10:00 = 2026-12-30 10:00"])
        XCTAssertEqual(found("29 February at 10:00", at: Self.date("2028-01-05 12:00")), ["29 February at 10:00 = 2028-02-29 10:00"])
    }

    func testImpossibleDatesAreLeftAlone() {
        for text in ["31 April at 10:00", "0 May at 10:00", "29.02.2027 10:00", "25.13.2026 10:00", "tomorrow at 24:00", "tomorrow at 9:60", "tomorrow at 13 pm", "tomorrow at 18:30 am", "29 February at 10:00", "завтра в 25"] {
            XCTAssertEqual(found(text), [], text)
        }
    }

    func testUnclearTextIsLeftAlone() {
        for text in [
            "18:30", "score 2:1 tomorrow", "25 December", "tomorrow", "tomorrow at 9", "завтра в 9", "завтра в 9 классе", "tomorrow at 14 Main Street", "сегодня в 12 ночи",
            "03/04/2027 at 10:00", "version 10.12 at 18:30", "курс 25.12 в 18:30", "1.25.12.2026 18:30", "next Friday at 18:30", "every Friday at 18:30", "в прошлую пятницу в 18:30", "каждую пятницу в 18:30",
            "we sat at 9:30", "tomorrow at 9.50", "завтра в 10.50 раз", "10-25 December at 18:30", "tomorrow 18:30-20:00", "tomorrow at 9 pm - 11 pm", "18:30 - 20:00 tomorrow", "from 18:30 to 20:00 tomorrow",
            "tomorrow at 18:30:15", "tomorrow morning at 9 pm", "tomorrow\nat 18:30", "ID25.12.2026 18:30", "+7 25.12.26.18:30", "завтра 2 часть", "послепослезавтра в 9:00",
        ] {
            XCTAssertEqual(found(text), [], text)
        }
    }

    func testTimesInOtherTimeZonesAreLeftAlone() {
        for text in ["tomorrow at 18:30 UTC", "tomorrow at 6:30 pm EST", "tomorrow at 18:30 (GMT+3)", "tomorrow at 18:30 +0300", "tomorrow at 18:30 London time", "завтра в 18:30 МСК", "завтра в 18:30 по Москве", "завтра в 18:30 по московскому времени", "18:30 tomorrow PT"] {
            XCTAssertEqual(found(text), [], text)
        }
        XCTAssertEqual(found("tomorrow at 18:30 at the station").count, 1)
        XCTAssertEqual(found("завтра в 18:30 по адресу Ленина 5").count, 1)
    }

    func testAnotherLanguageNeedsOnlyItsRelativeDays() throws {
        let words = try DateWords(language: "de", days: ["heute": 0, "morgen": 1, "übermorgen": 2], evenings: [:], hours: ["uhr"])
        check([("25. Dezember um 18:30", "2026-12-25 18:30"), ("Freitag um 18:30", "2026-12-25 18:30"), ("3. März 2027, 9:15", "2027-03-03 09:15"), ("übermorgen um 9:00", "2026-12-25 09:00"), ("morgen um 7 Uhr abends", "2026-12-24 19:00"), ("18:30 Dienstag", "2026-12-29 18:30")], words: words)
        XCTAssertEqual(found("Wir sehen uns am Freitag um 18:30, nicht nächsten Freitag um 18:30.", words: words), ["Freitag um 18:30 = 2026-12-25 18:30"])
    }

    private static let de = try! DateWords(language: "de")
    private static let fr = try! DateWords(language: "fr")
    private static let es = try! DateWords(language: "es")
    private static let uk = try! DateWords(language: "uk")

    func testGerman() {
        check([
            ("25. Dezember um 18:30", "2026-12-25 18:30"), ("Freitag, den 25. Dezember 2026, um 18:30 Uhr", "2026-12-25 18:30"), ("3. März 2027 um 9 Uhr", "2027-03-03 09:00"),
            ("heute um 18 Uhr", "2026-12-23 18:00"), ("Morgen um 18 Uhr 30", "2026-12-24 18:30"), ("übermorgen um 9:00", "2026-12-25 09:00"), ("gestern um 9:00", "2026-12-22 09:00"),
            ("vorgestern um 9:00", "2026-12-21 09:00"), ("heute Abend um 8", "2026-12-23 20:00"),
            ("Freitag Morgen um 9:30", "2026-12-25 09:30"), ("morgen um 9 Uhr abends", "2026-12-24 21:00"), ("morgen um 3 Uhr nachts", "2026-12-24 03:00"), ("morgen Nachmittag um 3", "2026-12-24 15:00"),
            ("9:30 am Freitag", "2026-12-25 09:30"), ("18:30 am Freitag", "2026-12-25 18:30"), ("18:30 am 25. Dezember", "2026-12-25 18:30"), ("18 Uhr am 25. Dezember", "2026-12-25 18:00"), ("5. Okt. 2027 um 9:05", "2027-10-05 09:05"),
        ], words: Self.de)
        XCTAssertEqual(found("Morgen um 18:30 ist Treffen", words: Self.de), ["Morgen um 18:30 = 2026-12-24 18:30"])
        XCTAssertEqual(found("Morgen um 18 Uhr 30 Leute", words: Self.de), [])
    }

    func testFrench() {
        check([
            ("25 décembre à 18h30", "2026-12-25 18:30"), ("vendredi 25 décembre 2026 à 18 h 30", "2026-12-25 18:30"), ("1er janvier à 9h", "2027-01-01 09:00"), ("5 août 2027 à 9:05", "2027-08-05 09:05"),
            ("aujourd'hui à 18h", "2026-12-23 18:00"), ("Aujourd’hui à 18:30", "2026-12-23 18:30"), ("demain 18h30", "2026-12-24 18:30"), ("après-demain à 9h", "2026-12-25 09:00"),
            ("hier à 9h", "2026-12-22 09:00"), ("avant-hier à 9h15", "2026-12-21 09:15"), ("demain matin à 9h", "2026-12-24 09:00"), ("demain après-midi à 3h", "2026-12-24 15:00"),
            ("demain à 8h du soir", "2026-12-24 20:00"), ("demain à 9h30 du matin", "2026-12-24 09:30"), ("demain à 3h de l’après-midi", "2026-12-24 15:00"), ("dimanche à 10h", "2026-12-27 10:00"), ("18h30 le 25 décembre", "2026-12-25 18:30"),
        ], words: Self.fr)
        XCTAssertEqual(found("Demain à 18h30 et après", words: Self.fr), ["Demain à 18h30 = 2026-12-24 18:30"])
        XCTAssertEqual(found("demain à 18h est parfait", words: Self.fr), ["demain à 18h = 2026-12-24 18:00"])
        XCTAssertEqual(found("le vendredi 25 décembre à 18h30", words: Self.fr), ["vendredi 25 décembre à 18h30 = 2026-12-25 18:30"])
    }

    func testSpanish() {
        check([
            ("25 de diciembre a las 18:30", "2026-12-25 18:30"), ("viernes, 25 de diciembre de 2026, a las 18:30 horas", "2026-12-25 18:30"), ("5 de mayo del 2027 a las 9:05", "2027-05-05 09:05"),
            ("hoy a las 18:30", "2026-12-23 18:30"), ("mañana a las 9:00", "2026-12-24 09:00"), ("pasado mañana a las 9:00", "2026-12-25 09:00"), ("ayer a las 9:00", "2026-12-22 09:00"), ("anteayer a las 9:00", "2026-12-21 09:00"),
            ("mañana por la mañana a las 9", "2026-12-24 09:00"), ("mañana por la tarde a las 7", "2026-12-24 19:00"), ("mañana por la noche a las 10", "2026-12-24 22:00"),
            ("mañana a las 8:30 de la tarde", "2026-12-24 20:30"), ("mañana a la 1 de la tarde", "2026-12-24 13:00"), ("mañana a las 9 de la noche", "2026-12-24 21:00"), ("mañana a las 3 de la madrugada", "2026-12-24 03:00"),
            ("mañana a las 12 de la tarde", "2026-12-24 12:00"), ("Miércoles a las 11:00", "2026-12-30 11:00"), ("sabado a las 18:30", "2026-12-26 18:30"), ("18:30 el viernes", "2026-12-25 18:30"),
        ], words: Self.es)
    }

    func testUkrainian() {
        check([
            ("25 грудня о 18:30", "2026-12-25 18:30"), ("п'ятницю, 25 грудня 2026 року, о 18:30", "2026-12-25 18:30"), ("П’ятницю об 11:00", "2026-12-25 11:00"), ("5 травня 2027 р. о 9:05", "2027-05-05 09:05"),
            ("сьогодні о 18:30", "2026-12-23 18:30"), ("завтра о 18 годині", "2026-12-24 18:00"), ("післязавтра о 9:00", "2026-12-25 09:00"), ("позавчора о 9:00", "2026-12-21 09:00"),
            ("завтра о 7 вечора", "2026-12-24 19:00"), ("завтра о 9 ранку", "2026-12-24 09:00"),
            ("завтра о 3 ночі", "2026-12-24 03:00"), ("середу о 11:00", "2026-12-30 11:00"), ("18:30 у суботу", "2026-12-26 18:30"),
        ], words: Self.uk)
    }

    func testItalianAndPolish() throws {
        check([("domani alle 18:30", "2026-12-24 18:30"), ("dopodomani alle 9:00", "2026-12-25 09:00"), ("ieri alle 9:00", "2026-12-22 09:00"), ("venerdì alle 18:30", "2026-12-25 18:30"), ("venerdi alle 18:30", "2026-12-25 18:30"), ("25 dicembre alle 18:30", "2026-12-25 18:30"), ("domani alle 3 del pomeriggio", "2026-12-24 15:00")], words: try DateWords(language: "it"))
        check([("jutro o 18:30", "2026-12-24 18:30"), ("wczoraj o 9:00", "2026-12-22 09:00"), ("pojutrze o 9:00", "2026-12-25 09:00"), ("25 grudnia o 18:30", "2026-12-25 18:30"), ("piątek o 18:30", "2026-12-25 18:30")], words: try DateWords(language: "pl"))
    }

    func testTheOwnDateFormatOfALanguage() throws {
        for (language, cases, others) in [
            ("vi", [("24 tháng 12 lúc 21:00", "2026-12-24 21:00"), ("5 tháng 3, 2028 lúc 9:05", "2028-03-05 09:05"), ("5 tháng 3 năm 2028 lúc 9:05", "2028-03-05 09:05"), ("24 tháng 12 18:30", "2026-12-24 18:30"), ("30 thg 12 lúc 18:30", "2026-12-30 18:30"), ("5 thg 3, 2028 9:05", "2028-03-05 09:05"), ("18:30 ngày 30 thg 12", "2026-12-30 18:30"), ("18:30 ngày 30 tháng 12, 2026", "2026-12-30 18:30"), ("18:30 thứ tư ngày 30 tháng 12", "2026-12-30 18:30")], ["31 thg 2 lúc 9:00", "thg 12 lúc 21:00", "tháng 12 lúc 21:00", "tháng 3, 2028 lúc 9:00", "31 tháng 2 lúc 9:00", "24 tháng 13 lúc 9:00"]),
            ("ko", [("12월 25일 18:30", "2026-12-25 18:30"), ("2028년 3월 5일 9:05", "2028-03-05 09:05"), ("12월 25일 오후 6:30", "2026-12-25 18:30")], ["12월 18:30", "13월 25일 18:30", "2월 30일 18:30"]),
            ("ja", [("12月25日 18:30", "2026-12-25 18:30"), ("2028年3月5日 9:05", "2028-03-05 09:05"), ("18:30 12月25日", "2026-12-25 18:30")], ["12月 18:30", "13月25日 18:30", "2月30日 18:30", "112月25日 18:30", "明日 18:30 JSTに"]),
            ("zh-hans", [("12月25日 18:30", "2026-12-25 18:30"), ("2028年3月5日 9:05", "2028-03-05 09:05")], ["12月 18:30", "2月30日 18:30"]),
            ("zh-hant", [("12月25日 18:30", "2026-12-25 18:30"), ("2028年3月5日 9:05", "2028-03-05 09:05")], ["12月 18:30", "2月30日 18:30"]),
            ("uz", [("25-dekabr soat 18:30", "2026-12-25 18:30"), ("5-mart, 2028 soat 9:05", "2028-03-05 09:05")], ["31-aprel soat 9:00"]),
            ("he", [("25 בדצמבר בשעה 18:30", "2026-12-25 18:30"), ("5 במרץ 2028 בשעה 9:05", "2028-03-05 09:05")], ["31 באפריל בשעה 9:00"]),
            ("hu", [("december 25. 18:30", "2026-12-25 18:30"), ("2028. március 5. 9:05", "2028-03-05 09:05")], ["április 31. 9:00"]),
            ("kk", [("25 желтоқсан 18:30", "2026-12-25 18:30"), ("2028 ж. 5 наурыз 9:05", "2028-03-05 09:05")], ["31 сәуір 9:00"]),
            ("lv", [("25. decembris 18:30", "2026-12-25 18:30"), ("2028. gada 5. marts 9:05", "2028-03-05 09:05")], ["31. aprīlis 9:00"]),
            ("cs", [("27. 12. 2026 v 18:30", "2026-12-27 18:30"), ("18:30 27. 12. 2026", "2026-12-27 18:30")], ["27. 12. v 18:30", "31. 2. 2027 v 18:30"]),
            ("sk", [("27. 12. 2026 o 18:30", "2026-12-27 18:30")], []),
            ("mn", [("12-р сарын 27 18:30", "2026-12-27 18:30"), ("2028 оны 3-р сарын 5 9:05", "2028-03-05 09:05")], ["2-р сарын 31 9:00"]),
            ("lt", [("gruodžio 25 d. 18:30", "2026-12-25 18:30"), ("2028 m. kovo 5 d. 9:05", "2028-03-05 09:05")], ["balandžio 31 d. 9:00", "12-27 18:30"]),
        ] {
            let words = try DateWords(language: language)
            check(cases, words: words)
            for text in others { XCTAssertEqual(extractDatesWithTime(from: text, referenceDate: reference, words: words).map(\.range), [], text) }
        }
    }

    func testTheWordBeforeTheTimeComesFromTheSystem() throws {
        let words = try DateWords(language: "id")
        check([("25 Desember pukul 18:30", "2026-12-25 18:30"), ("5 Maret 2028 pukul 09:05", "2028-03-05 09:05"), ("besok pukul 18.30", "2026-12-24 18:30"), ("besok pukul 9 pagi", "2026-12-24 09:00"), ("Jumat pukul 18:30", "2026-12-25 18:30")], words: words)
        for text in ["besok pukul 9", "besok pukul 9.50", "besok sekitar 18:30"] { XCTAssertEqual(found(text, words: words), [], text) }
    }

    func testAWordForYesterdayAndTomorrowIsLeftAlone() throws {
        let words = try DateWords(language: "hi")
        for text in ["कल 18:30 बजे", "परसों 18:30"] { XCTAssertEqual(found(text, words: words), [], text) }
        check([("आज 18:30", "2026-12-23 18:30"), ("25 दिसंबर 18:30", "2026-12-25 18:30")], words: words)
        XCTAssertEqual(found("pasado mañana a las 9:00", words: Self.es), ["pasado mañana a las 9:00 = 2026-12-25 09:00"])
    }

    func testTheHalfOfTheDayBeforeTheTime() throws {
        check([("25 December PM 6:30", "2026-12-25 18:30"), ("25 December, PM 6:30", "2026-12-25 18:30"), ("tomorrow am 9:30", "2026-12-24 09:30"), ("Tomorrow PM sync 10:30", "2026-12-24 10:30")])
        check([("tomorrow pm at 6:30", "2026-12-24 18:30")], words: try DateWords(language: "en"))
        check([("holnap du. 6:30", "2026-12-24 18:30"), ("holnap de. 12:30", "2026-12-24 00:30")], words: try DateWords(language: "hu"))
        check([("yarın ÖS 6:30", "2026-12-24 18:30"), ("yarın ÖÖ 12:30", "2026-12-24 00:30")], words: try DateWords(language: "tr"))
    }

    func testAMIsAlsoAWord() throws {
        for text in ["Tomorrow I am free at 12:30", "Friday I am busy at 12:30"] { XCTAssertEqual(found(text), [], text) }
        for (language, cases, others) in [
            ("de", [("Morgen am Bus 12:30", "2026-12-24 12:30"), ("Morgen am See 18:30", "2026-12-24 18:30"), ("12:30 am Freitag", "2026-12-25 12:30")], ["Treffen morgen 12:30 am Hauptbahnhof", "Morgen um 12 am See"]),
            ("ro", [("mâine am la 12:30", "2026-12-24 12:30"), ("vineri am la 14:00", "2026-12-25 14:00"), ("mâine 12:30 am", "2026-12-24 00:30"), ("12:30 am vineri", "2026-12-25 00:30")], ["mâine 12:30 am dentist"]),
            ("cy", [("25 Rhagfyr am 18:30", "2026-12-25 18:30")], ["yfory 12:30 am ginio"]),
            ("hu", [("holnap de csak 12:30", "2026-12-24 12:30"), ("holnap de 12:30", "2026-12-24 12:30"), ("holnap 12:30 de.", "2026-12-24 00:30")], ["holnap 12:30 de nem biztos"]),
        ] {
            let words = try DateWords(language: language)
            check(cases, words: words)
            for text in others { XCTAssertEqual(found(text, words: words), [], text) }
        }
    }

    func testAYearBeforeTheDateIsNotDropped() throws {
        for (language, texts) in [
            ("uz", ["2027-yil 25-dekabr 18:30"]), ("ja", ["2028年 3月5日 9:05", "2028年(令和10年)3月5日 9:05", "去年 12月25日 18:30"]), ("zh-hans", ["2028年 3月5日 9:05", "去年 12月25日 18:30"]),
            ("hu", ["2028 március 5. 9:05", "2028-ban március 5. 9:05"]), ("ko", ["2028년도 3월 5일 9:05", "작년 12월 25일 18:30"]),
        ] {
            let words = try DateWords(language: language)
            for text in texts { XCTAssertEqual(extractDatesWithTime(from: text, referenceDate: reference, words: words).map(\.range), [], text) }
        }
        XCTAssertEqual(found("december 25. Ma 18:30", words: try DateWords(language: "hu")), ["Ma 18:30 = 2026-12-23 18:30"])
    }

    func testANumberAfterTheHourCouldBeTheMinutes() throws {
        for (language, cases, others) in [
            ("fr", [("demain à 18 h 30", "2026-12-24 18:30"), ("demain à 18h30", "2026-12-24 18:30")], ["demain à 18 h 30 au café", "demain à 18 h 30 min", "demain à 18 h 30 personnes viennent"]),
            ("ko", [("내일 오후 6시", "2026-12-24 18:00")], ["내일 오후 6시 30분", "내일 오후 6시 30분에 만나요", "내일 18시 30명"]),
            ("ja", [("明日 18時", "2026-12-24 18:00")], ["明日 18時30分", "明日 18時 30分"]),
            ("vi", [("ngày mai lúc 18 giờ 30", "2026-12-24 18:30")], ["ngày mai lúc 18 giờ 30 phút"]),
            ("pt", [("amanhã às 18 horas", "2026-12-24 18:00")], ["amanhã às 18 horas e 30 minutos"]),
            ("de", [("18 Uhr 25. Dezember", "2026-12-25 18:00")], ["morgen um 18 Uhr 5 im Café"]),
        ] {
            let words = try DateWords(language: language)
            check(cases, words: words)
            for text in others { XCTAssertEqual(extractDatesWithTime(from: text, referenceDate: reference, words: words).map(\.range), [], text) }
        }
    }

    func testAnHourOfTheDayIsNotADuration() throws {
        XCTAssertEqual(found("Завтра в 18 часов в 5 кабинете", words: try DateWords(language: "ru")), ["Завтра в 18 часов = 2026-12-24 18:00"])
        let french = try DateWords(language: "fr")
        XCTAssertEqual(found("Vendredi à 18 h à 5 euros", words: french), ["Vendredi à 18 h = 2026-12-25 18:00"])
        for text in ["Demain à 20 h 30 au cinéma", "Demain à 18h 2 places pour le concert", "Demain à 18 h 30 min"] { XCTAssertEqual(found(text, words: french), [], text) }
        XCTAssertEqual(found("Demain, départ dans 5 heures", words: french), ["dans 5 heures = 2026-12-23 17:00"])
        XCTAssertEqual(found("12월 25일 오후 6시 30분에 만나요", words: try DateWords(language: "ko")), [])
        let english = try DateWords(language: "en")
        for text in ["in 5 hours", "Today I leave in 5 hours 2 friends come"] { XCTAssertEqual(found(text, words: english), ["in 5 hours = 2026-12-23 17:00"], text) }
    }

    func testShortHourWordsAfterTheWordBeforeATime() throws {
        for (language, cases, durations, others) in [
            ("pt", [("amanhã às 18h", "2026-12-24 18:00"), ("25 de dezembro às 18 h", "2026-12-25 18:00"), ("amanhã às 18h30", "2026-12-24 18:30")], ["amanhã em 18h": "em 18h", "em 18h": "em 18h", "amanhã 18h de trabalho": "18h", "às 18h": "18h", "Encontro às 18h. Amanhã não posso.": "18h", "encontro às 18h. amanhã não posso": "18h"], ["amanhã às 9h", "amanhã às 18h 30 no bar", "às 6h de amanhã", "Amanhã às 18h em Lisboa", "Às 18h amanhã em Lisboa"]),
            ("ru", [("завтра в 18 ч", "2026-12-24 18:00"), ("завтра в 6 ч вечера", "2026-12-24 18:00"), ("завтра в 18 ч 30", "2026-12-24 18:30"), ("18 ч завтра", "2026-12-24 18:00")], ["завтра через 18 ч": "через 18 ч", "завтра 18 ч работы": "18 ч", "встреча в 18 ч, завтра выходной": "18 ч"], ["завтра в 6 ч", "завтра в 6 часов", "завтра в 2 ч езды от Москвы", "завтра в 18 ч 30 мин", "завтра в 18 ч. МСК"]),
            ("en", [("tomorrow at 18h", "2026-12-24 18:00")], ["tomorrow in 18h": "in 18h", "tomorrow 8h of work": "8h"], ["tomorrow at 6h", "tomorrow at 24h"]),
            ("es", [], ["mañana a 18 h del centro": "18 h"], []),
            ("pl", [("jutro o 18 godz.", "2026-12-24 18:00")], ["Jutro o 18 g mniej cukru": "18 g"], []),
            ("it", [("domani alle 18h", "2026-12-24 18:00")], ["domani tra 18h": "tra 18h"], []),
        ] as [(String, [(String, String)], [String: String], [String])] {
            let words = try DateWords(language: language)
            for (text, date) in cases { XCTAssertEqual(found(text.hasPrefix("18") ? "в " + text : text, words: words), ["\(text) = \(date)"], text) }
            for (text, duration) in durations {
                let results = extractDates(from: text, referenceDate: reference, words: words)
                XCTAssertEqual(results.map { (text as NSString).substring(with: NSRange($0.range)) }, [duration], text)
                XCTAssertTrue(results.allSatisfy { if case .relative = $0.format { true } else { false } }, text)
            }
            for text in others { XCTAssertEqual(found(text, words: words), [], text) }
        }
        for (language, text, dates) in [
            ("pt", "Jogo às 18h hoje e às 20h amanhã", ["18h hoje = 2026-12-23 18:00", "20h amanhã = 2026-12-24 20:00"]),
            ("ru", "Сегодня в 18 ч завтра в 20 ч", ["Сегодня в 18 ч = 2026-12-23 18:00", "завтра в 20 ч = 2026-12-24 20:00"]),
            ("cs", "ve čtvrtek v 18 h 24. 12. 2026", ["18 h 24. 12. 2026 = 2026-12-24 18:00"]),
            ("de", "Donnerstag um 18 Uhr 24. Dezember", ["18 Uhr 24. Dezember = 2026-12-24 18:00"]),
        ] { XCTAssertEqual(found(text, words: try DateWords(language: language)), dates, text) }
        XCTAssertEqual(found("Завтра в 18 ч. Приходите все", words: try DateWords(language: "ru")), ["Завтра в 18 ч = 2026-12-24 18:00"])
    }

    func testCapitalLettersAfterTheTime() throws {
        XCTAssertEqual(found("明日 18:30 JR新宿駅", words: try DateWords(language: "ja")), ["明日 18:30 = 2026-12-24 18:30"])
        XCTAssertEqual(found("내일 18:30 CGV에서", words: try DateWords(language: "ko")), ["내일 18:30 = 2026-12-24 18:30"])
    }

    func testWordsWithAnotherMeaningAreLeftAlone() {
        let texts = [
            (Self.de, ["Guten Morgen, 9:30 passt", "am Morgen um 9:30", "heute Morgen um 9 abends", "nächsten Freitag um 18:30", "jeden Freitag um 18 Uhr", "hier um 18:30", "hier 18 Uhr", "morgen um 9", "heute 3h Sport", "morgen um 24 Uhr", "31. April um 10:00", "morgen um 18:30 MEZ"]),
            (Self.fr, ["chaque vendredi à 18h", "vendredi prochain à 18h", "aujourd'hui 3h de sport", "aujourd’hui 3h de sport", "de 9h à 18h demain", "demain 18h-20h", "demain à 9", "demain à 18h30 heure de Paris"]),
            (Self.es, ["por la mañana a las 9:30", "esta mañana a las 9:30", "cada viernes a las 18:30", "de 9:00 a 18:30 mañana", "de 9:00 a las 18:30 mañana", "de 9:00 a las 18:30 el viernes", "mañana a las 9", "mañana a las 18:30 hora de Madrid"]),
            (Self.uk, ["наступну п'ятницю о 18:30", "кожну суботу о 18:30", "завтра о 9", "завтра о 18 книгах", "завтра о 18:30 за Києвом", "завтра о 18:30 за київським часом"]),
        ]
        for (words, texts) in texts {
            for text in texts { XCTAssertEqual(extractDatesWithTime(from: text, referenceDate: reference, words: words).map(\.range), [], text) }
        }
    }

    func testEnglishAndRussianWorkInTheCommonWords() throws {
        for (language, text) in [("ru", "завтра в 18:30"), ("de", "tomorrow at 18:30"), ("fr", "tomorrow at 6:30 pm"), ("es", "24 December at 18:30"), ("uk", "Thursday at 6:30 pm"), ("it", "tomorrow at 18:30")] {
            XCTAssertEqual(found(text, words: try DateWords(language: language)), ["\(text) = 2026-12-24 18:30"], language)
        }
        XCTAssertEqual(found("tomorrow at 9 am 25 people", words: Self.fr), ["tomorrow at 9 am = 2026-12-24 09:00"])
    }

    func testTheSystemDecidesWhetherTheMonthComesFirst() throws {
        let american = try DateWords(language: "en", formats: Locale(identifier: "en_US")), british = try DateWords(language: "en", formats: Locale(identifier: "en_GB"))
        check([
            ("03/04/2027 at 10:00", "2027-03-04 10:00"), ("3/4/27, 6:30 PM", "2027-03-04 18:30"), ("3-4-2027 10:00", "2027-03-04 10:00"), ("3/4 at 10:00", "2027-03-04 10:00"),
            ("12/27/26, 6:30 PM", "2026-12-27 18:30"), ("27/12/2026 18:30", "2026-12-27 18:30"), ("2027/3/4 10:00", "2027-03-04 10:00"), ("6:30 PM on 12/27", "2026-12-27 18:30"),
        ], words: american)
        check([
            ("03/04/2027 at 10:00", "2027-04-03 10:00"), ("3/4/27, 6:30 PM", "2027-04-03 18:30"), ("3-4-2027 10:00", "2027-04-03 10:00"), ("3/4 at 10:00", "2027-04-03 10:00"),
            ("12/27/2026 18:30", "2026-12-27 18:30"), ("27/12 at 18:30", "2026-12-27 18:30"), ("2027/3/4 10:00", "2027-03-04 10:00"),
        ], words: british)
        for text in ["24/7 at 18:30", "13/13/2026 18:30", "1/2/3/4 18:30", "2/30/2027 10:00", "3/4"] { XCTAssertEqual(found(text, words: american), [], text) }
        for text in ["3/4 at 10:00", "3/4/27 10:00", "3-4-2027 10:00"] { XCTAssertEqual(found(text), [], text) }
    }

    func testATimeWithoutASpaceAfterTheDate() throws {
        for language in ["ja", "zh"] {
            check([("2026年12月27日18:30", "2026-12-27 18:30"), ("12月27日18:30", "2026-12-27 18:30"), ("2026年12月27日 18:30", "2026-12-27 18:30")], words: try DateWords(language: language))
        }
        XCTAssertEqual(found("27 December18:30"), [])
    }

    func testAWeekdayAfterTheDateMustFitIt() throws {
        let turkish = try DateWords(language: "tr")
        check([("27 Aralık 2026 Pazar 18:30", "2026-12-27 18:30"), ("26 Aralık 2027 Pazar 18:30", "2027-12-26 18:30")], words: turkish)
        XCTAssertEqual(found("28 Aralık 2026 Pazar 18:30", words: turkish), [])
        check([("24 Nisan 2027 Cumartesi 01:45", "2027-04-24 01:45")], words: turkish)
        check([("2027. január 17., vasárnap 4:15", "2027-01-17 04:15"), ("2027. január 17. vasárnap 4:15", "2027-01-17 04:15")], words: try DateWords(language: "hu"))
        check([("27 December 2026, Sunday at 18:30", "2026-12-27 18:30"), ("6:30 PM 27 December 2026, Sunday", "2026-12-27 18:30")])
    }

    func testLongTextsAreFast() throws {
        let start = Date()
        for piece in ["tomorrow at ", "25 December ", "1.1.1.", "Friday, ", "18:30 ", "9        "] {
            _ = extractDatesWithTime(from: String(repeating: piece, count: 40_000 / piece.count), referenceDate: reference, words: Self.words)
        }
        for (words, piece) in [(Self.de, "morgen um "), (Self.de, "18 Uhr "), (Self.fr, "le vendredi "), (Self.fr, "18h "), (Self.es, "mañana por la "), (Self.uk, "завтра о "), (try DateWords(language: "ja"), "12月25日 "), (try DateWords(language: "hu"), "március 5. ")] {
            _ = extractDatesWithTime(from: String(repeating: piece, count: 40_000 / piece.count), referenceDate: reference, words: words)
        }
        let american = try DateWords(language: "en", formats: Locale(identifier: "en_US")), japanese = try DateWords(language: "ja")
        for (words, piece) in [(american, "1/2/"), (american, "3/4 "), (american, "1-2-20"), (japanese, "12月27日"), (japanese, "2026年")] {
            _ = extractDatesWithTime(from: String(repeating: piece, count: 40_000 / piece.count), referenceDate: reference, words: words)
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 10)
    }
}
