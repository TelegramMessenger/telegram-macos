import Foundation
#if os(Windows)
import WinSDK
#endif

public struct SystemLanguage: Equatable {
    private static let lock = NSLock()
    private static var known = system()

    public static var current: SystemLanguage { lock.withLock { known } }

    public static func refresh(_ language: SystemLanguage? = nil) {
        let language = language ?? system()
        let previous = lock.withLock { () -> SystemLanguage in
            defer { known = language }
            return known
        }
        guard previous != language else { return }
        NotificationCenter.default.post(name: NSLocale.currentLocaleDidChangeNotification, object: nil)
    }

    private static func system() -> SystemLanguage {
        #if os(Windows)
        let country = name { GetUserDefaultGeoName(&$0, $1) }
        return SystemLanguage(preferred: preferredNames(), formats: name { GetUserDefaultLocaleName(&$0, $1) }, hours: hoursName(), phone: country.count == 2 ? "und-" + country : "")
        #elseif os(Linux) || os(Android)
        SystemLanguage(environment: ProcessInfo.processInfo.environment)
        #else
        SystemLanguage(preferred: Locale.preferredLanguages, formats: Locale.current.identifier)
        #endif
    }

    #if os(Windows) || os(Linux) || os(Android)
    public static var formats: Locale { current.locale }
    public static var preferredLanguages: [String] { current.languages }
    public static func compare(_ first: String, _ second: String) -> ComparisonResult { current.compare(first, second) }
    #else
    public static var formats: Locale { Locale.current }
    public static var preferredLanguages: [String] { Locale.preferredLanguages }
    public static func compare(_ first: String, _ second: String) -> ComparisonResult { first.localizedStandardCompare(second) }
    #endif

    public static var phoneRegion: String? { current.phoneRegion ?? formats.regionCode }

    private static let supported = Set(Locale.availableIdentifiers.map { $0.prefix { $0 != "_" && $0 != "-" } })

    public static func formats(for language: String) -> Locale {
        let system = formats
        let code = tag(language).flatMap { supported.contains($0.prefix { $0 != "-" }) ? $0 : nil } ?? "en"
        if code == system.languageCode { return system }
        let identifier = system.regionCode.map { Self.language(code, in: $0) } ?? code
        guard #available(macOS 13, *) else { return Locale(identifier: identifier) }
        var components = Locale.Components(identifier: identifier)
        components.measurementSystem = system.measurementSystem
        components.hourCycle = system.hourCycle
        return Locale(components: components)
    }

    public let languages: [String]
    public let identifier: String
    public let formatsIdentifier: String
    public let locale: Locale
    public let phoneRegion: String?

    public var code: String { String(identifier.prefix { $0 != "-" }) }
    public var regionalIdentifier: String { Self.region(identifier) == nil ? formatsIdentifier : identifier }

    public init(preferred names: [String], formats: String = "", hours: String = "", phone: String = "") {
        let tags = names.compactMap(Self.tag), language = tags.first
        languages = tags.isEmpty ? ["en"] : tags.enumerated().filter { tags.firstIndex(of: $1) == $0 }.map(\.element)
        identifier = language ?? "en"
        formatsIdentifier = Self.tag(formats).flatMap(Self.region).map { Self.language(language ?? "en", in: $0) } ?? identifier
        locale = Locale(identifier: hours.isEmpty ? formatsIdentifier : formatsIdentifier + "@hours=" + hours)
        phoneRegion = Self.tag(phone).flatMap(Self.region)
    }

    public init(environment: [String: String], hours: String = "") {
        func value(_ category: String) -> String { ["LC_ALL", category, "LANG"].lazy.compactMap { environment[$0] }.first { !$0.isEmpty } ?? "" }
        let messages = value("LC_MESSAGES")
        let wanted = Self.tag(messages) == nil ? [] : (environment["LANGUAGE"] ?? "").split(separator: ":").map(String.init)
        self.init(preferred: wanted + [messages], formats: value("LC_TIME"), hours: hours, phone: ["LC_ALL", "LC_TELEPHONE"].lazy.compactMap { environment[$0] }.first { !$0.isEmpty } ?? "")
    }

