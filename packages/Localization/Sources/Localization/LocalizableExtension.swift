import SwiftSignalKit
import TelegramCore
import NumberPluralization
import Strings
import Foundation
import TelegramRust

private func tableFromLocalization(_ value: Localization) -> LocalizedStringTable {
    let entries = value.entries
    var capacity = entries.count
    for case let .pluralizedString(_, zero, one, two, few, many, _) in entries {
        if zero != nil { capacity += 1 }
        if one != nil { capacity += 1 }
        if two != nil { capacity += 1 }
        if few != nil { capacity += 1 }
        if many != nil { capacity += 1 }
    }
    var builder = LocalizedStringTable.Builder(capacity: capacity)
    for entry in entries {
        switch entry {
        case let .string(key, value):
            builder.set(value, forKey: key)
        case let .pluralizedString(key, zero, one, two, few, many, other):
            if let zero = zero {
                builder.set(zero, forKey: key, suffix: "_zero")
            }
            if let one = one {
                builder.set(one, forKey: key, suffix: "_one")
            }
            if let two = two {
                builder.set(two, forKey: key, suffix: "_two")
            }
            if let few = few {
                builder.set(few, forKey: key, suffix: "_few")
            }
            if let many = many {
                builder.set(many, forKey: key, suffix: "_many")
            }
            builder.set(other, forKey: key, suffix: "_other")
        }
    }
    return LocalizedStringTable(builder)
}

public struct PreparedUILocalization {
    public let settings: LocalizationSettings
    let primaryLanguage: Language
    let secondaryLanguage: Language?

    public init(_ settings: LocalizationSettings) {
        func makeLanguage(_ component: LocalizationComponent) -> Language {
            return Language(languageCode: component.languageCode, customPluralizationCode: component.customPluralizationCode, table: tableFromLocalization(component.localization))
        }
        self.settings = settings
        self.primaryLanguage = makeLanguage(settings.primaryComponent)
        self.secondaryLanguage = settings.secondaryComponent.map(makeLanguage)
    }

    public func apply() {
        languageObservers.publish { _ in TelegramLocalization(primaryLanguage: primaryLanguage, secondaryLanguage: secondaryLanguage, localizedName: settings.primaryComponent.localizedName) }
    }
}

public func applyUILocalization(_ settings: LocalizationSettings) {
    PreparedUILocalization(settings).apply()
}

public class Language : ValueEquatable {
    public let languageCode:String
    public let customPluralizationCode: String?
    let table: LocalizedStringTable
    public convenience init(languageCode: String, customPluralizationCode: String?, strings: [String: String]) {
        self.init(languageCode: languageCode, customPluralizationCode: customPluralizationCode, table: LocalizedStringTable(strings))
    }
    init(languageCode: String, customPluralizationCode: String?, table: LocalizedStringTable) {
        self.languageCode = languageCode
        self.customPluralizationCode = customPluralizationCode
        self.table = table
    }
}

extension Language {
    public func isValueEqual(to rhs: Language) -> Bool {
        let lhs = self
        return lhs === rhs
    }
}
private let zeroValueHolder = "ZeroValueHolder"
private let _otherSuffix = "_other"
private let englishPluralizationHash = languageCodehash("en")

private func pluralKeyPrefix(_ key: String) -> String {
    let start = key.utf8.index(key.endIndex, offsetBy: -PluralizationForm.other.name.utf8.count)
    return String(key[..<start])
}

public struct LocalizedPluralHashes {
    let zeroHolder: UInt64
    private let zero: UInt64
    private let one: UInt64
    private let two: UInt64
    private let few: UInt64
    private let many: UInt64
    let other: UInt64

    public init(
        zeroHolder: UInt64,
        zero: UInt64,
        one: UInt64,
        two: UInt64,
        few: UInt64,
        many: UInt64,
        other: UInt64
    ) {
        self.zeroHolder = zeroHolder
        self.zero = zero
        self.one = one
        self.two = two
        self.few = few
        self.many = many
        self.other = other
    }

    func hash(for form: PluralizationForm) -> UInt64 {
        switch form {
        case .zero: return zero
        case .one: return one
        case .two: return two
        case .few: return few
        case .many: return many
        case .other: return other
        }
    }
}

public func translate(key: String, _ args: [CVarArg]) -> String {
    return translate(key: key, hash: nil, args, language: appCurrentLanguage)
}

public func translate(key: String, hash: UInt64, _ args: [CVarArg] = []) -> String {
    return translate(key: key, hash: hash, args, language: appCurrentLanguage)
}

