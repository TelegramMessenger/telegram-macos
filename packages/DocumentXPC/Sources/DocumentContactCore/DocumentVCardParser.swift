import DocumentRecords
import Foundation

public enum DocumentVCardParser {
    private typealias RankedItem = (rank: Int, item: DocumentContactSource.Item)
    public static func sources(_ data: Data) -> [DocumentContactSource]? {
        guard let text = decode(data) else { return nil }
        return cards(in: text)
    }

    public static func contact(_ data: Data, formatPhone: (String) -> String?) -> DocumentContact? {
        guard !data.isEmpty, data.count <= DocumentLimits.maximumContactBytes else { return nil }
        guard let parsed = sources(data), parsed.count <= DocumentContactLimits.maximumCards, let source = parsed.first else { return nil }
        return source.contact(formatPhone: formatPhone)
    }

    static func decode(_ data: Data) -> String? {
        if data.starts(with: [0xef, 0xbb, 0xbf]) { return nil }
        if data.starts(with: [0xff, 0xfe]) { return String(data: data.dropFirst(2), encoding: .utf16LittleEndian) }
        if data.starts(with: [0xfe, 0xff]) { return String(data: data.dropFirst(2), encoding: .utf16BigEndian) }
        if data.count >= 4, data[data.startIndex] == 0, data[data.startIndex + 1] != 0 { return String(data: data, encoding: .utf16BigEndian) }
        if data.count >= 4, data[data.startIndex] != 0, data[data.startIndex + 1] == 0 { return String(data: data, encoding: .utf16LittleEndian) }
        if let text = String(data: data, encoding: .utf8) { return text }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(data.count)
        for byte in data {
            if byte & 0xc0 == 0x80 {
                while bytes.count >= 3, bytes[bytes.count - 3] == 13, bytes[bytes.count - 2] == 10,
                      bytes.last == 32 || bytes.last == 9 {
                    bytes.removeLast(3)
                }
            }
            bytes.append(byte)
        }
        return String(bytes: bytes, encoding: .utf8)
    }

    private static func cards(in text: String) -> [DocumentContactSource]? {
        let lines = unfold(Array(text.utf8))
        var result: [DocumentContactSource] = []
        var index = 0
        while index < lines.count {
            while index < lines.count, lines[index].isBlank { index += 1 }
            if index >= lines.count { break }
            if !lines[index].isMark("BEGIN:VCARD") { return result.isEmpty ? nil : result }
            index += 1
            var body: [VCardText] = []
            var depth = 1
            var nested = false
            var closed = false
            while index < lines.count {
                let line = lines[index]
                index += 1
                if line.isMark("BEGIN:VCARD") {
                    depth += 1
                    nested = true
                    body.removeAll()
                    continue
                }
                if line.isMark("END:VCARD") {
                    depth -= 1
                    if depth == 0 { closed = true; break }
                    continue
                }
                if nested && depth == 1 { continue }
                body.append(line)
            }
            if !closed { return result.isEmpty ? nil : result }
            if let source = card(body) { result.append(source) }
        }
        return result
    }

    private static func unfold(_ bytes: [UInt8]) -> [VCardText] {
        var text: [UInt8] = []
        text.reserveCapacity(bytes.count)
        var lines: [Range<Int>] = []
        var start = 0
        var hasValue = false
        var quotedPrintable: Bool?
        var i = 0
        while i < bytes.count {
            let end = bytes[i...].firstIndex { $0 == .newline || $0 == .carriageReturn } ?? bytes.count
            text += bytes[i ..< end]
            if !hasValue { hasValue = bytes[i ..< end].contains(.colon) }
            guard end < bytes.count else { break }
            i = end + (bytes[end...].starts(with: [.carriageReturn, .newline]) ? 2 : 1)
            let isFolded = i < bytes.count && (bytes[i] == .space || bytes[i] == .tab)
            if hasValue, start < text.count, text[start...].has(.equals, at: text.count - 1), !(isFolded && startsWithHexPair(bytes[(i + 1)...])) {
                if quotedPrintable == nil { quotedPrintable = isQuotedPrintable(text[start...]) }
                if quotedPrintable == true {
                    text.removeLast()
                    continue
                }
            }
            if isFolded {
                i += 1
                continue
            }
            lines.append(start ..< text.count)
            start = text.count
            hasValue = false
            quotedPrintable = nil
        }
        if start < text.count { lines.append(start ..< text.count) }
        return lines.map { text[$0] }
    }