    public static func string(from date: Date, dateStyle: DateFormatter.Style, timeStyle: DateFormatter.Style = .none, locale: Locale = formats) -> String {
        let formatter = DateFormatter()
        (formatter.locale, formatter.dateStyle, formatter.timeStyle) = (locale, dateStyle, timeStyle)
        return formatter.string(from: date)
    }

    public static func fileSize(_ bytes: Int64, locale: Locale = formats) -> String {
        #if canImport(Darwin)
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        #else
        bytes.formatted(.byteCount(style: .file).locale(locale)).replacingOccurrences(of: "kB", with: "KB")
        #endif
    }

    public func compare(_ first: String, _ second: String) -> ComparisonResult {
        first.compare(second, options: [.caseInsensitive, .numeric, .widthInsensitive, .forcedOrdering], range: nil, locale: locale)
    }

    private static func tag(_ name: String) -> String? {
        let parts = name.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false)
        let fields = (parts.first ?? "").prefix { $0 != "." }.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "_" || $0 == "-" }).map(String.init)
        guard let language = fields.first?.lowercased(), 2 ... 3 ~= language.count,
              fields.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) } }) else { return nil }
        let script = parts.count > 1 ? ["latin": "Latn", "cyrillic": "Cyrl"][parts[1].prefix { $0 != "." }.lowercased()] : nil
        return ([language, script].compactMap { $0 } + fields.dropFirst()).joined(separator: "-")
    }

    private static func region(_ tag: String) -> String? {
        tag.split(separator: "-").dropFirst().first { $0.count == 2 && $0.allSatisfy(\.isLetter) || $0.count == 3 && $0.allSatisfy(\.isNumber) }?.uppercased()
    }

    private static func language(_ tag: String, in region: String) -> String {
        guard region != self.region(tag) else { return tag }
        let fields = tag.split(separator: "-").map(String.init), moved = fields[0] + "-" + region
        let named = fields.dropFirst().first { $0.count == 4 && $0.allSatisfy(\.isLetter) }
        guard let script = named ?? script(tag), named != nil || script != self.script(moved) else { return moved }
        return [fields[0], script, region].joined(separator: "-")
    }

    private static func script(_ tag: String) -> String? {
        guard #available(macOS 13, *) else { return nil }
        return Locale.Language(identifier: tag).script?.identifier
    }

    #if os(Windows)
    private static func preferredNames() -> [String] {
        var count: ULONG = 0, length: ULONG = 0
        guard GetUserPreferredUILanguages(DWORD(MUI_LANGUAGE_NAME), &count, nil, &length), length > 0 else { return [] }
        var text = [WCHAR](repeating: 0, count: Int(length))
        guard GetUserPreferredUILanguages(DWORD(MUI_LANGUAGE_NAME), &count, &text, &length) else { return [] }
        return text.split(separator: 0).map { String(decoding: $0, as: UTF16.self) }
    }

    private static func name(_ read: (inout [WCHAR], Int32) -> Int32) -> String {
        var text = [WCHAR](repeating: 0, count: Int(LOCALE_NAME_MAX_LENGTH))
        guard read(&text, LOCALE_NAME_MAX_LENGTH) > 0 else { return "" }
        return String(decoding: text.prefix { $0 != 0 }, as: UTF16.self)
    }

    private static func hoursName() -> String {
        var text = [WCHAR](repeating: 0, count: 80)
        guard GetLocaleInfoEx(nil, LCTYPE(LOCALE_SSHORTTIME), &text, 80) > 1 else { return "" }
        return text.contains(WCHAR(UInt8(ascii: "H"))) ? "h23" : "h12"
    }
    #endif
}