public func translate(key: String, pluralHashes: LocalizedPluralHashes, _ args: [CVarArg]) -> String {
    return translate(key: key, hash: nil, args, language: appCurrentLanguage, pluralHashes: pluralHashes)
}

func translate(
    key: String,
    hash: UInt64?,
    _ args: [CVarArg],
    language: TelegramLocalization,
    pluralHashes: LocalizedPluralHashes? = nil
) -> String {
    let format: String = resolveFormat(
        key: key,
        asciiHash: pluralHashes?.other ?? hash,
        pluralHashes: pluralHashes,
        args: args,
        primary: language.primaryLanguage,
        secondary: language.secondaryLanguage,
        pluralizationHash: language.pluralizationHash
    ) ?? "UndefinedKey"

    let capture = LocalizedArguments.active
    let result = applyArguments(format, args, capture: capture)
    capture?.remember(result)
    return result
}

public final class LocalizedTextRecorder {
    let value: String
    var range: NSRange?
    private var entries: [(text: String, range: NSRange)] = []

    public init(value: String) {
        self.value = value
    }

    func remember(_ text: String) {
        if let range = self.range {
            entries.append((text, range))
        }
    }

    public func range(in text: String) -> NSRange? {
        let length = text.utf8.count
        entries: for entry in entries.reversed() where entry.text.utf8.count == length {
            if #available(macOS 26.0, *), entry.text.isContiguousUTF8, text.isContiguousUTF8 {
                let recorded = entry.text.utf8Span.span
                let requested = text.utf8Span.span
                #if compiler(>=6.4)
                let identical = recorded.isTriviallyIdentical(to: requested)
                #else
                let identical = false
                #endif
                if !identical {
                    for index in 0..<length where recorded[index] != requested[index] {
                        continue entries
                    }
                }
                return entry.range
            } else if entry.text.utf8.elementsEqual(text.utf8) {
                return entry.range
            }
        }
        return nil
    }
}

public enum LocalizedArguments {
    #if os(Windows)
    @TaskLocal static var active: LocalizedTextRecorder?

    public static func record<T>(_ recorder: LocalizedTextRecorder, _ body: () -> T) -> T {
        return $active.withValue(recorder, operation: body)
    }
    #else
    @usableFromInline static let key: pthread_key_t = {
        var key = pthread_key_t()
        pthread_key_create(&key, nil)
        return key
    }()

    @inlinable
    public static func record<T>(_ recorder: LocalizedTextRecorder, _ body: () -> T) -> T {
        let previous = pthread_getspecific(key)
        pthread_setspecific(key, Unmanaged.passUnretained(recorder).toOpaque())
        defer {
            pthread_setspecific(key, previous)
        }
        return body()
    }

    static var active: LocalizedTextRecorder? {
        guard let pointer = pthread_getspecific(key) else {
            return nil
        }
        return Unmanaged<LocalizedTextRecorder>.fromOpaque(pointer).takeUnretainedValue()
    }
    #endif
}

#if DEBUG
public func formatLoomCheckoutString(_ key: String, _ args: [CVarArg], localized: (String) -> String?) -> String? {
    guard key.hasSuffix(_otherSuffix), let count = args.lazy.compactMap({ $0 as? Int }).first else {
        return localized(key).map { applyArguments($0, args) }
    }
    let language = appCurrentLanguage
    let base = pluralKeyPrefix(key)
    let count32 = Int32(clamping: count)
    let form = count32 == 0 ? numberPluralizationForm(language.pluralizationHash, count32) : presentationStringsPluralizationForm(language.pluralizationHash, count32)
    let candidates = count32 == 0 ? [base + zeroValueHolder, base + PluralizationForm.zero.name, base + form.name] : [base + form.name]
    for candidate in candidates where candidate != key {
        if let edited = localized(candidate) { return applyArguments(edited, args) }
        if _LocalizedStringFor(candidate, primary: language.primaryLanguage, secondary: language.secondaryLanguage, returnNilIfMissing: true) != nil {
            return nil
        }
    }
    return localized(key).map { applyArguments($0, args) }
}
#endif

@inline(__always)
private func argumentText(_ argument: CVarArg) -> String {
    if type(of: argument) == String.self, let string = argument as? String {
        return string
    }
    if type(of: argument) == Int.self, let count = argument as? Int {
        return String(count)
    }
    if type(of: argument) == Double.self, let value = argument as? Double {
        return String(value)
    }
    return "\(argument)"
}

