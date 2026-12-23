#if !canImport(Darwin)
import Foundation
import XCTest
@testable import InputView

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

    func testLongTextsAreFast() {
        let start = Date()
        for piece in ["tomorrow at ", "25 December ", "1.1.1.", "Friday, ", "18:30 ", "9        "] {
            _ = extractDatesWithTime(from: String(repeating: piece, count: 40_000 / piece.count), referenceDate: reference, words: Self.words)
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 10)
    }
}
#endif
