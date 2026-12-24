import Foundation
import Localization
import SwiftSignalKit

private let cachedDateLexicon = Atomic<(language: ObjectIdentifier, lexicon: DateLexicon)?>(value: nil)

func appDateLexicon() -> DateLexicon {
    let language = appCurrentLanguage
    if let cached = cachedDateLexicon.with({ $0 }), cached.language == ObjectIdentifier(language) { return cached.lexicon }
    func counted(_ phrase: (Int) -> String) -> [String] { [1, 2, 5, 21].map(phrase) }
    let lexicon = DateLexicon(languages: [language.languageCode, "en"], future: [
        .seconds: counted(L.timer.seconds) + counted(L.formattedDate.inSeconds) + L.dateDetection.seconds.components(separatedBy: ","),
        .minutes: counted(L.timer.minutes) + counted(L.formattedDate.inMinutes) + L.dateDetection.minutes.components(separatedBy: ","),
        .hours: counted(L.timer.hours) + counted(L.formattedDate.inHours) + L.dateDetection.hours.components(separatedBy: ","),
        .days: counted(L.timer.days) + counted(L.formattedDate.inDays) + L.dateDetection.days.components(separatedBy: ","),
        .weeks: counted(L.timer.weeks) + L.dateDetection.weeks.components(separatedBy: ","),
        .months: counted(L.timer.months) + L.dateDetection.months.components(separatedBy: ","),
    ], past: [.seconds: counted(L.formattedDate.secondsAgo), .minutes: counted(L.formattedDate.minutesAgo), .hours: counted(L.formattedDate.hoursAgo), .days: counted(L.formattedDate.daysAgo)])
    _ = cachedDateLexicon.swap((language: ObjectIdentifier(language), lexicon: lexicon))
    return lexicon
}