@inline(__always)
private func appendLE32(_ value: Int, to buffer: inout [UInt8]) {
    let bits = UInt32(value)
    buffer.append(UInt8(truncatingIfNeeded: bits))
    buffer.append(UInt8(truncatingIfNeeded: bits >> 8))
    buffer.append(UInt8(truncatingIfNeeded: bits >> 16))
    buffer.append(UInt8(truncatingIfNeeded: bits >> 24))
}

@inline(__always)
private func readLE32(_ bytes: [UInt8], at offset: Int) -> Int {
    Int(UInt32(bytes[offset]) | (UInt32(bytes[offset + 1]) << 8) | (UInt32(bytes[offset + 2]) << 16) | (UInt32(bytes[offset + 3]) << 24))
}

@inline(__always)
private func hasPercent(_ text: String) -> Bool {
    if #available(macOS 26.0, *), text.isContiguousUTF8 {
        let bytes = text.utf8Span.span
        for index in 0..<bytes.count where bytes[index] == UInt8(ascii: "%") {
            return true
        }
        return false
    }
    return text.utf8.contains(UInt8(ascii: "%"))
}

internal func applyArguments(_ format: String, _ args: [CVarArg], capture: LocalizedTextRecorder? = nil) -> String {
    capture?.range = nil
    guard hasPercent(format) else { return format }
    let wanted = capture?.value ?? ""
    var input: [UInt8] = []
    input.reserveCapacity(12 + format.utf8.count + wanted.utf8.count + args.count * 16)
    appendLE32(format.utf8.count, to: &input)
    appendLE32(wanted.utf8.count, to: &input)
    appendLE32(args.count, to: &input)
    input.append(contentsOf: format.utf8)
    input.append(contentsOf: wanted.utf8)
    for arg in args {
        let text = argumentText(arg)
        appendLE32(text.utf8.count, to: &input)
        input.append(contentsOf: text.utf8)
    }
    var output = [UInt8](repeating: 0, count: max(64, 16 + input.count))
    guard telegram_localized_format(0, input, input.count, &output, output.count) == TELEGRAM_RUST_DONE else {
        return format
    }
    let length = readLE32(output, at: 0)
    if 16 + length > output.count {
        output = [UInt8](repeating: 0, count: 16 + length)
        guard telegram_localized_format(0, input, input.count, &output, output.count) == TELEGRAM_RUST_DONE else {
            return format
        }
    }
    if let capture, readLE32(output, at: 4) != 0 {
        capture.range = NSRange(location: readLE32(output, at: 8), length: readLE32(output, at: 12))
    }
    return String(decoding: output[16..<(16 + length)], as: UTF8.self)
}

private func placeholderCount(_ format: String) -> Int {
    guard hasPercent(format) else { return 0 }
    let utf8 = Array(format.utf8)
    var out = [UInt8](repeating: 0, count: 4)
    guard telegram_localized_format(1, utf8, utf8.count, &out, 4) == TELEGRAM_RUST_DONE else { return 0 }
    return readLE32(out, at: 0)
}

@inline(__always)
private func resolveFormat(
    key: String,
    asciiHash: UInt64?,
    pluralHashes: LocalizedPluralHashes?,
    args: [CVarArg],
    primary: Language,
    secondary: Language?,
    pluralizationHash: UInt32
) -> String? {
    guard key.hasSuffix(_otherSuffix), let count = args.lazy.compactMap({ $0 as? Int }).first else {
        return _LocalizedStringFor(key, asciiHash: asciiHash, primary: primary, secondary: secondary)
    }

    let count32 = Int32(clamping: count)
    let baseKey = pluralKeyPrefix(key)
    let languageForm = numberPluralizationForm(pluralizationHash, count32)
    let languageKey = baseKey + languageForm.name, languageHash = pluralHashes?.hash(for: languageForm)
    let isTranslated = primary.table[languageKey, languageHash]?.isEmpty == false || secondary?.table[languageKey, languageHash]?.isEmpty == false
    let pluralizationHash = isTranslated ? pluralizationHash : englishPluralizationHash
    let pluralForm = presentationStringsPluralizationForm(pluralizationHash, count32)
    let hasEmptySingular = !isTranslated && languageForm == .one && (primary.table[languageKey, languageHash] ?? secondary?.table[languageKey, languageHash]) != nil && [primary, secondary].contains { $0?.table[key, asciiHash]?.isEmpty == false }
    if pluralForm == .other || (pluralForm == .one && hasEmptySingular) {
        return _LocalizedStringFor(key, asciiHash: asciiHash, primary: primary, secondary: secondary)
    }
    if count32 == 0, let value = _LocalizedStringFor(
        baseKey + zeroValueHolder,
        asciiHash: pluralHashes?.zeroHolder,
        primary: primary,
        secondary: secondary,
        returnNilIfMissing: true
    ) {
        return value
    }

    func text(for form: PluralizationForm) -> String? {
        let value = _LocalizedStringFor(baseKey + form.name, asciiHash: pluralHashes?.hash(for: form), primary: primary, secondary: secondary, returnNilIfMissing: true)
        guard form == .one, count32 != 1, let singular = value, let general = _LocalizedStringFor(key, asciiHash: asciiHash, primary: primary, secondary: secondary) else { return value }
        let omitsCount = placeholderCount(singular) < placeholderCount(general)
        return omitsCount ? nil : singular
    }
    if let value = text(for: pluralForm) { return value }
    if count32 == 0 {
        let naturalForm = numberPluralizationForm(pluralizationHash, count32)
        if naturalForm != .zero, naturalForm != .other, let value = text(for: naturalForm) { return value }
    }
    return _LocalizedStringFor(key, asciiHash: asciiHash, primary: primary, secondary: secondary)
}

