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

enum RelativeUnit: CaseIterable {
    case seconds, minutes, hours, days, weeks, months
}

func key(_ text: String) -> String { text.lowercased().filter { $0.isLetter && $0 != "ʼ" } }
func escaped(_ text: some StringProtocol) -> String { NSRegularExpression.escapedPattern(for: String(text)).replacingOccurrences(of: " ", with: #"\h{1,3}"#).replacingOccurrences(of: "['’ʼ]", with: "['’ʼ]", options: .regularExpression) }
func alternatives(_ forms: some Sequence<String>, _ pattern: (String) -> String = { escaped($0) }) -> String {
    let forms = Set(forms.filter { !$0.isEmpty }).sorted { ($0.count, $0) > ($1.count, $1) }
    return forms.isEmpty ? "(?!)" : "(?:" + forms.map(pattern).joined(separator: "|") + ")"
}
func inflected(_ form: String) -> String { form.count < 3 ? escaped(form) : escaped(form.dropLast()) + #"\p{L}{0,3}"# }
func only<Value: Hashable>(_ values: [Value]) -> Value? { Set(values).count == 1 ? values.first : nil }
func lookup<Value>(_ word: String, in table: [String: Value], abbreviations: Bool) -> [Value] {
    let word = key(word)
    return table.filter { form, _ in word == form || (abbreviations ? word.count >= 3 && form.hasPrefix(word) : form.count >= 3 && word.hasPrefix(form.dropLast()) && word.count <= form.count + 2) }.map(\.value)
}
private func words(_ tokens: some Sequence<String>) -> String { tokens.map { $0.trimmingCharacters(in: CharacterSet.letters.inverted) }.filter { !$0.isEmpty }.joined(separator: " ") }
private func stemmed(_ phrase: String) -> String {
    let words = phrase.split(whereSeparator: \.isWhitespace).map(String.init)
    return words.enumerated().map { index, word in
        let pattern = word.count < 4 ? escaped(word) : escaped(word.prefix(max(4, word.count - 3))) + #"\p{L}{0,4}"#
        return index == words.count - 1 ? pattern : word.count < 3 ? "(?:" + pattern + #"\h+)?"# : pattern + #"\h+"#
    }.joined()
}

func wordsBeforeTime(_ formatter: DateFormatter, _ sample: Date) -> [String] {
    let styled = [(DateFormatter.Style.long, DateFormatter.Style.none), (.none, .short), (.long, .short)].map { styles in
        (formatter.dateStyle, formatter.timeStyle) = styles
        return formatter.string(from: sample)
    }
    guard styled[2].hasPrefix(styled[0]), styled[2].hasSuffix(styled[1]) else { return [] }
    return styled[2].dropFirst(styled[0].count).dropLast(styled[1].count).split { !$0.isLetter }.map { $0.lowercased() }
}

struct DateLexicon {
    fileprivate enum Amount { case digits, spelled, one }
    fileprivate var units: [String: RelativeUnit] = [:], numbers: [String: Double] = [:]
    fileprivate var relative: [(regex: NSRegularExpression, amount: Amount)] = [], nextMonth: NSRegularExpression?
    #if canImport(Darwin)
    fileprivate var time, date: NSRegularExpression?
    #endif

    init(languages: [String], future: [RelativeUnit: [String]] = [:], past: [RelativeUnit: [String]] = [:]) {
        let locales = languages.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.map(Locale.init(identifier:))
        var sources = locales.map { _ in [RelativeUnit: [(phrase: String, future: Bool)]]() }, named: [String] = [], spelled: [String] = [], years = Set<String>()
        sources.append(future.mapValues { $0.map { ($0, true) } }.merging(past.mapValues { $0.map { ($0, false) } }, uniquingKeysWith: +))
        for (index, locale) in locales.enumerated() {
            let formatter = NumberFormatter()
            (formatter.locale, formatter.numberStyle) = (locale, .spellOut)
            for count in Array(1...12) + [15, 20, 30] {
                guard let word = formatter.string(from: count as NSNumber)?.lowercased(), !word.contains(where: \.isWhitespace) else { continue }
                (spelled, numbers[key(word)]) = (spelled + [word], numbers[key(word)] ?? Double(count))
            }
            guard #available(macOS 12, *) else { continue }
            var calendar = Calendar(identifier: .gregorian)
            calendar.locale = locale
            let now = Date(), styles = [Date.RelativeFormatStyle.UnitsStyle.wide, .abbreviated, .narrow].map { Date.RelativeFormatStyle(presentation: .numeric, unitsStyle: $0, locale: locale, calendar: calendar) }
            named += calendar.date(byAdding: .month, value: 1, to: now).map { [Date.RelativeFormatStyle(presentation: .named, unitsStyle: .wide, locale: locale, calendar: calendar).format($0).lowercased()] } ?? []
            for (unit, component, limit) in zip(RelativeUnit.allCases.map(Optional.some) + [nil], [(Calendar.Component.second, 60), (.minute, 60), (.hour, 24), (.day, 7), (.weekOfYear, 4), (.month, 12), (.year, 100)]).map({ ($0, $1.0, $1.1) }) {
                for count in [1, 2, 3, 5, 11, 21, 22] where count < limit {
                    for sign in [1, -1] {
                        guard let moment = calendar.date(byAdding: component, value: sign * count, to: now)?.addingTimeInterval(Double(sign) / 2) else { continue }
                        for phrase in styles.map({ $0.format(moment) }) where phrase.compactMap(\.wholeNumberValue).reduce(0, { $0 * 10 + $1 }) == count {
                            if let unit { sources[index][unit, default: []].append((phrase, sign > 0)) } else { years.formUnion(phrase.lowercased().split { !$0.isLetter }.map(String.init)) }
                        }
                    }
                }
            }
        }
        var prefixes = Set<String>(), before = Set<String>(), larger = Set<String>(), ago = sources.map { _ in (units: Set<String>(), markers: Set<String>()) }
        for unit in RelativeUnit.allCases {
            for (group, source) in sources.enumerated() {
                for (phrase, isFuture) in source[unit] ?? [] {
                    let tokens = phrase.lowercased().split(whereSeparator: \.isWhitespace).map(String.init), numbered = tokens.firstIndex { $0.contains(where: \.isNumber) }
                    let glued = numbered.map { String(tokens[$0].drop { !$0.isLetter }) } ?? ""
                    let at = numbered.map { glued.isEmpty ? $0 + 1 : $0 } ?? tokens.count - 1, spoken = numbered == nil && tokens.count > 2 ? tokens.count - 2 : nil
                    guard tokens.indices.contains(at) else { continue }
                    let form = words([glued.isEmpty ? tokens[at] : glued]), lead = words(tokens[..<(numbered ?? spoken ?? at)]), tail = words(tokens[(at + 1)...])
                    guard !form.isEmpty, !years.contains(form), units[form, default: unit] == unit else { continue }
                    units[form] = unit
                    if unit == .hours || unit == .days || unit == .weeks || unit == .months { larger.insert(form) }
                    if isFuture, !lead.isEmpty { prefixes.insert(lead) }
                    if isFuture, let spoken { (spelled, numbers[key(tokens[spoken])]) = (spelled + [tokens[spoken]], 1) }
                    if !isFuture, !lead.isEmpty { before.insert(lead) }
                    if !isFuture, !tail.isEmpty { (ago[group].units, ago[group].markers) = (ago[group].units.union([form]), ago[group].markers.union([tail])) }
                }
            }
        }
        let prefix = #"\b"# + alternatives(prefixes) + #"\b\s+"#, amount = #"(\d++(?:[.,]\d++)?+)\s*"#, past = #"\d++(?:[.,]\d++)?+\h*+"#, word = #"[[:alpha:]\p{M}]++"#
        let pastBefore = #"\b"# + alternatives(before) + #"\h+(?:[\p{L}\p{M}]+\.?\h+)?"# + past + word + #"(?:\.?\h+\p{L}{1,3}\h+"# + past + word + ")?"
        let pastLarger = "(?:" + past + "(?:" + alternatives(larger.filter { $0.count < 4 }) + #"\.|"# + alternatives(larger) + #"(?![\p{L}\p{M}])),?\h+(?:\p{L}{1,3}\h+)?){0,3}"#
        let pastAgo = alternatives(ago.filter { !$0.markers.isEmpty }.map { alternatives($0.units) + #"\.?\h+(?:[\p{L}\p{M}]+\h+)?"# + alternatives($0.markers) }, { $0 }) + #"(?![\p{L}\p{M}])"#
        relative = [
            (prefix + amount + #"([[:alpha:]\p{M}.]++)(?!\w)"#, .digits),
            (pastBefore + #"|(?<!\S)"# + pastLarger + past + pastAgo + #"|(?<!\S)"# + amount + #"([[:alpha:]\p{M}]{1,12}(?!\.[\d_])\.?)\b"#, .digits),
            (prefix + "(" + alternatives(spelled, inflected) + #")\s+([[:alpha:]\p{M}]{2,15})\b"#, .spelled), (prefix + #"([[:alpha:]\p{M}]{2,15})\b"#, .one),
        ].compactMap { pattern, amount in (try? NSRegularExpression(pattern: pattern, options: .caseInsensitive)).map { ($0, amount) } }
        nextMonth = try? NSRegularExpression(pattern: #"(?<!\p{L})"# + alternatives(named, stemmed) + #"(?:\h+(?:(?:\p{L}{1,3}\h+){1,2}(\d{1,2})(?:-?\p{L}{1,2}(?!\p{L}))?|(\d{1,2})\h?-?\p{L}{1,5}(?!\p{L})))?"#, options: .caseInsensitive)
        #if canImport(Darwin)
        var (at, periods, clocks, months) = ([String](), [String](), [String](), [String]())
        for locale in locales {
            var calendar = Calendar(identifier: .gregorian)
            let formatter = DateFormatter(), sample = Date(timeIntervalSince1970: 1_798_219_800)
            (calendar.locale, formatter.locale, formatter.timeZone, calendar.timeZone) = (locale, locale, TimeZone(secondsFromGMT: 0), TimeZone(secondsFromGMT: 0)!)
            at += wordsBeforeTime(formatter, sample)
            formatter.dateFormat = "BBBB"
            periods += (0..<24).compactMap { hour in calendar.date(byAdding: .hour, value: hour, to: sample).flatMap { formatter.string(from: $0).lowercased().split { !$0.isLetter }.last.map(String.init) } }
            clocks += [formatter.amSymbol, formatter.pmSymbol].map { $0.lowercased() }
            months += (calendar.monthSymbols + calendar.shortMonthSymbols + calendar.standaloneMonthSymbols + calendar.shortStandaloneMonthSymbols).map { String($0.lowercased().prefix(3)) }
        }
        let month = alternatives(months)
        time = try? NSRegularExpression(pattern: #"[0-9]{1,2}:[0-9]{2}|[0-9]{1,2}\s*"# + alternatives(clocks + periods + units.filter { $0.value == .hours }.map(\.key)) + #"(?!\p{L})|\b"# + alternatives(at) + #"\s+[0-9]{1,2}\b"#, options: .caseInsensitive)
        date = try? NSRegularExpression(pattern: #"[0-9]{1,2}[./][0-9]{1,2}|"# + month + #"\p{L}*\.?\s+[0-9]{1,2}|[0-9]{1,2}\.?\s+"# + month, options: .caseInsensitive)
        #endif
    }
}

func extractDates(from text: String, referenceDate: Date = Date(), words: DateLexicon) -> [ExtractedDate] {
    var results = extractRelativeDates(from: text, referenceDate: referenceDate, words: words)
    #if canImport(Darwin)
    if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) {
        func found(_ regex: NSRegularExpression?, in text: String) -> Bool { regex?.firstMatch(in: text, range: NSRange(location: 0, length: text.utf16.count)) != nil }
        for match in detector.matches(in: text, options: [], range: NSRange(location: 0, length: text.utf16.count)) {
            guard let date = match.date, let swiftRange = Range(match.range, in: text) else { continue }
            let matchedText = String(text[swiftRange]), range = match.range.location ..< NSMaxRange(match.range)
            guard found(words.time, in: matchedText), !results.contains(where: { $0.range.overlaps(range) }) else { continue }
            results.append(ExtractedDate(range: range, date: date, format: .full(hasTime: true, hasDate: found(words.date, in: matchedText))))
        }
    }
    #endif
    return results.sorted { $0.range.lowerBound < $1.range.lowerBound }
}
private func extractRelativeDates(from text: String, referenceDate: Date, words: DateLexicon) -> [ExtractedDate] {
    var out: [ExtractedDate] = []
    let nsRange = NSRange(location: 0, length: text.utf16.count), calendar = Calendar.current
    func add(_ value: Double, unit: RelativeUnit) -> Date {
        let seconds: [RelativeUnit: Double] = [.seconds: 1, .minutes: 60, .hours: 3600, .days: 86400, .weeks: 604800]
        return seconds[unit].map { referenceDate.addingTimeInterval(value * $0) } ?? calendar.date(byAdding: .month, value: Int(min(value.rounded(), 1_000_000)), to: referenceDate) ?? referenceDate
    }
    func append(_ match: NSTextCheckingResult, _ date: Date?, _ format: ExtractedDate.Format) {
        let range = match.range.location ..< NSMaxRange(match.range)
        if let date, !out.contains(where: { $0.range.overlaps(range) }) { out.append(ExtractedDate(range: range, date: date, format: format)) }
    }
    for (regex, amount) in words.relative {
        for m in regex.matches(in: text, options: [], range: nsRange) {
            guard let numberRange = Range(m.range(at: 1), in: text), let unitRange = Range(m.range(at: m.numberOfRanges - 1), in: text),
                  let value = amount == .one ? 1 : amount == .digits ? Double(text[numberRange].replacingOccurrences(of: ",", with: ".")) : only(lookup(String(text[numberRange]), in: words.numbers, abbreviations: false)),
                  let unit = words.units[text[unitRange].trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()],
                  unit != .days || !["2D", "3D"].contains(text[numberRange.lowerBound..<unitRange.upperBound].trimmingCharacters(in: CharacterSet(charactersIn: "."))) else { continue }
            append(m, add(value, unit: unit), .relative)
        }
    }
    for m in words.nextMonth?.matches(in: text, options: [], range: nsRange) ?? [] {
        var components = calendar.dateComponents([.year, .month], from: referenceDate)
        components.month! += 1
        components.day = 1
        let length = calendar.date(from: components).flatMap { calendar.range(of: .day, in: .month, for: $0)?.count } ?? 31
        let day = [1, 2].lazy.compactMap { Range(m.range(at: $0), in: text) }.first.flatMap { Int(text[$0]) } ?? 1
        (components.day, components.hour, components.minute) = (min(max(day, 1), 31, length), 12, 0)
        append(m, calendar.date(from: components), .full(hasTime: true, hasDate: true))
    }
    return out.sorted { $0.range.count > $1.range.count }.reduce(into: [ExtractedDate]()) { kept, item in if !kept.contains(where: { $0.range.overlaps(item.range) }) { kept.append(item) } }.sorted { $0.range.lowerBound < $1.range.lowerBound }
}
private extension Range where Bound == Int {
    var count: Int { upperBound - lowerBound }
}
