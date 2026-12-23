#if !canImport(Darwin)
import Foundation

private let weekdays = [
    ["sunday", "воскресенье"], ["monday", "понедельник"], ["tuesday", "вторник"], ["wednesday", "среду", "среда"],
    ["thursday", "четверг"], ["friday", "пятницу", "пятница"], ["saturday", "субботу", "суббота"],
]
private let months = [
    ["january", "jan", "января", "янв"], ["february", "feb", "февраля", "фев"], ["march", "mar", "марта", "мар"], ["april", "apr", "апреля", "апр"],
    ["may", "мая"], ["june", "jun", "июня", "июн"], ["july", "jul", "июля", "июл"], ["august", "aug", "августа", "авг"],
    ["september", "sept", "sep", "сентября", "сент", "сен"], ["october", "oct", "октября", "окт"], ["november", "nov", "ноября", "нояб", "ноя"], ["december", "dec", "декабря", "дек"],
]
private let relativeDays = ["day after tomorrow": 2, "tomorrow": 1, "today": 0, "tonight": 0, "yesterday": -1, "послезавтра": 2, "завтра": 1, "сегодня": 0, "вчера": -1, "позавчера": -2]

private func alternatives(_ words: [String]) -> String {
    words.sorted { ($0.count, $0) > ($1.count, $1) }.map { $0.replacingOccurrences(of: " ", with: #"\h{1,3}"#) }.joined(separator: "|")
}

private struct DatePatterns {
    let dayFirst, timeFirst: NSRegularExpression
    let calendar: [(regex: NSRegularExpression, order: [Character])]

    static let shared = try? DatePatterns()

    init() throws {
        let month = "(?:" + alternatives(months.flatMap { $0 }) + #")\b\.?"#
        let year = #"(?:,?\h{1,3}(?:19|20)[0-9]{2}(?![0-9:])(?:\h?(?:года|г\.|г\b))?)?+"#
        let written = #"[0-9]{1,2}(?:st|nd|rd|th|-?го)?\h{1,3}(?:of\h{1,3})?"# + month + year
        let monthFirst = month + #"\h{1,3}[0-9]{1,2}+(?![:.][0-9])(?:st|nd|rd|th)?"# + year
        let numbers = #"(?:19|20)[0-9]{2}-[0-9]{2}-[0-9]{2}|[0-9]{1,2}\.[0-9]{1,2}\.(?:(?:19|20)[0-9]{2}|[0-9]{2})(?![0-9])|[0-9]{1,2}/[0-9]{1,2}/(?:19|20)[0-9]{2}|(?<=^|\n)[0-9]{2}\.[0-9]{2}(?![.0-9])"#
        let dated = "(?:\(written)|\(monthFirst)|\(numbers))"
        let day = #"(?:(?<weekday>"# + alternatives(weekdays.flatMap { $0 }) + #")\b(?:\h?,?\h{1,3}(?<dated>"# + dated + "))?+|(?<calendar>" + dated + ")|(?<relative>" + alternatives(Array(relativeDays.keys)) + #")\b)(?:\h{1,3}(?<part>morning|afternoon|evening|night|утром|дн[её]м|вечером)\b)?+"#
        let half = #"[ap]m\b|[ap]\.\h?m\b\.?"#
        let suffix = #"(?:\h{0,3}(?:in\h{1,3}the\h{1,3}|at\h{1,3})?(?<suffix>"# + half + #"|morning\b|afternoon\b|evening\b|night\b|утра\b|утром\b|дня\b|дн[её]м\b|вечера\b|вечером\b|ночи\b|ночью\b))"#
        let clock = #"(?<hour>[0-9]{1,2}+):(?<minute>[0-5][0-9])"# + suffix + "?+"
        let halfClock = #"(?<hourHalf>[0-9]{1,2}+)\h{0,3}(?<half>"# + half + ")"
        let spoken = #"(?<hourSpoken>[0-9]{1,2}+)(?:(?<=\bв\h{1,3}[0-9]{1,2})\.(?<minuteSpoken>[0-5][0-9])(?!\h*раз))?+(?:\h{0,3}(?:часов|часа|час|ч)\b\.?)?+(?!\h{1,3}[0-9])(?:\h{1,3}(?:in\h{1,3}the\h{1,3}|at\h{1,3})?(?<suffixSpoken>morning|afternoon|evening|night|утра|дня|вечера|ночи)\b)?+"#
        let start = #"(?<![\p{L}\p{M}\p{N}_@#$€£₽/.:+-])(?<![0-9]\h?[-–—]\h?)"#
        let zone = #"utc|gmt|msk|мск|(?:[ecmp]|ak|h|b|i|j|k|ce|ee|we|ae|ac)[sd]?t|cest|eest|aest|aedt|[+-][0-9]|\p{L}+\h{1,3}time\b|по\h{1,3}(?:\p{L}+му|москве|киеву|минску|мск|utc|gmt)"#
        let end = #"(?![\p{L}\p{M}\p{N}_%])(?!\h*[-–—]\h*[0-9])(?![.:,/][0-9])(?!\h*\(?(?:"# + zone + #")(?!\p{L}))"#
        let skipped = #"(?<!\b(?:next|last|past|previous|every|each|прошл\p{L}{2}|прошедш\p{L}{2}|следующ\p{L}{2}|кажд\p{L}{2})\h)"#
        let sentenceEnd = #"(?=\h*(?:$|[\r\n,.!?;)…]))"#
        dayFirst = try Self.regex(start + skipped + #"(?<![0-9]:[0-5][0-9]\h)"# + day + #"(?:\h?,)?\h{1,3}(?:(?:at|@|в)\h{1,3})?(?:"# + clock + "|" + halfClock + #"|(?<=\b(?:at|в)\h{1,3})"# + spoken + "(?:(?<=\\p{L}|\\.|\\.[0-9]{2})|" + sentenceEnd + "))" + end)
        timeFirst = try Self.regex(start + #"(?<!\b(?:to|till|until|and|or|до|по|и|или)\h)(?:"# + clock + "|" + halfClock + #")(?:\h?,)?\h{1,3}(?:(?:on|в|во)\h{1,3})?"# + day + end)
        calendar = try [
            (#"^([0-9]+)[^0-9]*?("# + month + ")(?:[^0-9]+([0-9]{4}))?", ["d", "m", "y"]), ("^(" + month + ")[^0-9]*([0-9]+)(?:[^0-9]+([0-9]{4}))?", ["m", "d", "y"]),
            ("^([0-9]{4})-([0-9]+)-([0-9]+)", ["y", "m", "d"]), (#"^([0-9]+)\.([0-9]+)(?:\.([0-9]+))?"#, ["d", "m", "y"]), ("^([0-9]+)/([0-9]+)/([0-9]+)", ["d", "m", "y"]),
        ].map { (try Self.regex($0.0), $0.1) }
    }

    private static func regex(_ pattern: String) throws -> NSRegularExpression { try NSRegularExpression(pattern: pattern, options: .caseInsensitive) }
}

private func hour(_ hour: Int, in part: String) -> Int? {
    let afternoon: ClosedRange<Int>
    switch part {
    case "am": return 1...12 ~= hour ? hour % 12 : nil
    case "pm": return 1...12 ~= hour ? hour % 12 + 12 : nil
    case "morning", "утра", "утром": return 4...11 ~= hour ? hour : nil
    case "ночи", "ночью": return 1...4 ~= hour ? hour : nil
    case "afternoon", "дня", "днём", "днем": if hour == 12 { return 12 }; afternoon = 1...5
    case "night": afternoon = 8...11
    default: afternoon = 4...11
    }
    return afternoon ~= hour ? hour + 12 : afternoon ~= hour - 12 ? hour : nil
}

func extractDatesWithTime(from text: String, referenceDate: Date) -> [ExtractedDate] {
    guard let patterns = DatePatterns.shared, text.utf8.contains(where: { 48...57 ~= $0 }) else { return [] }
    let source = text as NSString
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .current

    func moment(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date? {
        let wanted = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)
        return calendar.date(from: wanted).flatMap { calendar.dateComponents([.year, .month, .day, .hour, .minute], from: $0) == wanted ? $0 : nil }
    }

    func calendarDate(_ text: String, hour: Int, minute: Int) -> Date? {
        for (regex, order) in patterns.calendar {
            guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: text.utf16.count)) else { continue }
            var fields: [Character: Int] = [:]
            for (index, field) in order.enumerated() where match.range(at: index + 1).location != NSNotFound {
                let word = (text as NSString).substring(with: match.range(at: index + 1))
                fields[field] = Int(word) ?? months.firstIndex { $0.contains(word.trimmingCharacters(in: ["."])) }.map { $0 + 1 }
            }
            guard var day = fields["d"], var month = fields["m"] else { return nil }
            if text.contains("/"), day != month {
                guard max(day, month) > 12 else { return nil }
                (day, month) = (max(day, month), min(day, month))
            }
            if let year = fields["y"] { return moment(year < 100 ? year + 2000 : year, month, day, hour, minute) }
            let year = calendar.component(.year, from: referenceDate)
            return (year - 1...year + 1).lazy.compactMap { moment($0, month, day, hour, minute) }.first { $0 > referenceDate.addingTimeInterval(-31 * 86400) }
        }
        return nil
    }

    func resolve(_ match: NSTextCheckingResult) -> Date? {
        func group(_ names: String...) -> String? {
            names.lazy.map { match.range(withName: $0) }.first { $0.location != NSNotFound }.map { source.substring(with: $0).lowercased() }
        }
        guard let written = group("hour", "hourHalf", "hourSpoken").flatMap({ Int($0) }), 0...23 ~= written else { return nil }
        let minute = group("minute", "minuteSpoken").flatMap { Int($0) }
        let relative = group("relative").map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        let suffix = group("suffix", "half", "suffixSpoken").map { $0.filter(\.isLetter) }
        let parts = [group("part"), relative == "tonight" ? "evening" : nil, suffix].compactMap { $0 }
        let hours = Set(parts.map { hour(written, in: $0) })
        guard hours.count < 2, minute != nil || !parts.isEmpty || written > 12, let time = hours.first ?? written else { return nil }
        let weekday = group("weekday").flatMap { name in weekdays.firstIndex { $0.contains(name) } }
        if let dated = group("dated", "calendar") {
            guard let date = calendarDate(dated, hour: time, minute: minute ?? 0) else { return nil }
            return weekday == nil || weekday == calendar.component(.weekday, from: date) - 1 ? date : nil
        }
        func date(after days: Int) -> Date? {
            guard let day = calendar.date(byAdding: .day, value: days, to: referenceDate) else { return nil }
            let fields = calendar.dateComponents([.year, .month, .day], from: day)
            return moment(fields.year!, fields.month!, fields.day!, time, minute ?? 0)
        }
        if let relative { return relativeDays[relative].flatMap { date(after: $0) } }
        guard let weekday else { return nil }
        let days = (weekday + 8 - calendar.component(.weekday, from: referenceDate)) % 7
        return date(after: days).flatMap { $0 > referenceDate ? $0 : date(after: days + 7) }
    }

    var results: [ExtractedDate] = []
    for regex in [patterns.dayFirst, patterns.timeFirst] {
        for match in regex.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            let range = match.range.location..<NSMaxRange(match.range)
            guard !results.contains(where: { $0.range.overlaps(range) }), let date = resolve(match) else { continue }
            results.append(ExtractedDate(range: range, date: date, format: .full(hasTime: true, hasDate: true)))
        }
    }
    return results
}
#endif