private let argumentRegex = try! NSRegularExpression(pattern: "(%(((\\d+)\\$)?)([0-9])%(((\\d+)\\$)?)([@df]))|(%(((\\d+)\\$)?)([@df]))", options: [])

internal func scanArgumentRanges(_ value: String) -> [(Int, NSRange, Int)] {
    var result: [(Int, NSRange, Int)] = []
    let string = value as NSString
    let matches = argumentRegex.matches(in: string as String, options: [], range: NSRange(location: 0, length: string.length))
    result.reserveCapacity(matches.count)
    var index = 0
    for match in matches {
        let range = match.range(at: 0)
        var valueIndex = index
        if range.length >= 4, let index = Int(string.substring(with: NSMakeRange(range.location + 1, range.length - 3))) {
            valueIndex = index
        }
        result.append((index, range, valueIndex))
        index += 1
    }
    return result
}

public final class TelegramLocalization : ValueEquatable {
    
    
    public let primaryLanguage: Language
    public let secondaryLanguage: Language?
    public let baseLanguageCode: String
    public let localizedName: String
    fileprivate let pluralizationHash: UInt32
    public init(primaryLanguage: Language, secondaryLanguage: Language?, localizedName: String) {
        self.primaryLanguage = primaryLanguage
        self.secondaryLanguage = secondaryLanguage
        self.localizedName = localizedName
        self.baseLanguageCode = secondaryLanguage?.languageCode ?? primaryLanguage.languageCode
        self.pluralizationHash = languageCodehash(Self.pluralizationCode(primaryLanguage, secondaryLanguage))
    }
    
    public var languageCode: String {
        return baseLanguageCode
    }
    
    public func isValueEqual(to rhs: TelegramLocalization) -> Bool {
        let lhs = self
        return lhs.primaryLanguage == rhs.primaryLanguage && lhs.secondaryLanguage == rhs.secondaryLanguage && lhs.baseLanguageCode == rhs.baseLanguageCode
    }
    
    public var pluralizationCode: String {
        return Self.pluralizationCode(primaryLanguage, secondaryLanguage)
    }

    private static func pluralizationCode(_ primaryLanguage: Language, _ secondaryLanguage: Language?) -> String {
        return primaryLanguage.customPluralizationCode ?? secondaryLanguage?.customPluralizationCode ?? secondaryLanguage?.languageCode ?? primaryLanguage.languageCode
    }
    
}

private func initialLanguage() -> TelegramLocalization {
    return TelegramLocalization(primaryLanguage: Language(languageCode: "en", customPluralizationCode: nil, strings: [:]), secondaryLanguage: nil, localizedName: "English")
}

private let currentLanguage = Atomic(value: initialLanguage())

public var appCurrentLanguage: TelegramLocalization {
    return currentLanguage.with { $0 }
}

private final class LanguageObservers {
    private let lock = NSLock()
    private let subscribers = Bag<Subscriber<TelegramLocalization, NoError>>()
    private var revision = 0
    private var lastDeliveredOnMain = 0

