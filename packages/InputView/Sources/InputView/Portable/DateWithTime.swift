#if !canImport(Darwin)
import Foundation

private func abbreviated(_ form: String) -> String { escaped(form.prefix(3)) + form.dropFirst(3).reversed().reduce("") { "(?:" + escaped(String($1)) + $0 + ")?" } }

private func unaccented(_ name: String) -> String { name.canBeConverted(to: .isoLatin1) ? name.lowercased().folding(options: .diacriticInsensitive, locale: nil) : name.lowercased() }

struct DateWords {
    fileprivate var weekdays: [String: Int] = [:], months: [String: Int] = [:], periods: [String: Set<Int>] = [:], relativeDays: [String: Int] = [:], clocks: Set<String> = [], evenings: Set<String> = [], habits: Set<String> = [], otherMeanings: Set<String> = []
    fileprivate var dayFirst, timeFirst: NSRegularExpression, calendar: [(regex: NSRegularExpression, order: [Character])], lexicon: DateLexicon

    init(language: String, days: [String: Int], evenings: [String: Int], hours: [String], clock: [String] = [], weekdays extraWeekdays: [String: Int] = [:], parts extraParts: [String: ClosedRange<Int>] = [:], habits: [String] = [], otherMeanings: [String] = [], lexicon: DateLexicon? = nil) throws {
        self.lexicon = lexicon ?? DateLexicon(languages: [language, "en"])
        var calendar = Calendar(identifier: .gregorian), formatter = DateFormatter()
        (calendar.timeZone, formatter.timeZone) = (TimeZone(secondsFromGMT: 0)!, TimeZone(secondsFromGMT: 0)!)
        let german = language.hasPrefix("de")
        var (periodForms, clockForms, zoneWords, weekdayForms) = (Array(extraParts.keys), [String](), [String](), Array(extraWeekdays.keys))
        for identifier in [language, "en"] {
            (calendar.locale, formatter.locale, formatter.dateFormat) = (Locale(identifier: identifier), Locale(identifier: identifier), "BBBB")
            for (index, name) in (calendar.weekdaySymbols + calendar.standaloneWeekdaySymbols).enumerated() {
                for form in [name.lowercased(), unaccented(name)] { (weekdayForms, weekdays[key(form)]) = (weekdayForms + [form], index % 7) }
            }
            for (index, name) in (calendar.monthSymbols + calendar.shortMonthSymbols + calendar.standaloneMonthSymbols + calendar.shortStandaloneMonthSymbols).enumerated() {
                for form in [name, unaccented(name)] { months[key(form)] = index % 12 + 1 }
            }
            for hour in 0..<24 {
                let phrase = formatter.string(from: calendar.date(from: DateComponents(year: 2026, month: 1, day: 5, hour: hour, minute: 30))!).lowercased()
                for form in Set([phrase, phrase.split(separator: " ").last.map(String.init) ?? phrase]) where !phrase.contains(where: \.isNumber) {
                    (periodForms, periods[key(form), default: []]) = (periodForms + [form.trimmingCharacters(in: ["."])], periods[key(form), default: []].union([hour]))
                }
            }
            for (symbol, hours) in [(formatter.amSymbol as String, 0..<12), (formatter.pmSymbol as String, 12..<24)] where !key(symbol).isEmpty {
                (clockForms, periods[key(symbol)]) = (clockForms + [key(symbol).map { escaped(String($0)) }.joined(separator: #"\.?\h?"#) + #"\.?"#], Set(hours))
                clocks.insert(key(symbol))
            }
            let zones = ["Europe/Moscow", "America/Los_Angeles"].map { Set(TimeZone(identifier: $0)?.localizedName(for: .standard, locale: calendar.locale)?.lowercased().split { !$0.isLetter }.map(String.init) ?? []) }
            zoneWords += zones.dropFirst().reduce(zones[0]) { $0.intersection($1) }
        }
        for (word, offset) in days.merging(evenings, uniquingKeysWith: { $1 }) { relativeDays[key(word)] = offset }
        for (word, day) in extraWeekdays { weekdays[key(word)] = day }
        for (word, hours) in extraParts { periods[key(word)] = Set(hours) }
        (self.evenings, self.habits, self.otherMeanings) = (Set(evenings.keys.map(key)), Set(habits), Set(otherMeanings))
        let month = alternatives(months.keys, abbreviated) + #"\b\.?"#
        let year = #"(?:,?\h{1,3}(?:del?\h{1,3})?(?:19|20)[0-9]{2}(?![0-9:]))?+"#
        let written = #"[0-9]{1,2}(?:\.|-?\p{L}{1,2}(?!\p{L}))?\h{1,3}(?:\p{L}{1,3}\h{1,3})?"# + month + year
        let monthFirst = month + #"\h{1,3}[0-9]{1,2}+(?![:.][0-9])(?:\p{L}{1,2}(?!\p{L}))?"# + year
        let numbers = #"(?:19|20)[0-9]{2}-[0-9]{2}-[0-9]{2}|[0-9]{1,2}\.[0-9]{1,2}\.(?:(?:19|20)[0-9]{2}|[0-9]{2})(?![0-9])|[0-9]{1,2}/[0-9]{1,2}/(?:19|20)[0-9]{2}|(?<=^|\n)[0-9]{2}\.[0-9]{2}(?![.0-9])"#
        let dated = "(?:\(written)|\(monthFirst)|\(numbers))"
        let parts = alternatives(periodForms, inflected)
        let day = #"(?:(?<![\p{L}\p{M}]{4}\h{1,3})(?<weekday>"# + alternatives(weekdayForms, inflected) + #")\b(?:\h?,?\h{1,3}(?:\p{L}{1,3}\h{1,3})?(?<dated>"# + dated + "))?+|(?<calendar>" + dated + ")|(?<relative>" + alternatives(days.keys.map { $0.lowercased() } + evenings.keys.map { $0.lowercased() }) + #")\b)(?:\h{1,3}(?<part>"# + parts + #")\b)?+"#
        let half = (german ? #"(?!am\h{1,3}(?:"# + alternatives(weekdayForms, inflected) + #"|[0-9]{1,2}\.))"# : "") + alternatives(clockForms, { $0 }) + #"(?!\p{L})"#
        let hourWords = alternatives(hours.map { $0.lowercased() })
        let suffix = #"(?:\h{0,3}(?<suffix>"# + half + "|" + parts + #"\b))"#
        let time = #"(?<hour>[0-9]{1,2}+):(?<minute>[0-5][0-9])(?:\h{0,3}"# + hourWords + #"(?!\p{L}))?+"# + suffix + "?+"
        let halfClock = #"(?<hourHalf>[0-9]{1,2}+)\h{0,3}(?<half>"# + half + ")"
        let spoken = #"(?<hourSpoken>[0-9]{1,2}+)(?:\.(?<minuteSpoken>[0-5][0-9]))?+(?:\h{0,3}"# + hourWords + #"\b\.?)?+(?!\h{1,3}[0-9])(?:\h{1,3}(?<suffixSpoken>"# + parts + #")\b)?+"#
        let start = #"(?<![\p{L}\p{M}\p{N}_@#$€£₽/.:+-])(?<![0-9]\h?[-–—]\h?)"#
        let zone = #"[+-][0-9]|(?-i:\p{Lu}{2,5})(?!\p{L})|"# + (german ? #"\p{L}+er\h{1,3}zeit|ortszeit"# : #"(?:\p{L}{1,3}\h{1,3})?(?-i:\p{Lu}\p{Ll})"#) + #"|(?:\p{L}+\h{1,3}){0,2}"# + alternatives(zoneWords, inflected) + #"(?!\p{L})"#
        let end = #"(?![\p{L}\p{M}\p{N}_%])(?!\h*[-–—]\h*[0-9])(?![.:,/][0-9])(?!\h*\(?(?:"# + zone + "))"
        let connectors = #"(?:(?:\p{L}{1,4}\.?|@),?\h{1,3}){0,2}"#
        let sentenceEnd = #"(?=\h*(?:$|[\r\n,.!?;)…]))"#
        let clockWords = alternatives(clock)
        let unit = #"(?<hourUnit>[0-9]{1,2}+)(?:\h{0,2}"# + clockWords + #"(?:(?<minuteGlued>[0-5][0-9])(?![0-9])|\h{1,2}(?<minuteUnit>[0-5][0-9])(?![0-9])"# + sentenceEnd + #")|(?:(?<=(?:^|[^\p{L}'’])\p{L}{1,4}\h{1,3}[0-9]{1,2})\h{0,2}"# + clockWords + #"|\h{0,2}"# + alternatives(clock.filter { $0.count > 2 }) + #")(?!\p{L}))(?:\h{1,3}(?<suffixUnit>"# + parts + #")\b)?+"#
        dayFirst = try Self.regex(start + #"(?<![0-9]:[0-5][0-9]\h)"# + day + #"(?:\h?,)?\h{1,3}"# + connectors + "(?:" + time + "|" + unit + "|" + halfClock + #"|(?<=(?:^|[^\p{L}])\p{L}{1,4}\h{1,3})"# + spoken + "(?:(?<=\\p{L}|\\.|\\.[0-9]{2})|" + sentenceEnd + "))" + end)
        timeFirst = try Self.regex(start + #"(?<![0-9]\p{L}?\h{1,3}(?:\p{L}{1,5}\h{1,3}){1,2})(?:"# + time + "|" + unit + "|" + halfClock + #")(?:\h?,)?\h{1,3}(?:\p{L}{1,3}\h{1,3})?"# + day + end)
        self.calendar = try [
            (#"^([0-9]+)[^0-9]*?("# + month + ")(?:[^0-9]+([0-9]{4}))?", ["d", "m", "y"]), ("^(" + month + ")[^0-9]*([0-9]+)(?:[^0-9]+([0-9]{4}))?", ["m", "d", "y"]),
            ("^([0-9]{4})-([0-9]+)-([0-9]+)", ["y", "m", "d"]), (#"^([0-9]+)\.([0-9]+)(?:\.([0-9]+))?"#, ["d", "m", "y"]), ("^([0-9]+)/([0-9]+)/([0-9]+)", ["d", "m", "y"]),
        ].map { (try Self.regex($0.0), $0.1) }
    }

    private static func regex(_ pattern: String) throws -> NSRegularExpression { try NSRegularExpression(pattern: pattern, options: .caseInsensitive) }

    fileprivate func hour(_ hour: Int, in part: String) -> Int? {
        let hours = lookup(part, in: periods, abbreviations: false).reduce(Set<Int>()) { $0.union($1) }, clock = clocks.contains(key(part))
        guard !hours.isEmpty, !clock || 1...12 ~= hour else { return nil }
        let candidates = clock ? [hour % 12, hour % 12 + 12] : hour < 12 ? [hour, hour + 12] : [hour]
        let fit = [hours, hours.union(hours.flatMap { [($0 + 23) % 24, ($0 + 1) % 24] })].lazy.map { hours in candidates.filter(hours.contains) }.first { !$0.isEmpty } ?? []
        return fit.count == 1 ? fit[0] : nil
    }
}

extension DateWords {
    static func common(_ language: String) throws -> DateWords {
        switch language.prefix(2) {
        case "ru":
            return try DateWords(language: language, days: ["сегодня": 0, "завтра": 1, "послезавтра": 2, "вчера": -1, "позавчера": -2].merging(english) { $1 }, evenings: ["tonight": 0], hours: ["часов", "часа", "час", "ч"])
        case "de":
            return try DateWords(language: language, days: ["heute": 0, "morgen": 1, "übermorgen": 2, "gestern": -1, "vorgestern": -2].merging(english) { $1 }, evenings: ["tonight": 0], hours: ["uhr"], clock: ["uhr"], weekdays: ["sonnabend": 6], parts: ["früh": 4...11, "morgen": 4...11, "vormittag": 6...11], otherMeanings: ["guten", "schönen", "am", "diesen", "jeden"])
        case "fr":
            return try DateWords(language: language, days: ["aujourdʼhui": 0, "demain": 1, "après-demain": 2, "hier": -1, "avant-hier": -2].merging(english) { $1 }, evenings: ["ce soir": 0, "tonight": 0], hours: ["heures", "heure", "h"], clock: ["h"], parts: ["après-midi": 12...17], habits: ["le"])
        case "es":
            return try DateWords(language: language, days: ["hoy": 0, "mañana": 1, "pasado mañana": 2, "ayer": -1, "anteayer": -2].merging(english) { $1 }, evenings: ["esta noche": 0, "tonight": 0], hours: ["horas", "h"], clock: ["h"], parts: ["por la mañana": 4...11, "por la tarde": 12...20, "por la noche": 19...23], habits: ["los"], otherMeanings: ["la", "esta", "una", "cada", "buena"])
        case "uk":
            return try DateWords(language: language, days: ["сьогодні": 0, "завтра": 1, "післязавтра": 2, "вчора": -1, "учора": -1, "позавчора": -2].merging(english) { $1 }, evenings: ["tonight": 0], hours: ["годині", "год"], parts: ["вранці": 4...11, "вдень": 12...17, "ввечері": 18...23, "увечері": 18...23])
        default:
            return try DateWords(language: language, days: english, evenings: ["tonight": 0], hours: [])
        }
    }

    private static let english = ["today": 0, "tomorrow": 1, "day after tomorrow": 2, "yesterday": -1]
}

func extractDates(from text: String, referenceDate: Date = Date(), words: DateWords) -> [ExtractedDate] {
    let dated = extractDatesWithTime(from: text, referenceDate: referenceDate, words: words)
    return (extractDates(from: text, referenceDate: referenceDate, words: words.lexicon).filter { result in !dated.contains { $0.range.overlaps(result.range) } } + dated).sorted { $0.range.lowerBound < $1.range.lowerBound }
}

func extractDatesWithTime(from text: String, referenceDate: Date, words: DateWords) -> [ExtractedDate] {
    guard text.utf8.contains(where: { 48...57 ~= $0 }) else { return [] }
    let source = text as NSString, calendar = Calendar(identifier: .gregorian)

    func moment(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date? {
        let wanted = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)
        return calendar.date(from: wanted).flatMap { calendar.dateComponents([.year, .month, .day, .hour, .minute], from: $0) == wanted ? $0 : nil }
    }

    func calendarDate(_ text: String, hour: Int, minute: Int) -> Date? {
        for (regex, order) in words.calendar {
            guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: text.utf16.count)) else { continue }
            var fields: [Character: Int] = [:]
            for (index, field) in order.enumerated() where match.range(at: index + 1).location != NSNotFound {
                fields[field] = { Int($0) ?? only(lookup($0, in: words.months, abbreviations: true)) }((text as NSString).substring(with: match.range(at: index + 1)))
            }
            guard var day = fields["d"], var month = fields["m"] else { return nil }
            if text.contains("/"), day != month { guard max(day, month) > 12 else { return nil }; (day, month) = (max(day, month), min(day, month)) }
            if let year = fields["y"] { return moment(year < 100 ? year + 2000 : year, month, day, hour, minute) }
            let year = calendar.component(.year, from: referenceDate)
            return (year - 1...year + 1).lazy.compactMap { moment($0, month, day, hour, minute) }.first { $0 > referenceDate.addingTimeInterval(-31 * 86400) }
        }
        return nil
    }

    func resolve(_ match: NSTextCheckingResult) -> Date? {
        func group(_ names: String...) -> String? { names.lazy.map { match.range(withName: $0) }.first { $0.location != NSNotFound }.map { source.substring(with: $0).lowercased() } }
        guard let written = group("hour", "hourUnit", "hourHalf", "hourSpoken").flatMap({ Int($0) }), 0...23 ~= written else { return nil }
        let previous = source.substring(to: match.range.location).split { !$0.isLetter }.last.map { $0.lowercased() } ?? ""
        guard group("relative") == nil || !words.otherMeanings.contains(previous), group("weekday") == nil || group("dated") != nil || !words.habits.contains(previous) else { return nil }
        let minute = group("minute", "minuteGlued", "minuteUnit", "minuteSpoken").flatMap { Int($0) }
        let relative = group("relative").map(key)
        var hours = Set([group("part"), group("suffix", "suffixUnit", "half", "suffixSpoken")].compactMap { $0 }.map { words.hour(written, in: $0) })
        if let relative, words.evenings.contains(relative) { hours.insert(written < 12 ? written + 12 : written) }
        guard hours.count < 2, group("minute", "hourUnit") != nil || !hours.isEmpty || written > 12, let time = hours.first ?? written else { return nil }
        let weekday = group("weekday").flatMap { only(lookup($0, in: words.weekdays, abbreviations: false)) }
        if let dated = group("dated", "calendar") {
            guard let date = calendarDate(dated, hour: time, minute: minute ?? 0) else { return nil }
            return weekday == nil || weekday == calendar.component(.weekday, from: date) - 1 ? date : nil
        }
        func date(after days: Int) -> Date? {
            calendar.date(byAdding: .day, value: days, to: referenceDate).map { calendar.dateComponents([.year, .month, .day], from: $0) }.flatMap { moment($0.year!, $0.month!, $0.day!, time, minute ?? 0) }
        }
        if let relative { return words.relativeDays[relative].flatMap { date(after: $0) } }
        guard let weekday else { return nil }
        let days = (weekday + 8 - calendar.component(.weekday, from: referenceDate)) % 7
        return date(after: days).flatMap { $0 > referenceDate ? $0 : date(after: days + 7) }
    }

    var results: [ExtractedDate] = []
    for regex in [words.dayFirst, words.timeFirst] {
        for match in regex.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            let range = match.range.location..<NSMaxRange(match.range)
            guard !results.contains(where: { $0.range.overlaps(range) }), let date = resolve(match) else { continue }
            results.append(ExtractedDate(range: range, date: date, format: .full(hasTime: true, hasDate: true)))
        }
    }
    return results
}
#endif
