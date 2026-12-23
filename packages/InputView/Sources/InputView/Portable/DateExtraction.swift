import Foundation

struct ExtractedDate {
    public enum Format {
        case relative
        case full(hasTime: Bool, hasDate: Bool)
    }

    let range: Range<Int>
    let date: Date
    let format: Format
}
func extractDates(from text: String, referenceDate: Date = Date()) -> [ExtractedDate] {
    var results = extractRelativeDates(from: text, referenceDate: referenceDate)
    #if canImport(Darwin)
    if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) {
        let nsRange = NSRange(location: 0, length: text.utf16.count)
        for match in detector.matches(in: text, options: [], range: nsRange) {
            guard let date = match.date, let swiftRange = Range(match.range, in: text) else { continue }
            let matchedText = String(text[swiftRange])
            let range = match.range.location ..< NSMaxRange(match.range)
            guard textContainsTime(matchedText), !results.contains(where: { $0.range.overlaps(range) }) else { continue }
            results.append(ExtractedDate(range: range, date: date, format: detectDateFormat(from: matchedText)))
        }
    }
    #else
    let dated = extractDatesWithTime(from: text, referenceDate: referenceDate)
    results = results.filter { result in !dated.contains { $0.range.overlaps(result.range) } } + dated
    #endif
    return results.sorted { $0.range.lowerBound < $1.range.lowerBound }
}
private func extractRelativeDates(from text: String, referenceDate: Date) -> [ExtractedDate] {
    var out: [ExtractedDate] = []
    let nsRange = NSRange(location: 0, length: text.utf16.count)

    let prefixWords = [
        "in", "after", "within",
        "через", "спустя", "праз", "празь", "за",
        "dans", "d'ici", "après",
        "en", "dentro de", "después de",
        "nach",
        "ichida", "keyin", "so‘ng", "song", "орқали", "кейин"
    ]

    let escapedPrefixes = prefixWords
        .sorted { $0.count > $1.count }
        .map { NSRegularExpression.escapedPattern(for: $0) }
        .joined(separator: "|")

    let numericAmount = #"(\d++(?:[.,]\d++)?+)\s*"#
    let patternA = #"(?:\b(?:\#(escapedPrefixes))\b)\s+\#(numericAmount)([[:alpha:]\p{M}.]++)(?!\w)"#

    let pastAmount = #"\d++(?:[.,]\d++)?+\h*+"#
    let pastBefore = #"\b(?:vor|hace|il y a)\h+(?:(?:etwa|ca\.?|rund|fast|über|unos|unas|casi|environ|presque)\h+)?\#(pastAmount)[[:alpha:]\p{M}]++(?:\.?\h+(?:und|y|et)\h+\#(pastAmount)[[:alpha:]\p{M}]++)?"#
    let pastLarger = #"(?:\#(pastAmount)(?!min|мин|хв|daq|se[ck]|сек)(?:[[:alpha:]\p{M}]{1,3}+\.|[[:alpha:]\p{M}]++),?\h+(?:(?:and|e|i|и|і|й|та|va)\h+)?){0,3}"#
    let pastAgo = #"(?:ago|назад|таму|temu|fa|atrás|oldin|avval|burun|тому(?!,?\h+(?:[кх]то|що)\b))\b"#
    let patternB = #"\#(pastBefore)|(?<!\S)\#(pastLarger)\#(pastAmount)(?!(?:минут|часа|часов|дня|дней)\h+тому\h+(?!назад))[[:alpha:]\p{M}]++\.?\h+\#(pastAgo)|(?<!\S)\#(numericAmount)([[:alpha:]\p{M}]{1,12}(?!\.[\d_])\.?)\b"#

    let articles = ["a", "an", "one", "einer", "eine", "einem", "un", "une", "una", "uno"]
    let escapedArticles = articles.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
    let patternC = #"(?:\b(?:\#(escapedPrefixes))\b)\s+(?:(?:\#(escapedArticles))\s+)?([[:alpha:]\p{M}]{2,15})\b"#

    let writtenNumbers: [String: Double] = [
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5,
        "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
        "eleven": 11, "twelve": 12, "fifteen": 15, "twenty": 20, "thirty": 30,
        "half": 0.5,
        "один": 1, "одну": 1, "одного": 1, "одной": 1,
        "два": 2, "две": 2, "двух": 2,
        "три": 3, "трёх": 3, "трех": 3,
        "четыре": 4, "четырёх": 4, "четырех": 4,
        "пять": 5, "пяти": 5,
        "шесть": 6, "шести": 6,
        "семь": 7, "семи": 7,
        "восемь": 8, "восьми": 8,
        "девять": 9, "девяти": 9,
        "десять": 10, "десяти": 10,
        "пол": 0.5, "полчаса": 0.5,
        "eins": 1, "zwei": 2, "drei": 3, "vier": 4, "fünf": 5,
        "sechs": 6, "sieben": 7, "acht": 8, "neun": 9, "zehn": 10,
        "un": 1, "deux": 2, "trois": 3, "quatre": 4, "cinq": 5,
        "sept": 7, "huit": 8, "neuf": 9, "dix": 10,
    ]
    let writtenNumberWords = writtenNumbers.keys.sorted { $0.count > $1.count }
    let escapedWrittenNumbers = writtenNumberWords.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")

    let patternE = #"(?:\b(?:\#(escapedPrefixes))\b)\s+(\#(escapedWrittenNumbers))\s+([[:alpha:]\p{M}]{2,15})\b"#

    func parseNumber(_ s: String) -> Double? {
        Double(s.replacingOccurrences(of: ",", with: "."))
    }

    func unitFromToken(_ token: String) -> RelativeUnit? {
        let t = token
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            .lowercased()

        return relativeUnits[t]
    }

    func add(_ value: Double, unit: RelativeUnit, to date: Date) -> Date {
        switch unit {
        case .seconds: return date.addingTimeInterval(value)
        case .minutes: return date.addingTimeInterval(value * 60)
        case .hours:   return date.addingTimeInterval(value * 3600)
        case .days:    return date.addingTimeInterval(value * 86400)
        case .weeks:   return date.addingTimeInterval(value * 604800)
        case .months:
            let months = Int(min(value.rounded(), 1_000_000))
            return Calendar.current.date(byAdding: .month, value: months, to: date) ?? date
        }
    }

    let patterns: [(String, (String) -> Double?)] = [
        (patternA, parseNumber), (patternB, parseNumber), (patternE, { writtenNumbers[$0.lowercased()] }), (patternC, { _ in 1 }),
    ]
    for (pattern, number) in patterns {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
        for m in regex.matches(in: text, options: [], range: nsRange) {
            guard let fullRange = Range(m.range, in: text),
                  let numberRange = Range(m.range(at: 1), in: text),
                  let unitRange = Range(m.range(at: m.numberOfRanges - 1), in: text),
                  let value = number(String(text[numberRange])),
                  let unit = unitFromToken(String(text[unitRange])) else { continue }
            if unit == .days {
                let label = text[numberRange.lowerBound..<unitRange.upperBound].trimmingCharacters(in: CharacterSet(charactersIn: "."))
                if label == "2D" || label == "3D" { continue }
            }

            let start = text.utf16.distance(from: text.startIndex, to: fullRange.lowerBound)
            let end   = text.utf16.distance(from: text.startIndex, to: fullRange.upperBound)
            let r = start..<end

            if out.contains(where: { $0.range.overlaps(r) }) { continue }

            out.append(ExtractedDate(range: r, date: add(value, unit: unit, to: referenceDate), format: .relative))
        }
    }

    let nextMonthPatterns = [
        #"(в\s+)?следующ[а-я]*\s+месяц[а-я]*(\s+(\d{1,2})\s*(числа|го)?)?"#,
        #"next\s+month(\s+on\s+(the\s+)?(\d{1,2})(st|nd|rd|th)?)?"#,
    ]

    for pattern in nextMonthPatterns {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { continue }
        for m in regex.matches(in: text, options: [], range: nsRange) {
            guard let fullRange = Range(m.range, in: text) else { continue }

            let start = text.utf16.distance(from: text.startIndex, to: fullRange.lowerBound)
            let end = text.utf16.distance(from: text.startIndex, to: fullRange.upperBound)
            let r = start..<end

            if out.contains(where: { $0.range.overlaps(r) }) { continue }

            var dayOfMonth = 1
            if m.numberOfRanges >= 4, let dayRange = Range(m.range(at: 3), in: text) {
                if let day = Int(text[dayRange]) {
                    dayOfMonth = min(max(day, 1), 31)
                }
            }

            var components = Calendar.current.dateComponents([.year, .month], from: referenceDate)
            components.month! += 1
            components.day = 1
            if let firstOfMonth = Calendar.current.date(from: components), let days = Calendar.current.range(of: .day, in: .month, for: firstOfMonth) {
                dayOfMonth = min(dayOfMonth, days.count)
            }
            components.day = dayOfMonth
            components.hour = 12
            components.minute = 0

            if let date = Calendar.current.date(from: components) {
                out.append(ExtractedDate(range: r, date: date, format: .full(hasTime: true, hasDate: true)))
            }
        }
    }

    out.sort { $0.range.count > $1.range.count }
    var filtered: [ExtractedDate] = []
    for item in out {
        if !filtered.contains(where: { $0.range.overlaps(item.range) }) {
            filtered.append(item)
        }
    }
    filtered.sort { $0.range.lowerBound < $1.range.lowerBound }
    return filtered
}
private enum RelativeUnit {
    case seconds, minutes, hours, days, weeks, months
}
private let relativeUnits: [String: RelativeUnit] = {
    let russianFeminine = "а у ы е ой ам ами ах"
    let uzbek = "- da dan ga gacha lar larda lardan lik"
    let units: [(RelativeUnit, [(stem: String, endings: String)])] = [
        (.seconds, [
            ("s", "- ec ecs econd econds econde econdes econdo econdi"), ("sek", "- unde unden und unda undy undę under"),
            ("сек", "-"), ("секунд", "- " + russianFeminine), ("секундоч", "ка ку ки ек"), ("сэкунд", "- а у ы"), ("soniya", uzbek),
        ]),
        (.minutes, [
            ("m", "- in ins"), ("minut", "- e es en o os i a y ę er"),
            ("мин", "-"), ("минут", "- " + russianFeminine), ("минут", "ка ку ки ок"), ("минуточ", "ка ку ки ек"),
            ("хв", "- илина илину илини илин илині илинку илинки іліна іліну іліны ілін"),
            ("мiн", "-"), ("мін", "- ута уту ути ут"), ("daq", "-"), ("daqiqa", uzbek),
        ]),
        (.hours, [
            ("h", "- r rs our ours"), ("hora", "- s"), ("heure", "- s"), ("stunde", "- n"), ("std", "- n"),
            ("час", "- а у е ом ы ов ам ами ах ик ика иков ок очек"),
            ("годин", "- а у и і ою ку ки"), ("гадзін", "- а у ы е"), ("soat", uzbek),
        ]),
        (.days, [
            ("d", "- ay ays ía ías ias"), ("tag", "- e en es"), ("jour", "- s"),
            ("д", "ень ня ню нём нем не ни ней ням нями нях н ні нi нів зень зён"), ("kun", uzbek),
        ]),
        (.weeks, [
            ("w", "- eek eeks oche ochen"), ("semaine", "- s"), ("semana", "- s"),
            ("нед", "- еля елю ели еле елей ель елям елями елях елька ельку ельки елек"),
            ("тиж", "- день ня ню нем ні нів"), ("тыд", "зень ня ні няў"), ("hafta", uzbek),
        ]),
        (.months, [
            ("month", "- s"), ("monat", "- e en s"), ("mois", "-"), ("mes", "- es e i ec eca ece eci ecu"),
            ("мес", "-"), ("месяц", "- а у ем е ы ев ам ами ах аў"), ("міс", "-"), ("місяц", "- ь я ю і ів ем"), ("oy", uzbek),
        ]),
    ]
    var result: [String: RelativeUnit] = [:]
    for (unit, words) in units {
        for word in words {
            for ending in word.endings.split(separator: " ") {
                result[word.stem + (ending == "-" ? "" : ending)] = unit
            }
        }
    }
    return result
}()
private func textContainsTime(_ text: String) -> Bool {
    let lowercased = text.lowercased()
    let timePatterns = [
        #"\d{1,2}:\d{2}"#,
        #"\d{1,2}\s*(am|pm)"#,
        #"\d{1,2}\s*(ч|час)"#,
        #"\bв\s+\d{1,2}"#,
        #"\bat\s+\d{1,2}"#,
    ]
    return timePatterns.contains { pattern in
        (try? NSRegularExpression(pattern: pattern, options: .caseInsensitive))?.firstMatch(in: lowercased, range: NSRange(location: 0, length: lowercased.utf16.count)) != nil
    }
}
private func detectDateFormat(from text: String) -> ExtractedDate.Format {
    let lowercased = text.lowercased()

    let timePatterns = [
        #"\d{1,2}:\d{2}"#,
        #"\d{1,2}\s*(am|pm)"#,
        #"\d{1,2}\s*(ч|час)"#,
        #"\bв\s+\d{1,2}\b"#,
        #"\bat\s+\d{1,2}\b"#,
        #"\d{1,2}\s*(утра|вечера|ночи|дня)"#,
        #"\d{1,2}\s*(morning|evening|night)"#,
    ]
    let hasTime = timePatterns.contains { pattern in
        (try? NSRegularExpression(pattern: pattern, options: .caseInsensitive))?.firstMatch(in: lowercased, range: NSRange(location: 0, length: lowercased.utf16.count)) != nil
    }

    let datePatterns = [
        #"\d{1,2}[./]\d{1,2}[./]\d{2,4}"#,
        #"\d{1,2}[./]\d{1,2}"#,
        #"(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\s+\d{1,2}"#,
        #"\d{1,2}\s+(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)"#,
        #"(янв|фев|мар|апр|ма[йя]|июн|июл|авг|сен|окт|ноя|дек)[а-я]*\s+\d{1,2}"#,
        #"\d{1,2}\s+(янв|фев|мар|апр|ма[йя]|июн|июл|авг|сен|окт|ноя|дек)"#,
    ]
    let hasExplicitDate = datePatterns.contains { pattern in
        (try? NSRegularExpression(pattern: pattern, options: .caseInsensitive))?.firstMatch(in: lowercased, range: NSRange(location: 0, length: lowercased.utf16.count)) != nil
    }

    if hasTime || hasExplicitDate {
        return .full(hasTime: hasTime, hasDate: hasExplicitDate)
    }

    return .relative
}
private extension Range where Bound == Int {
    var count: Int { upperBound - lowerBound }
}
