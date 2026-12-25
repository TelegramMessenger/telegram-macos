import Foundation
import Localization
import PlatformServices
import SwiftSignalKit

private let cachedDateLexicon = Atomic<(language: ObjectIdentifier, lexicon: AppDateLexicon)?>(value: nil)

struct AppDateLexicon {
    let relative: DateLexicon
    let words: DateWords?
}

func extractDates(from text: String, words: AppDateLexicon) -> [ExtractedDate] {
    words.words.map { extractDates(from: text, words: $0) } ?? extractDates(from: text, words: words.relative)
}

func appDateLexicon() -> AppDateLexicon {
    let language = appCurrentLanguage
    if let cached = cachedDateLexicon.with({ $0 }), cached.language == ObjectIdentifier(language) { return cached.lexicon }
    func counted(_ phrase: (Int) -> String) -> [String] { [1, 2, 5, 21].map(phrase) }
    let relative = DateLexicon(languages: [language.languageCode, "en"], future: [
        .seconds: counted(L.timer.seconds) + counted(L.formattedDate.inSeconds) + L.dateDetection.seconds.components(separatedBy: ","),
        .minutes: counted(L.timer.minutes) + counted(L.formattedDate.inMinutes) + L.dateDetection.minutes.components(separatedBy: ","),
        .hours: counted(L.timer.hours) + counted(L.formattedDate.inHours) + L.dateDetection.hours.components(separatedBy: ","),
        .days: counted(L.timer.days) + counted(L.formattedDate.inDays) + L.dateDetection.days.components(separatedBy: ","),
        .weeks: counted(L.timer.weeks) + L.dateDetection.weeks.components(separatedBy: ","),
        .months: counted(L.timer.months) + L.dateDetection.months.components(separatedBy: ","),
    ], past: [.seconds: counted(L.formattedDate.secondsAgo), .minutes: counted(L.formattedDate.minutesAgo), .hours: counted(L.formattedDate.hoursAgo), .days: counted(L.formattedDate.daysAgo)])
    #if canImport(Darwin)
    let lexicon = AppDateLexicon(relative: relative, words: nil)
    #else
    let lexicon = AppDateLexicon(relative: relative, words: try? DateWords(language: language.languageCode, formats: SystemLanguage.formats, lexicon: relative))
    #endif
    _ = cachedDateLexicon.swap((language: ObjectIdentifier(language), lexicon: lexicon))
    return lexicon
}
