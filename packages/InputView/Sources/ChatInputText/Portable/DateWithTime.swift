import Foundation

private func abbreviated(_ form: String) -> String { escaped(form.prefix(3)) + form.dropFirst(3).reversed().reduce("") { "(?:" + escaped(String($1)) + $0 + ")?" } }

private func unaccented(_ name: String) -> String { name.canBeConverted(to: .isoLatin1) ? name.lowercased().folding(options: .diacriticInsensitive, locale: nil) : name.lowercased() }

struct DateWords {
    fileprivate var weekdays: [String: Int] = [:], months: [String: Int] = [:], periods: [String: Set<Int>] = [:], relativeDays: [String: Int] = [:], clocks: Set<String> = [], evenings: Set<String> = []
    fileprivate var dayFirst, timeFirst: NSRegularExpression, calendar: [(regex: NSRegularExpression, order: [Character])], lexicon: DateLexicon, monthComesFirst: Bool?

    init(language: String, days: [String: Int], evenings: [String: Int], hours: [String], shortHours: [String] = [], clock: [String] = [], capitalizesNouns: Bool = false, formats: Locale? = nil, lexicon: DateLexicon? = nil) throws {
        monthComesFirst = formats.flatMap(Self.monthComesFirst)
        self.lexicon = lexicon ?? DateLexicon(languages: [language, "en"])
        var calendar = Calendar(identifier: .gregorian), formatter = DateFormatter()
        (calendar.timeZone, formatter.timeZone) = (TimeZone(secondsFromGMT: 0)!, TimeZone(secondsFromGMT: 0)!)
        var (periodForms, clockForms, zoneWords, weekdayForms) = ([String](), [String](), [String](), [String]())
        for identifier in [language, "en"] {
            (calendar.locale, formatter.locale, formatter.dateFormat) = (Locale(identifier: identifier), Locale(identifier: identifier), "BBBB")
            for (index, name) in (calendar.weekdaySymbols + calendar.standaloneWeekdaySymbols).enumerated() {
                for form in [name.lowercased(), unaccented(name)] { (weekdayForms, weekdays[key(form)]) = (weekdayForms + [form], index % 7) }
            }
            for (index, name) in (calendar.monthSymbols + calendar.shortMonthSymbols + calendar.standaloneMonthSymbols + calendar.shortStandaloneMonthSymbols).enumerated() where !name.contains(where: \.isNumber) {
                for form in [name, unaccented(name)] { months[key(form)] = index % 12 + 1 }
            }
            for hour in 0..<24 {
                let phrase = formatter.string(from: calendar.date(from: DateComponents(year: 2026, month: 1, day: 5, hour: hour, minute: 30))!).lowercased()
                for form in Set([phrase, phrase.split { " '’".contains($0) }.last.map(String.init) ?? phrase]) where !phrase.contains(where: \.isNumber) {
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
        self.evenings = Set(evenings.keys.map(key))
        let month = alternatives(months.keys, abbreviated) + #"\b\.?"#
        let year = #"(?:,?\h{1,3}(?:\p{L}{2,3}\h{1,3})?(?:19|20)[0-9]{2}(?![0-9:]))?+"#
        let written = #"[0-9]{1,2}(?:\.|-?\p{L}{1,2}(?!\p{L}))?\h{1,3}(?:\p{L}{1,3}\h{1,3})?"# + month + year
        let monthFirst = month + #"\h{1,3}[0-9]{1,2}+(?![:.][0-9])(?:\p{L}{1,2}(?!\p{L}))?"# + year
        let numbers = #"(?:19|20)[0-9]{2}-[0-9]{2}-[0-9]{2}|[0-9]{1,2}\.[0-9]{1,2}\.(?:(?:19|20)[0-9]{2}|[0-9]{2})(?![0-9])|(?:19|20)[0-9]{2}/[0-9]{1,2}/[0-9]{1,2}(?![0-9])|[0-9]{1,2}/[0-9]{1,2}/(?:(?:19|20)[0-9]{2}|[0-9]{2})(?![0-9])|[0-9]{1,2}-[0-9]{1,2}-(?:19|20)[0-9]{2}(?![0-9])|(?<=^|\n)[0-9]{2}\.[0-9]{2}(?![.0-9])"#
        let english: [String] = [formatter.amSymbol, formatter.pmSymbol]
        (calendar.locale, formatter.locale) = (Locale(identifier: language), Locale(identifier: language))
        let sample = calendar.date(from: DateComponents(year: 2033, month: 11, day: 25, hour: 21, minute: 48))!, named = calendar.monthSymbols[10]
        let at = wordsBeforeTime(formatter, sample), word = #"(?:\p{L}{1,4}|"# + alternatives(at) + ")", common = "\(written)|\(monthFirst)|\(numbers)"
        let beforeDay = formatter.string(from: sample).components(separatedBy: "48").last!.components(separatedBy: "25").dropLast().flatMap { $0.split { !$0.isLetter }.map { $0.lowercased() } }
        var formats = Set<String>()
        let own = ["yMMMMd", "dMMMM", "yMMMd", "dMMM"].compactMap { template -> (pattern: String, order: [Character])? in
            formatter.setLocalizedDateFormatFromTemplate(template)
            let text = formatter.string(from: sample).split(whereSeparator: \.isWhitespace).joined(separator: " "), numbered = named.contains(where: \.isNumber) || !text.contains(named)
            let fields: [(name: Character, sample: String, pattern: String)] = [("y", "2033", "((?:19|20)[0-9]{2})"), ("d", "25", "([0-9]{1,2})"), numbered ? ("m", "11", "(1[0-2]|0?[1-9])") : ("m", named, "(" + month + ")")]
            let places = fields.compactMap { field in text.range(of: field.sample).map { (field.name, $0.lowerBound) } }.sorted { $0.1 < $1.1 }
            guard places.count == (template.first == "y" ? 3 : 2), template.first == "y" || text.contains(where: \.isLetter), text.range(of: "^(?:" + common + #")(?:\h"# + word + #"\.?)?$"#, options: [.regularExpression, .caseInsensitive]) == nil, formats.insert(text).inserted else { return nil }
            return (fields.reduce(escaped(text)) { $0.replacingOccurrences(of: escaped($1.sample), with: $1.pattern) }, places.map(\.0))
        }
        formatter.setLocalizedDateFormatFromTemplate("yMMMMd")
        let yearMark = formatter.string(from: sample).components(separatedBy: "2033").last!.prefix { !$0.isNumber }.split(whereSeparator: \.isWhitespace).first.map { key(String($0)) } ?? ""
        let noYearBefore = #"(?<!(?:19|20)[0-9]{2}[^\n]{1,12}|"# + alternatives([yearMark]) + #"\p{L}{0,2}\.?\h{1,3})"#
        let relative = alternatives((Array(days.keys) + evenings.keys).map { $0.lowercased() }) + #"\b"#
        let dated = "(?:" + ([common] + own.map { $0.order.contains("y") ? $0.pattern : noYearBefore + $0.pattern + year + #"(?!,?\h{1,3}"# + relative + ")" }).joined(separator: "|") + (monthComesFirst == nil ? "" : #"|[0-9]{1,2}/[0-9]{1,2}(?![/0-9])"#) + ")"
        formatter.setLocalizedDateFormatFromTemplate("hm")
        let symbols: [String] = [formatter.amSymbol, formatter.pmSymbol], unclear = [symbols[0], english[0]].map(key).filter { $0 != symbols[0] }
        let halves = (formatter.dateFormat.hasPrefix("a") ? symbols : [symbols[1]]) + [symbols[1].trimmingCharacters(in: ["."]), english[1], english[1].lowercased()]
        let halfFirst = #"(?:(?:\h?,)?\h{1,3}(?<halfFirst>(?-i:"# + alternatives(halves) + #"))(?=\h{1,3}(?:"# + alternatives(at) + #"\h{1,3})?(?:1[0-2]|0?[1-9])(?![0-9])))?+"#
        let parts = alternatives(periodForms, inflected)
        let day = #"(?:(?<![\p{L}\p{M}]{4}\h{1,3})(?<weekday>"# + alternatives(weekdayForms, inflected) + #")\b(?:\h?,?\h{1,3}(?:(?:\p{L}{1,3}|"# + alternatives(beforeDay) + #")\h{1,3})?(?<dated>"# + dated + "))?+|(?<calendar>" + dated + #")(?:\h?,?\h{1,3}(?<weekdayAfter>"# + alternatives(weekdayForms, inflected) + #")\b)?+|(?<relative>"# + relative + #"))(?:\h{1,3}(?:\p{L}{1,3}\h{1,3}){0,2}(?<part>"# + parts + #")\b)?+"#
        let anyDay = "(?=" + (["[0-9]", alternatives(weekdayForms, inflected), relative, month] + own.map(\.pattern)).joined(separator: "|") + ")"
        let nativeDay = capitalizesNouns ? #"(?!\p{L}+\h{1,3}(?:"# + alternatives(weekdayForms, inflected) + #"|[0-9]{1,2}\.))"# : ""
        let half = nativeDay + alternatives(clockForms, { $0 }) + #"(?!\p{L})"#
        let atWord = #"(?<=(?:^|[^\p{L}])"# + alternatives(at.filter { $0.count > 1 || at.count == 1 }) + #"\h{1,3}"#
        let atHour = alternatives(shortHours) + atWord + #"[0-9]{1,2}\h{0,3}"# + alternatives(shortHours) + ")"
        let hourWords = "(?:" + alternatives(hours.map { $0.lowercased() }) { $0.count > 3 ? inflected($0) : escaped($0) } + "|" + atHour + ")"
        let suffix = #"(?:\h{0,3}(?<suffix>"# + half + "|" + parts + #"\b))"#
        let unclearNoon = #"(?!12(?::[0-5][0-9])?\h{0,3}"# + nativeDay + "(?-i:" + alternatives(language.hasPrefix("en") ? [] : unclear) + #")\h{1,3}(?!"# + relative + "|" + month + "|" + alternatives(weekdayForms, inflected) + #")\p{L})"#
        let time = unclearNoon + #"(?<hour>[0-9]{1,2}+):(?<minute>[0-5][0-9])(?:\h{0,3}"# + hourWords + #"(?!\p{L}))?+"# + suffix + "?+"
        let halfClock = unclearNoon + #"(?<hourHalf>[0-9]{1,2}+)\h{0,3}(?<half>"# + half + ")"
        let spoken = "(?:" + atWord + #")(?<at>))?+(?<hourSpoken>[0-9]{1,2}+)(?:\.(?<minuteSpoken>[0-5][0-9]))?+(?:\h{0,3}"# + hourWords + #"\b(?:\.(?!\h{1,3}(?-i:\p{Lu}(?!\p{Lu}))))?)?+(?!\h{1,3}[0-9])(?:\h{1,3}(?<suffixSpoken>"# + parts + #")\b)?+"#
        let start = #"(?<![\p{L}\p{M}\p{N}_@#$€£₽/.:+-])(?<![0-9]\h?[-–—]\h?)"#
        let zone = #"[+-][0-9]|(?-i:\p{Lu}{2,5})(?!\p{L})|(?-i:"# + alternatives(TimeZone.abbreviationDictionary.keys + english.filter(symbols.contains)) + #")(?=\p{Lo})|"# + (capitalizesNouns ? "" : #"(?:\p{L}{1,3}\h{1,3})?(?-i:\p{Lu}\p{Ll})|"#) + #"(?:\p{L}+\h{1,3}){0,2}"# + alternatives(zoneWords, inflected) + #"(?!\p{L})"#
        let end = #"(?![\p{L}\p{M}\p{N}_%])(?!\h*[-–—]\h*[0-9])(?![.:,/][0-9])(?!\h*\(?(?:"# + zone + "))"
        let connectors = "(?:(?:" + word + #"\.?|@),?\h{1,3}){0,2}"#
        let sentenceEnd = #"(?=\h*(?:$|[\r\n,.!?;)…]))"#
        let clockWords = alternatives(clock)
        let unit = #"(?<hourUnit>[0-9]{1,2}+)(?:\h{0,2}(?:"# + clockWords + "|" + atHour + #")(?:(?<minuteGlued>[0-5][0-9])(?![0-9])|\h{1,2}(?<minuteUnit>[0-5][0-9])(?![0-9]|\.\h{1,3}(?:[0-9]|"# + month + #"(?!\p{L})))"# + sentenceEnd + #")|(?:(?<=(?:^|[^\p{L}'’])\p{L}{1,4}\h{1,3}[0-9]{1,2})\h{0,2}"# + clockWords + #"|\h{0,2}"# + alternatives(clock.filter { $0.count > 2 }) + #")(?!\p{L}))(?:\h{1,3}(?<suffixUnit>"# + parts + #")\b)?+"#
        let noMinutes = "(?!(?<=" + hourWords + #")\.?\h{1,3}(?:[0-5]?[0-9](?![0-9])|\p{L}\h{1,3}[0-5][0-9]\h{0,3}(?!"# + hourWords + #")\p{L}))"#
        let unclearHour = #"(?=(?<unclear>[0-9]{1,2}+\h{0,3}(?:"# + clockWords + "|" + hourWords + #")(?!\p{L})\.?\h{1,3}(?:\p{L}\h{1,3})?[0-5]?[0-9](?![0-9])|"# + atWord + #")[0-9]{1,2}+\h{0,3}"# + hourWords + #"(?!\p{L})))"#
        dayFirst = try Self.regex(start + anyDay + #"(?<![0-9]:[0-5][0-9]\h)(?<![0-9]:[0-5][0-9]\h"# + alternatives(beforeDay) + #"\h)(?:(?<!"# + atHour + #"\h)|(?<=\G\h))"# + day + halfFirst + #"(?:(?:\h?,)?\h{1,3}|(?<=\p{Han}))"# + connectors + "(?:(?:" + time + "|" + unit + noMinutes + "|" + halfClock + #"|(?<=(?:^|[^\p{L}])"# + word + #"\h{1,3})"# + spoken + noMinutes + "(?:(?<=\\p{L}|\\.|\\.[0-9]{2})|" + sentenceEnd + "))" + end + "|" + unclearHour + ")")
        timeFirst = try Self.regex(start + #"(?<![0-9]\p{L}?\h{1,3}(?:\p{L}{1,5}\h{1,3}){1,2})(?:(?:"# + time + "|" + unit + "|" + halfClock + #"|(?<hourSpoken>[0-9]{1,2}+)\h{0,3}"# + atHour + #"(?<at>)(?!\h?,))(?:\h?,)?\h{1,3}(?:(?:\p{L}{1,3}|"# + alternatives(beforeDay) + #")\h{1,3})?"# + day + end + #"|(?<unclear>[0-9]{1,2}+\h{0,3}"# + atHour + #")(?=\h{1,3}(?:\p{L}{1,3}\h{1,3})?(?:"# + relative + "|" + alternatives(weekdayForms, inflected) + "|" + dated + ")))")
        self.calendar = try (own.map { $0.order.contains("y") ? ("^" + $0.pattern, $0.order) : ("^" + $0.pattern + "(?:[^0-9]+([0-9]{4}))?", $0.order + ["y"]) } + [
            (#"^([0-9]+)[^0-9]*?("# + month + ")(?:[^0-9]+([0-9]{4}))?", ["d", "m", "y"]), ("^(" + month + ")[^0-9]*([0-9]+)(?:[^0-9]+([0-9]{4}))?", ["m", "d", "y"]),
            ("^([0-9]{4})-([0-9]+)-([0-9]+)", ["y", "m", "d"]), (#"^([0-9]+)\.([0-9]+)(?:\.([0-9]+))?"#, ["d", "m", "y"]), ("^([0-9]{4})/([0-9]+)/([0-9]+)", ["y", "m", "d"]), ("^([0-9]+)[/-]([0-9]+)[/-]([0-9]+)", ["d", "m", "y"]),
            ("^([0-9]+)/([0-9]+)$", monthComesFirst == true ? ["m", "d"] : ["d", "m"]),
        ]).map { (try Self.regex($0.0), $0.1) }
    }

    @available(macOS 15, *) init(language: String, formats: Locale? = nil, lexicon: DateLexicon? = nil) throws {
        var calendar = Calendar(identifier: .gregorian), named: [(word: String, offset: Int)] = [], hours = Set<String>()
        let now = Date(), formatter = DateFormatter()
        func phrase(_ component: Calendar.Component, _ count: Int, _ field: Date.RelativeFormatStyle.Field, _ units: Date.RelativeFormatStyle.UnitsStyle = .wide) -> String {
            var style = Date.RelativeFormatStyle(presentation: .named, unitsStyle: units, locale: calendar.locale!, calendar: calendar)
            style.allowedFields = [field]
            return calendar.date(byAdding: component, value: count, to: now).map { style.format($0.addingTimeInterval(count > 0 ? 1 : -1)) } ?? ""
        }
        func hourWords(_ units: Date.RelativeFormatStyle.UnitsStyle) -> Set<String> {
            Set([-21, -5, -2, -1, 1, 2, 5, 21].map { String(phrase(.hour, $0, .hour, units).lowercased().drop { !$0.isNumber }.drop { !$0.isLetter }.prefix { $0.isLetter }) })
        }
        var shortHours = Set<String>()
        for identifier in [language, "en"] {
            calendar.locale = Locale(identifier: identifier)
            shortHours.formUnion(hourWords(.abbreviated).union(identifier == "en" ? hourWords(.narrow) : []).subtracting(hourWords(.wide)).filter { $0.count < 5 })
            for offset in -2...2 {
                let word = phrase(.day, offset, .day).lowercased()
                if !word.isEmpty, !word.contains(where: \.isNumber) { named.append((word, offset)) }
            }
        }
        let days = Dictionary(named.filter { day in !named.contains { $0.offset * day.offset < 0 && " \($0.word)".hasSuffix(" \(day.word)") } }.map { ($0.word, $0.offset) }, uniquingKeysWith: { $1 })
        (calendar.locale, formatter.locale) = (Locale(identifier: language), Locale(identifier: language))
        for count in [2, 5, 21] {
            hours.formUnion(phrase(.hour, count, .hour).lowercased().split { !($0.isLetter || $0.isNumber) }.drop { !$0.contains(where: \.isNumber) }.dropFirst().prefix(1).map(String.init))
        }
        formatter.setLocalizedDateFormatFromTemplate("H")
        let clock = formatter.string(from: now).lowercased().split { !$0.isLetter }.map(String.init)
        try self.init(language: language, days: days, evenings: [:], hours: hours.union(clock).sorted(), shortHours: shortHours.sorted(), clock: clock, capitalizesNouns: phrase(.day, 5, .day).dropFirst().contains(where: \.isUppercase), formats: formats, lexicon: lexicon)
    }

    private static func monthComesFirst(in locale: Locale) -> Bool? {
        guard let format = DateFormatter.dateFormat(fromTemplate: "yMd", options: 0, locale: locale), let month = format.firstIndex(of: "M"), let day = format.firstIndex(of: "d") else { return nil }
        return month < day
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

func extractDates(from text: String, referenceDate: Date = Date(), words: DateWords) -> [ExtractedDate] {
    let (dated, unclear) = datesWithTime(from: text, referenceDate: referenceDate, words: words)
    return (extractDates(from: text, referenceDate: referenceDate, words: words.lexicon).filter { result in !dated.contains { $0.range.overlaps(result.range) } && !unclear.contains { $0.contains(result.range.lowerBound) } } + dated).sorted { $0.range.lowerBound < $1.range.lowerBound }
}

func extractDatesWithTime(from text: String, referenceDate: Date, words: DateWords) -> [ExtractedDate] { datesWithTime(from: text, referenceDate: referenceDate, words: words).dates }

private func datesWithTime(from text: String, referenceDate: Date, words: DateWords) -> (dates: [ExtractedDate], unclear: [Range<Int>]) {
    guard text.utf8.contains(where: { 48...57 ~= $0 }) else { return ([], []) }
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
            if order == ["d", "m", "y"], text.allSatisfy({ $0.isNumber || "/-".contains($0) }), day != month, max(day, month) > 12 || words.monthComesFirst != false {
                guard max(day, month) > 12 || words.monthComesFirst == true else { return nil }
                (day, month) = max(day, month) > 12 ? (max(day, month), min(day, month)) : (month, day)
            }
            if let year = fields["y"] { return moment(year < 100 ? year + 2000 : year, month, day, hour, minute) }
            let year = calendar.component(.year, from: referenceDate)
            return (year - 1...year + 1).lazy.compactMap { moment($0, month, day, hour, minute) }.first { $0 > referenceDate.addingTimeInterval(-31 * 86400) }
        }
        return nil
    }

    func resolve(_ match: NSTextCheckingResult) -> Date? {
        func group(_ names: String...) -> String? { names.lazy.map { match.range(withName: $0) }.first { $0.location != NSNotFound }.map { source.substring(with: $0).lowercased() } }
        guard let written = group("hour", "hourUnit", "hourHalf", "hourSpoken").flatMap({ Int($0) }), 0...23 ~= written else { return nil }
        let minute = group("minute", "minuteGlued", "minuteUnit", "minuteSpoken").flatMap { Int($0) }
        let relative = group("relative").map(key)
        if let relative, !lookup(relative, in: words.periods, abbreviations: false).isEmpty {
            let before = source.substring(to: match.range.location).trimmingCharacters(in: .whitespaces), rest = source.substring(with: match.range).lowercased().dropFirst(match.range(withName: "relative").length)
            guard match.range(withName: "relative").location != match.range.location || !(1...4 ~= before.reversed().prefix { $0.isLetter }.count) && !rest.hasPrefix(",") else { return nil }
        }
        var hours = Set([group("part"), group("halfFirst"), group("suffix", "suffixUnit", "half", "suffixSpoken")].compactMap { $0 }.map { words.hour(written, in: $0) })
        if let relative, words.evenings.contains(relative) { hours.insert(written < 12 ? written + 12 : written) }
        guard hours.count < 2, group("minute", "hourUnit") != nil || !hours.isEmpty || written > 12, let time = hours.first ?? written else { return nil }
        let weekday = group("weekday", "weekdayAfter").flatMap { words.weekdays[key($0)] ?? only(lookup($0, in: words.weekdays, abbreviations: false)) }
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

    var results: [ExtractedDate] = [], unclear: [Range<Int>] = []
    for regex in [words.dayFirst, words.timeFirst] {
        for match in regex.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            let range = match.range.location..<NSMaxRange(match.range)
            guard !results.contains(where: { $0.range.overlaps(range) }) else { continue }
            guard let date = resolve(match) else {
                if ["unclear", "at"].contains(where: { match.range(withName: $0).location != NSNotFound }) { unclear += ["dated", "calendar", "unclear", "hourSpoken"].compactMap { Range(match.range(withName: $0)) } }
                continue
            }
            results.append(ExtractedDate(range: range, date: date, format: .full(hasTime: true, hasDate: true)))
        }
    }
    return (results, unclear)
}