    private static func startsWithHexPair(_ bytes: VCardText) -> Bool {
        bytes.prefix(2).filter { (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }.count == 2
    }

    private static func isQuotedPrintable(_ line: VCardText) -> Bool {
        return line.contains(.hyphen) && line.string.range(of: "QUOTED-PRINTABLE", options: .caseInsensitive) != nil
    }

    private static func card(_ lines: [VCardText]) -> DocumentContactSource? {
        var version = "3.0"
        var properties: [VCardProperty] = []
        var labels: [String: String] = [:]
        for line in lines {
            guard let property = VCardProperty(line) else { continue }
            if property.name == "VERSION" { version = property.value.string; continue }
            if property.name == "X-ABLABEL", let group = property.group { labels[group] = property.decoded(version: version).unescaped; continue }
            properties.append(property)
        }
        if properties.isEmpty { return nil }
        var source = DocumentContactSource()
        let empty: [RankedItem] = []
        var (phones, emails, urls, addresses, socials, messages) = (empty, empty, empty, empty, empty, empty)
        var messageIndices: [String: Int] = [:]
        var nameFromN = false
        var formattedName: String?
        var company = false
        for property in properties {
            var decoded: VCardText { property.decoded(version: version) }
            switch property.name {
            case "N":
                let parts = split(decoded)
                let family = trim(parts, 0)
                let given = trim(parts, 1)
                let middle = trim(parts, 2)
                let prefix = trim(parts, 3)
                let suffix = trim(parts, 4)
                if ![family, given, middle, prefix, suffix].allSatisfy(\.isEmpty) {
                    source.familyName = family
                    source.givenName = given
                    source.middleName = middle
                    source.namePrefix = prefix
                    source.nameSuffix = suffix
                    nameFromN = true
                }
            case "FN":
                formattedName = decoded.unescaped
            case "ORG":
                source.organizationName = trim(split(decoded), 0)
            case "TITLE":
                source.jobTitle = decoded.unescaped.trimmed
            case "BDAY":
                source.birthday = birthday(decoded.unescaped, property: property)
            case "X-ABSHOWAS":
                company = decoded.unescaped.uppercased() == "COMPANY"
            case "TEL":
                let value = decoded.unescaped.trimmed
                guard !value.isEmpty else { continue }
                phones.append((property.preferenceRank, .init(label: customLabel(property, labels) ?? phoneLabel(property), value: value, identifier: "phone-\(phones.count)")))
            case "EMAIL":
                let value = decoded.unescaped.trimmed
                guard !value.isEmpty else { continue }
                emails.append((property.preferenceRank, .init(label: customLabel(property, labels) ?? emailOrURLLabel(property), value: value, identifier: "email-\(emails.count)")))
            case "URL":
                let value = urlValue(decoded.unescaped)
                guard !value.isEmpty else { continue }
                urls.append((property.preferenceRank, .init(label: customLabel(property, labels) ?? emailOrURLLabel(property), value: value, identifier: "url-\(urls.count)")))
            case "ADR":
                addresses.append((property.preferenceRank, .init(label: customLabel(property, labels) ?? addressLabel(property), value: addressValue(decoded), identifier: "postal-\(addresses.count)")))
            case "X-SOCIALPROFILE", "SOCIALPROFILE":
                let profile = social(decoded.unescaped, property: property)
                socials.append((property.preferenceRank, .init(label: profile.service, value: profile.value, identifier: "social-\(socials.count)")))
            case "IMPP", "X-AIM", "X-JABBER", "X-ICQ", "X-SKYPE", "X-SKYPE-USERNAME", "X-MSN", "X-YAHOO", "X-GOOGLE-TALK", "X-QQ":
                guard let item = instant(decoded.unescaped, property: property) else { continue }
                let key = item.label + "\u{1e}" + item.value
                let rank = property.preferenceRank
                if let index = messageIndices[key] {
                    messages[index].rank = min(messages[index].rank, rank)
                } else {
                    messageIndices[key] = messages.count
                    messages.append((rank, .init(label: item.label, value: item.value, identifier: "im-\(messages.count)")))
                }
            default:
                break
            }
        }
        if !nameFromN, let formattedName {
            applyFormattedName(formattedName, to: &source)
        }
        if company {
            source.givenName = ""
            source.familyName = ""
            source.middleName = ""
            source.namePrefix = ""
            source.nameSuffix = ""
        }
        source.phones = ordered(phones)
        source.emails = ordered(emails)
        source.urls = ordered(urls)
        source.postalAddresses = ordered(addresses)
        source.socialProfiles = ordered(socials)
        source.instantMessages = ordered(messages)
        return source
    }

    private static func customLabel(_ property: VCardProperty, _ labels: [String: String]) -> String? {
        guard let group = property.group, let label = labels[group], !label.isEmpty else { return nil }
        return label
    }

    private static func ordered(_ items: [RankedItem]) -> [DocumentContactSource.Item] {
        items.sorted { $0.rank < $1.rank }.map(\.item)
    }

    private static func applyFormattedName(_ value: String, to source: inout DocumentContactSource) {
        let text = value.trimmed
        if let comma = text.firstIndex(of: ",") {
            source.familyName = String(text[..<comma]).trimmed
            source.givenName = String(text[text.index(after: comma)...]).trimmed
            return
        }
        let parts = text.split(whereSeparator: \.isWhitespace).map(String.init)
        if parts.isEmpty { return }
        if parts.count == 1 {
            if parts[0].unicodeScalars.allSatisfy({ $0.value >= 0x2e80 }) {
                source.familyName = String(parts[0].prefix(1))
                source.givenName = String(parts[0].dropFirst())
            } else {
                source.givenName = parts[0]
            }
            return
        }
        var start = 0
        if parts[0].hasSuffix(".") {
            source.namePrefix = parts[0]
            start = 1
        }
        guard start < parts.count else { return }
        source.givenName = parts[start]
        if start == parts.count - 1 { return }
        source.familyName = parts[parts.count - 1]
        if start + 1 < parts.count - 1 {
            source.middleName = parts[(start + 1)..<(parts.count - 1)].joined(separator: " ")
        }
    }

    private static func birthday(_ value: String, property: VCardProperty) -> DateComponents? {
        if property.parameters["VALUE"]?.uppercased() == "TEXT" { return nil }
        let raw = value.trimmed
        if raw.isEmpty { return nil }
        var year: Int?
        var month: Int?
        var day: Int?
        if raw.hasPrefix("--") {
            let rest = String(raw.dropFirst(2)).replacingOccurrences(of: "-", with: "")
            guard rest.count == 4, let parsedMonth = Int(rest.prefix(2)), let parsedDay = Int(rest.suffix(2)) else { return nil }
            month = parsedMonth
            day = parsedDay
        } else {
            let date = raw.split(separator: "T", maxSplits: 1, omittingEmptySubsequences: false)[0]
            let parts: [String]
            if date.contains("-") { parts = date.split(separator: "-").map(String.init) }
            else if date.contains("/") { parts = date.split(separator: "/").map(String.init) }
            else if date.count == 8, date.allSatisfy(\.isNumber) { parts = [String(date.prefix(4)), String(date.dropFirst(4).prefix(2)), String(date.suffix(2))] }
            else { return nil }
            guard parts.count == 3, let parsedYear = Int(parts[0]), let parsedMonth = Int(parts[1]), let parsedDay = Int(parts[2]) else { return nil }
            year = parsedYear == 0 ? 1 : parsedYear
            month = parsedMonth
            day = parsedDay
        }
        guard var month, var day, day >= 1, (1...12).contains(month) else { return nil }
        let calendarYear = year ?? 2000
        while day > daysInMonth(month, year: calendarYear) {
            day -= daysInMonth(month, year: calendarYear)
            month += 1
            if month > 12 { return nil }
        }
        if year == 1604 || property.parameters["X-APPLE-OMIT-YEAR"] != nil {
            return DateComponents(month: month, day: day)
        }
        if let year { return DateComponents(year: year, month: month, day: day) }
        return DateComponents(month: month, day: day)
    }

    private static func daysInMonth(_ month: Int, year: Int) -> Int {
        let days = [0, 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        if month == 2, year % 4 == 0 && (year % 100 != 0 || year % 400 == 0) { return 29 }
        return (1...12).contains(month) ? days[month] : 0
    }

    private static func phoneLabel(_ property: VCardProperty) -> String {
        let types = Set(property.types.map { $0.uppercased() })
        if types.contains("IPHONE") { return "iPhone" }
        if types.contains("CELL") || types.contains("MOBILE") { return "_$!<Mobile>!$_" }
        if types.contains("PAGER") { return "_$!<Pager>!$_" }
        if types.contains("MAIN") { return "_$!<Main>!$_" }
        if types.contains("FAX") && types.contains("HOME") { return "_$!<HomeFAX>!$_" }
        if types.contains("FAX") && types.contains("WORK") { return "_$!<WorkFAX>!$_" }
        if types.contains("FAX") && types.contains("OTHER") { return "_$!<OtherFAX>!$_" }
        if types.contains("FAX") { return "_$!<WorkFAX>!$_" }
        if types.contains("HOME") { return "_$!<Home>!$_" }
        if types.contains("WORK") { return "_$!<Work>!$_" }
        if types.contains("OTHER") { return "_$!<Other>!$_" }
        if let custom = property.types.first(where: { !["VOICE", "PREF", "INTERNET", "VALUE", "TEXT"].contains($0.uppercased()) }) { return custom }
        return ""
    }

    private static func emailOrURLLabel(_ property: VCardProperty) -> String {
        let types = Set(property.types.map { $0.uppercased() })
        if types.contains("HOME") { return "_$!<Home>!$_" }
        if types.contains("WORK") { return "_$!<Work>!$_" }
        if types.contains("OTHER") { return "_$!<Other>!$_" }
        let isURL = property.name == "URL"
        let ignoredTypes = isURL ? ["INTERNET", "PREF", "HOMEPAGE"] : ["INTERNET", "PREF"]
        let custom = property.types.first { !ignoredTypes.contains($0.uppercased()) }
        return custom ?? (isURL ? "_$!<HomePage>!$_" : "")
    }

    private static func addressLabel(_ property: VCardProperty) -> String {
        if property.parameters["LABEL"] != nil { return "LABEL" }
        let types = Set(property.types.map { $0.uppercased() })
        if types.contains("HOME") { return "_$!<Home>!$_" }
        if types.contains("WORK") { return "_$!<Work>!$_" }
        if types.contains("OTHER") { return "_$!<Other>!$_" }
        if property.types.contains(where: { $0.uppercased() == "DOM" }) { return "DOM" }
        if let custom = property.types.first(where: { !["POSTAL", "PARCEL", "INTL", "PREF"].contains($0.uppercased()) }) { return custom }
        return ""
    }

    private static func urlValue(_ value: String) -> String {
        let trimmed = value.trimmed
        if let index = trimmed.firstIndex(of: ";") { return String(trimmed[..<index]) }
        return trimmed
    }

    private static func addressValue(_ value: VCardText) -> String {
        let parts = split(value)
        let street = [trim(parts, 0), trim(parts, 2), trim(parts, 1)].filter { !$0.isEmpty }.joined(separator: "\n")
        return DocumentContactSource.postalText(street: street, city: trim(parts, 3), country: trim(parts, 6))
    }

    private static func social(_ value: String, property: VCardProperty) -> (service: String, value: String) {
        let raw = property.parameters["X-SERVICE-TYPE"] ?? property.parameters["SERVICE-TYPE"] ?? property.types.first { $0.uppercased() != "PREF" } ?? ""
        let service: String
        switch raw.lowercased() {
        case "twitter": service = "Twitter"
        case "facebook": service = "Facebook"
        case "linkedin": service = "LinkedIn"
        case "":
            if value.hasPrefix("x-apple:") { service = "" }
            else if let host = URL(string: value)?.host { service = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host }
            else { service = "" }
        default: service = raw
        }
        return (service, value.hasPrefix("x-apple:") ? "" : value)
    }

    private static func instant(_ value: String, property: VCardProperty) -> (label: String, value: String)? {
        let service: String
        let username: String
        switch property.name {
        case "X-AIM": service = "AIM"; username = value
        case "X-JABBER": service = "Jabber"; username = value
        case "X-ICQ": service = "ICQ"; username = value
        case "X-SKYPE", "X-SKYPE-USERNAME": service = "Skype"; username = value
        case "X-MSN": service = "MSN"; username = value
        case "X-YAHOO": service = "Yahoo"; username = value
        case "X-GOOGLE-TALK": service = "GoogleTalk"; username = value
        case "X-QQ": service = "QQ"; username = value
        default:
            if let explicit = property.parameters["X-SERVICE-TYPE"] { service = canonicalService(explicit) }
            else if let colon = value.firstIndex(of: ":") { service = canonicalService(String(value[..<colon])) }
            else { service = "" }
            if let colon = value.firstIndex(of: ":") { username = String(value[value.index(after: colon)...]) }
            else { username = value }
        }
        return (service, username)
    }

    private static func canonicalService(_ value: String) -> String {
        switch value.lowercased() {
        case "skype": return "Skype"
        case "xmpp", "jabber": return "Jabber"
        case "aim": return "AIM"
        case "telegram": return "Telegram"
        default: return value
        }
    }

    private static func split(_ value: VCardText) -> [String] {
        value.fields(skipping: .escaped).map { $0.unescaped }
    }

    private static func trim(_ parts: [String], _ index: Int) -> String {
        guard index < parts.count else { return "" }
        return parts[index].trimmed
    }
}

private struct VCardProperty {
    var group: String?
    var name: String
    var parameters: [String: String]
    var types: [String]
    var value: VCardText
    var preferenceRank: Int {
        if let raw = parameters["PREF"], raw.utf8.count <= 2 || raw == "100",
           raw.allSatisfy({ $0.isASCII && $0.isNumber }), let rank = Int(raw), rank > 0 {
            return rank
        }
        return types.contains { $0.uppercased() == "PREF" } ? 1 : .max
    }

    init?(_ line: VCardText) {
        guard let colon = line.range(of: .colon, skipping: .quoted) else { return nil }
        value = line[colon.upperBound...]
        var head = line[..<colon.lowerBound]
        if let dot = head[..<(head.range(of: .semicolon)?.lowerBound ?? head.endIndex)].range(of: .dot) {
            group = head[..<dot.lowerBound].string
            head = head[dot.upperBound...]
        }
        let pieces = head.fields(skipping: .quoted).map { $0.string.trimmed }
        guard let rawName = pieces.first, !rawName.isEmpty else { return nil }
        name = rawName.uppercased()
        var parameters: [String: String] = [:]
        var types: [String] = []
        for item in pieces.dropFirst() {
            if item.isEmpty { continue }
            if let eq = item.firstIndex(of: "=") {
                let key = String(item[..<eq]).trimmed.uppercased()
                var raw = String(item[item.index(after: eq)...]).trimmed
                if raw.hasPrefix("\""), raw.hasSuffix("\""), raw.count >= 2 { raw = String(raw.dropFirst().dropLast()) }
                if key == "TYPE" { types.append(contentsOf: raw.split(separator: ",").map { String($0).trimmed }) }
                else { parameters[key] = raw }
            } else {
                types.append(item)
            }
        }
        self.parameters = parameters
        self.types = types
    }

    func decoded(version: String) -> VCardText {
        let isQuoted = parameters["ENCODING"]?.uppercased() == "QUOTED-PRINTABLE" || types.contains { $0.uppercased() == "QUOTED-PRINTABLE" }
        guard isQuoted else {
            return value.first == 0xef ? String(bytes: value, encoding: .utf8).map { Array($0.utf8)[...] } ?? value : value
        }
        return Self.string(Self.quotedPrintable(value.string), charset: parameters["CHARSET"]?.uppercased(), version: version).map { Array($0.utf8)[...] } ?? value
    }

    private static func quotedPrintable(_ value: String) -> [UInt8] {
        var result: [UInt8] = []
        let chars = Array(value)
        var i = 0
        while i < chars.count {
            if chars[i] == "=", i + 2 < chars.count, let high = hex(chars[i + 1]), let low = hex(chars[i + 2]) {
                result.append(high << 4 | low)
                i += 3
            } else {
                result.append(contentsOf: Array(String(chars[i]).utf8))
                i += 1
            }
        }
        return result
    }

    private static func hex(_ character: Character) -> UInt8? {
        guard let value = character.asciiValue else { return nil }
        switch value {
        case 48...57: return value - 48
        case 65...70: return value - 55
        case 97...102: return value - 87
        default: return nil
        }
    }

    private static func string(_ bytes: [UInt8], charset: String?, version: String) -> String? {
        if charset == "MACROMAN" || charset == "MACINTOSH" { return macRoman(bytes) }
        if let charset, let encoding = encodings[charset], let text = String(bytes: bytes, encoding: encoding) { return text }
        if charset == "EUC-JP", let text = shiftJIS(bytes).flatMap({ String(bytes: $0, encoding: .shiftJIS) }) { return text }
        if let text = String(bytes: bytes, encoding: .utf8) { return text }
        guard let charset else { return version.hasPrefix("2") ? macRoman(bytes) : nil }
        return charset == "UTF-8" || charset == "UTF8" ? nil : String(bytes: bytes, encoding: .isoLatin1)
    }

    private static func shiftJIS(_ eucJP: [UInt8]) -> [UInt8]? {
        var result: [UInt8] = [], rest = eucJP[...]
        while let lead = rest.popFirst() {
            if lead < 0x80 {
                result.append(lead)
                continue
            }
            guard let trail = rest.popFirst(), (0xa1 ... 0xfe).contains(trail) else { return nil }
            if lead == 0x8e, trail <= 0xdf {
                result.append(trail)
                continue
            }
            guard (0xa1 ... 0xfe).contains(lead) else { return nil }
            let row = lead - 0xa1, cell = trail - 0xa1
            result += [row / 2 + (row < 62 ? 0x81 : 0xc1), cell + (row % 2 == 1 ? 0x9f : cell < 63 ? 0x40 : 0x41)]
        }
        return result
    }

    private static let encodings: [String: String.Encoding] = {
        func extended(_ code: UInt) -> String.Encoding { .init(rawValue: 0x8000_0000 | code) }
        let named: [(String.Encoding, [String])] = [
            (.isoLatin1, ["ISO-8859-1", "ISO8859-1", "LATIN1"]),
            (.isoLatin2, ["ISO-8859-2", "ISO8859-2", "LATIN2"]),
            (extended(0x0205), ["ISO-8859-5", "ISO8859-5"]),
            (extended(0x0207), ["ISO-8859-7", "ISO8859-7"]),
            (extended(0x0209), ["ISO-8859-9", "ISO8859-9", "LATIN5"]),
            (extended(0x020F), ["ISO-8859-15", "ISO8859-15", "LATIN9"]),
            (.windowsCP1250, ["WINDOWS-1250", "CP1250"]),
            (.windowsCP1251, ["WINDOWS-1251", "CP1251"]),
            (.windowsCP1252, ["WINDOWS-1252", "CP1252"]),
            (.windowsCP1253, ["WINDOWS-1253", "CP1253"]),
            (.windowsCP1254, ["WINDOWS-1254", "CP1254"]),
            (extended(0x0A02), ["KOI8-R"]),
            (extended(0x0A08), ["KOI8-U"]),
            (.shiftJIS, ["SHIFT_JIS", "SHIFT-JIS", "SJIS"]),
            (.japaneseEUC, ["EUC-JP"]),
            (extended(0x0632), ["GB18030", "GBK", "GB2312"]),
            (extended(0x0A03), ["BIG5"]),
            (extended(0x0940), ["EUC-KR"]),
        ]
        return Dictionary(uniqueKeysWithValues: named.flatMap { encoding, names in names.map { ($0, encoding) } })
    }()

    private static func macRoman(_ bytes: [UInt8]) -> String {
        let table: [UInt32] = [
            0x00C4, 0x00C5, 0x00C7, 0x00C9, 0x00D1, 0x00D6, 0x00DC, 0x00E1, 0x00E0, 0x00E2, 0x00E4, 0x00E3, 0x00E5, 0x00E7, 0x00E9, 0x00E8,
            0x00EA, 0x00EB, 0x00ED, 0x00EC, 0x00EE, 0x00EF, 0x00F1, 0x00F3, 0x00F2, 0x00F4, 0x00F6, 0x00F5, 0x00FA, 0x00F9, 0x00FB, 0x00FC,
            0x2020, 0x00B0, 0x00A2, 0x00A3, 0x00A7, 0x2022, 0x00B6, 0x00DF, 0x00AE, 0x00A9, 0x2122, 0x00B4, 0x00A8, 0x2260, 0x00C6, 0x00D8,
            0x221E, 0x00B1, 0x2264, 0x2265, 0x00A5, 0x00B5, 0x2202, 0x2211, 0x220F, 0x03C0, 0x222B, 0x00AA, 0x00BA, 0x03A9, 0x00E6, 0x00F8,
            0x00BF, 0x00A1, 0x00AC, 0x221A, 0x0192, 0x2248, 0x2206, 0x00AB, 0x00BB, 0x2026, 0x00A0, 0x00C0, 0x00C3, 0x00D5, 0x0152, 0x0153,
            0x2013, 0x2014, 0x201C, 0x201D, 0x2018, 0x2019, 0x00F7, 0x25CA, 0x00FF, 0x0178, 0x2044, 0x20AC, 0x2039, 0x203A, 0xFB01, 0xFB02,
            0x2021, 0x00B7, 0x201A, 0x201E, 0x2030, 0x00C2, 0x00CA, 0x00C1, 0x00CB, 0x00C8, 0x00CD, 0x00CE, 0x00CF, 0x00CC, 0x00D3, 0x00D4,
            0xF8FF, 0x00D2, 0x00DA, 0x00DB, 0x00D9, 0x0131, 0x02C6, 0x02DC, 0x00AF, 0x02D8, 0x02D9, 0x02DA, 0x00B8, 0x02DD, 0x02DB, 0x02C7
        ]
        var scalars: [UnicodeScalar] = []
        for byte in bytes {
            if byte < 0x80 { scalars.append(UnicodeScalar(byte)) }
            else if let scalar = UnicodeScalar(table[Int(byte - 0x80)]) { scalars.append(scalar) }
        }
        return String(String.UnicodeScalarView(scalars))
    }
}

private typealias VCardText = ArraySlice<UInt8>

private extension UInt8 {
    static let tab: UInt8 = 9, newline: UInt8 = 10, carriageReturn: UInt8 = 13, space: UInt8 = 32, quote: UInt8 = 34, hyphen: UInt8 = 45
    static let dot: UInt8 = 46, colon: UInt8 = 58, semicolon: UInt8 = 59, equals: UInt8 = 61, backslash: UInt8 = 92
}

private extension VCardText {
    enum Skipped { case nothing, quoted, escaped }

    var string: String { String(decoding: self, as: UTF8.self) }

    var isBlank: Bool {
        guard let first else { return true }
        return (first == .space || first == .tab || first >= 0x80) && string.trimmed.isEmpty
    }

    var unescaped: String {
        guard let first = range(of: .backslash)?.lowerBound else { return string }
        var result = Array(self[..<first])
        var next = first + 1
        while next < endIndex {
            let isNewline = has(UInt8(ascii: "n"), at: next) || has(UInt8(ascii: "N"), at: next)
            let end = range(of: .backslash, from: next + 1)?.lowerBound ?? endIndex
            result.append(isNewline ? .newline : self[next])
            result += self[next + 1 ..< end]
            next = end + 1
        }
        return String(decoding: result, as: UTF8.self)
    }

    func isMark(_ mark: String) -> Bool {
        var line = self
        while line.last == .space || line.last == .tab { line.removeLast() }
        guard let last = line.last, last | 0x20 == UInt8(ascii: "d"), line.count >= mark.utf8.count, line.count <= 2 * mark.utf8.count else { return false }
        return line.string.uppercased() == mark
    }

    func fields(skipping skipped: Skipped) -> [VCardText] {
        var result: [VCardText] = []
        var start = startIndex
        while let end = range(of: .semicolon, from: start, skipping: skipped) {
            result.append(self[start ..< end.lowerBound])
            start = end.upperBound
        }
        return result + [self[start...]]
    }

    func range(of mark: UInt8, from start: Int? = nil, skipping skipped: Skipped = .nothing) -> Range<Int>? {
        var isQuoted = false
        var i = start ?? startIndex
        while i < endIndex {
            let byte = self[i]
            if skipped == .quoted, byte == .quote, has(.quote, at: i) { isQuoted.toggle() }
            if skipped == .escaped, byte == .backslash, has(.backslash, at: i) {
                i += 2
                continue
            }
            if !isQuoted {
                if byte == mark, has(mark, at: i) { return i ..< i + 1 }
                if byte == 0xcd, mark == .semicolon, i + 1 < endIndex, self[i + 1] == 0xbe, isCharacter(i ..< i + 2) { return i ..< i + 2 }
            }
            i += 1
        }
        return nil
    }

    func has(_ byte: UInt8, at index: Int) -> Bool {
        self[index] == byte && isCharacter(index ..< index + 1)
    }

    private func isCharacter(_ range: Range<Int>) -> Bool {
        func isLead(_ byte: UInt8) -> Bool { byte & 0xc0 != 0x80 }
        if range.lowerBound > startIndex, self[range.lowerBound - 1] >= 0x80 {
            let start = self[..<range.lowerBound].lastIndex(where: isLead) ?? startIndex
            if self[start ..< range.upperBound].string.count == 1 { return false }
        }
        guard range.upperBound < endIndex, self[range.upperBound] >= 0x80 else { return true }
        let end = self[(range.upperBound + 1)...].firstIndex(where: isLead) ?? endIndex
        return self[range.lowerBound ..< end].string.count > 1
    }
}

private extension String {
    var trimmed: String {
        func isSpace(_ scalar: Unicode.Scalar) -> Bool { scalar.isASCII ? scalar == " " || scalar == "\t" : CharacterSet.whitespaces.contains(scalar) }
        guard let first = unicodeScalars.first, let last = unicodeScalars.last, isSpace(first) || isSpace(last) else { return self }
        return trimmingCharacters(in: .whitespaces)
    }
}
