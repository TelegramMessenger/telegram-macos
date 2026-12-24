import Foundation
import XCTest
@testable import InputView
#if canImport(ChatInputText)
@testable import ChatInputText
#endif

final class DateExtractionTests: XCTestCase {
    private let referenceDate = Date(timeIntervalSince1970: 0)
    private static let words = DateLexicon(languages: ["en", "ru", "uk", "be", "de", "es", "fr", "it", "pl", "uz", "sl"], future: [
        .seconds: ["in 5 secs", "ichida 5 soniya"], .minutes: ["через минутку", "через 5 минуточек"], .hours: ["через часок", "через часик", "in 2 hrs"], .days: ["en 3 días"], .weeks: ["nach 2 Wochen"], .months: ["in a month"],
    ], past: [.days: ["2 kun burun"]])

    private func matched(_ text: String) -> [String] {
        extractDates(from: text, referenceDate: referenceDate, words: Self.words).map { (text as NSString).substring(with: NSRange($0.range)) }
    }

    func testRussianYearIsNotDetectedAsHour() {
        XCTAssertTrue(matched("через 1 год").isEmpty)
        XCTAssertEqual(matched("через 1 год = через 60 минут"), ["через 60 минут"])
    }

    func testRussianUkrainianAndBelarusianHoursAreDetected() {
        XCTAssertEqual(matched("через 1 час"), ["через 1 час"])
        XCTAssertEqual(matched("через 2 години"), ["через 2 години"])
        XCTAssertEqual(matched("за годину"), ["за годину"])
        XCTAssertEqual(matched("через 5 годин"), ["через 5 годин"])
        XCTAssertEqual(matched("праз 1 гадзіну"), ["праз 1 гадзіну"])
    }

    func testOrdinaryWordsAfterANumberAreNotTimeUnits() {
        for text in ["see you on the 1st", "I have 5 stickers", "I got 100 stars", "buy 3 messages", "5 tags", "2 sons", "4 monkeys", "7 oysters"] {
            XCTAssertTrue(matched(text).isEmpty, text)
        }
    }

    func testPastTimesAreNotFutureDates() {
        for text in ["I left 5 minutes ago", "5 min. ago", "1 hour and 5 minutes ago", "1 hour, 5 minutes ago", "ушёл 30 минут назад", "2 дня тому назад", "2 часа, 5 минут назад", "1 ч. 5 мин. назад", "5 хвилин тому", "2 дні та 3 години тому", "vor 2 Stunden", "vor etwa 2 Stunden", "vor 1 Stunde und 5 Minuten", "vor 1 Std. und 5 Min.", "hace unas 2 horas", "il y a environ 3 jours", "5 minuti fa", "2 godziny i 5 minut temu", "2 soat va 5 daqiqa oldin", "2 kun burun"] {
            XCTAssertTrue(extractDates(from: text, referenceDate: referenceDate, words: Self.words).allSatisfy { if case .relative = $0.format { return false } else { return true } }, text)
        }
        for (text, expected) in [("Give me 2 hours. 5 minutes ago I was still busy", "2 hours"), ("ETA 20 min\n5 min ago I left home", "20 min"), ("буду 20 минут. 5 минут назад вышел", "20 минут"), ("vor 5 Minuten 20 Minuten Pause", "20 Minuten"), ("дам 5 минут тому парню", "5 минут"), ("brb 5 min, 1 hour ago I promised", "5 min"), ("перезвоню 5 мин. 2 часа назад был занят", "5 мин"), ("komm vor 18 Uhr 10 Minuten reichen", "10 Minuten"), ("5 minutes ago, back in 2 hours", "in 2 hours"), ("5 minutes, not long ago", "5 minutes")] {
            XCTAssertEqual(matched(text), [expected], text)
        }
    }

    func testDimensionLabelsAreNotDayCounts() {
        XCTAssertTrue(matched("2D animation in 3D.").isEmpty)
        XCTAssertEqual(matched("💡 Скинь 3D-модель через 5 минут"), ["через 5 минут"])
        for text in ["2d", "in 3d", "3 D", "3 days", "in 2 DAYS", "13D"] {
            XCTAssertEqual(matched(text), [text], text)
        }
    }

    func testGermanSpanishAndUzbekUnitsAreStillDetected() {
        XCTAssertEqual(matched("in 3 Stunden"), ["in 3 Stunden"])
        XCTAssertEqual(matched("in 2 Std."), ["in 2 Std."])
        XCTAssertEqual(matched("in 3 Tagen"), ["in 3 Tagen"])
        XCTAssertEqual(matched("en 3 meses"), ["en 3 meses"])
        XCTAssertEqual(matched("in 2 months"), ["in 2 months"])
        XCTAssertEqual(matched("ichida 10 soniya"), ["ichida 10 soniya"])
        XCTAssertEqual(matched("2 oy"), ["2 oy"])
        XCTAssertEqual(matched("2 oydan keyin"), ["2 oydan"])
        XCTAssertEqual(matched("1 mese"), ["1 mese"])
        XCTAssertEqual(matched("3 mesi"), ["3 mesi"])
        XCTAssertEqual(matched("3 mesece"), ["3 mesece"])
    }

    func testNextMonthDayIsClampedToTheLengthOfThatMonth() {
        let calendar = Calendar.current
        let january = calendar.date(from: DateComponents(year: 2025, month: 1, day: 15))!
        let dates = extractDates(from: "next month on the 31", referenceDate: january, words: Self.words)
        XCTAssertEqual(dates.count, 1)
        let components = calendar.dateComponents([.year, .month, .day], from: dates[0].date)
        XCTAssertEqual(components.month, 2)
        XCTAssertEqual(components.day, 28)
    }