    init() {
        _ = NotificationCenter.default.addObserver(forName: NSLocale.currentLocaleDidChangeNotification, object: nil, queue: nil) { [self] _ in
            DispatchQueue.main.async { [self] in
                publish { TelegramLocalization(primaryLanguage: $0.primaryLanguage, secondaryLanguage: $0.secondaryLanguage, localizedName: $0.localizedName) }
            }
        }
    }

    func publish(_ next: (TelegramLocalization) -> TelegramLocalization) {
        lock.lock()
        let language = next(appCurrentLanguage)
        let previous = currentLanguage.swap(language)
        revision += 1
        let revision = self.revision
        let targets = subscribers.copyItems()
        lock.unlock()
        withExtendedLifetime(previous) {}

        guard !targets.isEmpty else { return }
        Queue.mainQueue().async { [self] in
            guard revision > lastDeliveredOnMain else { return }
            lastDeliveredOnMain = revision
            for target in targets {
                guard lastDeliveredOnMain == revision else { return }
                target.putNext(language)
            }
        }
    }

    func subscribe(_ subscriber: Subscriber<TelegramLocalization, NoError>) -> Disposable {
        lock.lock()
        let current = appCurrentLanguage
        let revision = self.revision
        let index = subscribers.add(subscriber)
        lock.unlock()

        Queue.mainQueue().async { [self] in
            if revision >= lastDeliveredOnMain {
                subscriber.putNext(current)
            }
        }
        return ActionDisposable { [self] in
            lock.lock()
            subscribers.remove(index)
            lock.unlock()
        }
    }
}

private let languageObservers = LanguageObservers()
private let languageUpdates = Signal<TelegramLocalization, NoError>(languageObservers.subscribe)

public var languageSignal:Signal<TelegramLocalization, NoError> {
    return languageUpdates
}

private let englishCatalogFile = "Localizable.strings"
private let englishCatalogCopyName = "en-catalog.lproj"

private let _englishCatalogCopyDirectory = Atomic<URL?>(value: nil)

public func setEnglishCatalogCopyDirectory(_ url: URL?) {
    _ = _englishCatalogCopyDirectory.swap(url)
}

func containingAppBundleURL(of bundleURL: URL) -> URL? {
    guard bundleURL.pathExtension == "appex" else {
        return nil
    }
    let plugIns = bundleURL.deletingLastPathComponent()
    let contents = plugIns.deletingLastPathComponent()
    guard plugIns.lastPathComponent == "PlugIns", contents.lastPathComponent == "Contents" else {
        return nil
    }
    return contents.deletingLastPathComponent()
}

private func resolveEnglishCatalogDirectory() -> URL? {
    let places = [
        Bundle.main.url(forResource: "en", withExtension: "lproj"),
        containingAppBundleURL(of: Bundle.main.bundleURL)?.appendingPathComponent("Contents/Resources/en.lproj"),
        _englishCatalogCopyDirectory.with({ $0 })?.appendingPathComponent(englishCatalogCopyName)
    ]
    return places.compactMap { $0 }.first { FileManager.default.isReadableFile(atPath: $0.appendingPathComponent(englishCatalogFile).path) }
}

private func propertyListStrings(_ data: Data) -> [String: String]? {
    return (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: String]
}

enum EnglishFallbackCatalog {
    case packed(BinaryPlistStringTable)
    case table(LocalizedStringTable)
    case bundle(Bundle)
    case main

    init(directory: URL?) {
        guard let directory = directory else {
            self = .main
            return
        }
        if let data = try? NSData(contentsOf: directory.appendingPathComponent(englishCatalogFile), options: .mappedIfSafe) {
            if let packed = BinaryPlistStringTable(data: data) {
                self = .packed(packed)
                return
            }
            if let strings = propertyListStrings(data as Data) {
                self = .table(LocalizedStringTable(strings))
                return
            }
        }
        if let bundle = Bundle(url: directory) {
            self = .bundle(bundle)
        } else {
            self = .main
        }
    }

    func resolve(_ key: String, asciiHash: UInt64? = nil) -> String {
        switch self {
        case let .packed(table):
            return table[key, asciiHash] ?? key
        case let .table(table):
            return table[key, asciiHash] ?? key
        case let .bundle(bundle):
            return NSLocalizedString(key, bundle: bundle, comment: "")
        case .main:
            return NSLocalizedString(key, comment: "")
        }
    }
}

private let _englishFallback = EnglishFallbackCatalog(directory: resolveEnglishCatalogDirectory())

#if DEBUG
private let _checkoutEnglishEdits = Atomic<LocalizedStringTable?>(value: nil)