    func testWordsThatOnlyStartLikeAUnitAreNotDates() {
        for text in [
            "заняли 1 место", "5 мест", "2 части", "5 секций", "2 секрета", "5 недостатков", "2 дна", "5 хвостов", "2 месседжа", "за часть",
            "keep in mind", "in section", "in secret", "2 minors", "3 minivans", "3 weekends", "2 daycares",
            "en minoría", "3 Sektionen", "4 Tagebuch", "5 Kunden",
        ] {
            XCTAssertTrue(matched(text).isEmpty, text)
        }
    }

    func testAlphanumericTokensThatStartWithAUnitAreNotDates() {
        for text in [
            "convert in 2 H264 passes", "convert in 2 H.264 passes", "after 3 S3 uploads",
            "in 10 min_read", "in 2 days2go", "in 1.5 H264 passes", "in 10,5 min_read", "in 1h30m",
        ] {
            XCTAssertTrue(matched(text).isEmpty, text)
        }
    }

    func testNumericRelativeDatesWithPunctuationAndCompactUnits() {
        for (text, expected) in [
            ("(in 2 Std.)", "in 2 Std."), ("see you in 3 hours!", "in 3 hours"),
            ("через 5 мин., если удобно", "через 5 мин."), ("in 2 days...", "in 2 days..."),
            ("in 2h, please", "in 2h"), ("👋 in 2 hours", "in 2 hours"),
        ] {
            XCTAssertEqual(matched(text), [expected], text)
        }
    }

    func testNumericRelativeDatesBeforeSentencePunctuationWithoutASpace() {
        for (text, expected) in [
            ("in 2 days...then", ["2 days"]), ("2 days...then", ["2 days"]),
            ("in 2 days…then", ["in 2 days"]), ("in 2 days.See you", ["2 days."]),
            ("in 2 days...then in 3 hours", ["2 days", "in 3 hours"]),
            ("in 2 Std. 10 min.", ["in 2 Std.", "10 min"]),
        ] {
            XCTAssertEqual(matched(text), expected, text)
        }
    }

    func testDecimalRelativeDatesUseTheWholeNumber() {
        for text in ["in 1.5 hours", "через 1,5 часа"] {
            let dates = extractDates(from: text, referenceDate: referenceDate, words: Self.words)
            XCTAssertEqual(matched(text), [text])
            XCTAssertEqual(dates.map { $0.date.timeIntervalSince(referenceDate) }, [5400], text)
        }
    }

    func testInflectedUnitsAreStillDetected() {
        for text in [
            "через 5 секунд", "через минутку", "через 5 минуточек", "через часок", "10 мин", "3 часа", "через часик", "через 5 дней", "10 дн", "через неделю", "3 нед",
            "через 2 месяца", "5 месяцев", "через 5 хвилин", "через 3 дні", "через 2 тижні", "через 5 місяців",
            "праз 5 хвілін", "праз 3 дзён", "праз 2 тыдні", "in 5 secs", "in 10 min", "in 2 hrs", "in 3 days", "in 2 weeks", "in a month",
            "in 5 Minuten", "nach 2 Wochen", "in 3 Monaten", "dans 2 heures", "dans 3 jours", "dans 2 mois", "en 5 minutos", "en 3 días",
            "5 daqiqa", "3 soat", "2 kun", "2 hafta",
        ] {
            XCTAssertEqual(matched(text), [text])
        }
    }

    func testAnotherLanguageNeedsOnlyItsLocale() {
        let spanish = DateLexicon(languages: ["es"])
        for (text, expected) in [("nos vemos dentro de 5 minutos", ["dentro de 5 minutos"]), ("dentro de dos horas", ["dentro de dos horas"]), ("dentro de 3 semanas o 2 días", ["dentro de 3 semanas", "2 días"]), ("salí hace 5 minutos", []), ("el próximo mes", ["el próximo mes"])] {
            XCTAssertEqual(extractDates(from: text, referenceDate: referenceDate, words: spanish).map { (text as NSString).substring(with: NSRange($0.range)) }, expected, text)
        }
        XCTAssertEqual(extractDates(from: "dentro de dos horas", referenceDate: referenceDate, words: spanish).map { $0.date.timeIntervalSince(referenceDate) }, [7200])
        XCTAssertTrue(extractDates(from: "dentro de 5 minutos", referenceDate: referenceDate, words: DateLexicon(languages: ["en"])).isEmpty)
    }

    #if canImport(Darwin)
    func testSystemDatesNeedATimeWrittenInTheLocale() {
        XCTAssertEqual(extractDates(from: "Treffen am 25. Dezember um 18:30", referenceDate: referenceDate, words: DateLexicon(languages: ["de"])).map { "\($0.format)" }, ["full(hasTime: true, hasDate: true)"])
        XCTAssertEqual(extractDates(from: "tomorrow at 6 pm", referenceDate: referenceDate, words: Self.words).map { "\($0.format)" }, ["full(hasTime: true, hasDate: false)"])
        XCTAssertTrue(matched("see you on December 25").isEmpty)
    }
    #endif

    func testHugeMonthCountsLeadFarIntoTheFuture() {
        for count in ["1000000000000000000", "99999999999999999999", String(repeating: "9", count: 400)] {
            for text in ["in \(count) months", "\(count) months"] {
                let dates = extractDates(from: text, referenceDate: referenceDate, words: Self.words)
                XCTAssertEqual(dates.count, 1, text)
                XCTAssertTrue(dates.allSatisfy { $0.date.timeIntervalSince1970 > Double(Int32.max) }, text)
            }
        }
    }
}