public func reloadEnglishCatalog(from file: URL) -> [String: String]? {
    guard let data = try? Data(contentsOf: file), let strings = propertyListStrings(data) else { return nil }
    let edits = strings.filter { key, value in _englishFallback.resolve(key) != value }
    _ = _checkoutEnglishEdits.swap(edits.isEmpty ? nil : LocalizedStringTable(edits))
    return edits
}
#endif

private func resolveEnglish(_ key: String, asciiHash: UInt64? = nil) -> String {
    #if DEBUG
    if let edited = _checkoutEnglishEdits.with({ $0 })?[key, asciiHash] {
        return edited
    }
    #endif
    return _englishFallback.resolve(key, asciiHash: asciiHash)
}

public func mirrorEnglishCatalog(into directory: URL) {
    guard let source = Bundle.main.url(forResource: "en", withExtension: "lproj")?.appendingPathComponent(englishCatalogFile), let data = try? Data(contentsOf: source, options: .mappedIfSafe) else {
        return
    }
    let folder = directory.appendingPathComponent(englishCatalogCopyName)
    let target = folder.appendingPathComponent(englishCatalogFile)
    if let existing = try? Data(contentsOf: target, options: .mappedIfSafe), existing == data {
        return
    }
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try? data.write(to: target, options: .atomic)
}

#if os(macOS)
internal let systemNamesComputer = false
#else
internal let systemNamesComputer = true
#endif

private func computerText(_ key: String, asciiHash: UInt64?, primary: Language, secondary: Language?) -> String? {
    let own = key + "_computer", english = resolveEnglish(own)
    guard english != own else { return nil }
    for language in [primary, secondary] {
        if let text = language?.table[own, nil], !text.isEmpty { return text }
        if let text = language?.table[key, asciiHash], !text.isEmpty {
            return text == resolveEnglish(key, asciiHash: asciiHash) ? english : folderText(text, english: english, folder: language?.table["AppDelegate.ShowFolder"])
        }
    }
    return english
}

private func folderText(_ text: String, english: String, folder: String?) -> String? {
    let button = resolveEnglish("Context.ShowInFinder_computer")
    guard let folder, !folder.isEmpty, english.contains(button) else { return nil }
    guard english != button else { return folder }
    guard let start = text.firstIndex(of: "["), let end = text[start...].firstIndex(of: "]") else { return nil }
    return text.replacingCharacters(in: text.index(after: start) ..< end, with: folder)
}

internal func _LocalizedStringFor(_ key: String, asciiHash: UInt64? = nil, primary: Language, secondary: Language?, returnNilIfMissing: Bool = false, namesComputer: Bool = systemNamesComputer) -> String? {
    if namesComputer, let text = computerText(key, asciiHash: asciiHash, primary: primary, secondary: secondary) { return text }
    #if DEBUG
    if primary.languageCode == "en", let edited = _checkoutEnglishEdits.with({ $0 })?[key, asciiHash] {
        return edited
    }
    #endif
    if primary.table.count > 0, let value = primary.table[key, asciiHash], !value.isEmpty {
        return value
    }
    if let value = secondary?.table[key, asciiHash], !value.isEmpty {
        return value
    }
    let resolved = resolveEnglish(key, asciiHash: asciiHash)
    if returnNilIfMissing && resolved == key {
        return nil
    }
    return resolved
}

private let pluginLocalizationBundles: [String: Bundle] = Dictionary(uniqueKeysWithValues:
    ["de", "es", "it", "nl", "pt-BR", "ru", "uk"].compactMap { language in
        guard let url = Bundle.main.url(forResource: language, withExtension: "lproj"),
              let bundle = Bundle(url: url) else { return nil }
        return (language, bundle)
    }
)

public func _NSLocalizedString(_ key: String) -> String {
    let language = appCurrentLanguage
    if key.hasPrefix("Plugins.") {
        let code = language.primaryLanguage.languageCode.lowercased()
        let bundleCode = code.hasPrefix("pt") ? "pt-BR" : String(code.prefix(2))
        if let value = pluginLocalizationBundles[bundleCode]?.localizedString(forKey: key, value: nil, table: nil),
           value != key { return value }
        return resolveEnglish(key)
    }
    return _LocalizedStringFor(key, primary: language.primaryLanguage, secondary: language.secondaryLanguage) ?? key
}

public func NativeLocalization(_ key: String) -> String {
    return resolveEnglish(key)
}
