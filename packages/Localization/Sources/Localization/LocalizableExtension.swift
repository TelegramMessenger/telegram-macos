import SwiftSignalKit
import TelegramCore
import NumberPluralization
import Strings
import IdentifiedEquatable
import Foundation

extension Int {
    func description() -> String {
        return "\(self)"
    }
    
}
extension Int32 {
    var description:String {
        return "\(self)"
    }
}
extension Float {
    var description:String {
        return "\(self)"
    }
}
extension Double {
    var description:String {
        return "\(self)"
    }
}


 func tr(_ string: String) -> String {
    return string
}

private func tableFromLocalization(_ value: Localization) -> LocalizedStringTable {
    var builder = LocalizedStringTable.Builder(capacity: value.entries.count)
    for entry in value.entries {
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

public func applyUILocalization(_ settings: LocalizationSettings) {
    let primaryLanguage = Language(languageCode: settings.primaryComponent.languageCode, customPluralizationCode: settings.primaryComponent.customPluralizationCode, table: tableFromLocalization(settings.primaryComponent.localization))
    let secondaryLanguage = settings.secondaryComponent != nil ? Language(languageCode: settings.secondaryComponent!.languageCode, customPluralizationCode: settings.secondaryComponent!.customPluralizationCode, table: tableFromLocalization(settings.secondaryComponent!.localization)) : nil
    
    let language = TelegramLocalization(primaryLanguage: primaryLanguage, secondaryLanguage: secondaryLanguage, localizedName: settings.primaryComponent.localizedName)
    _ = _appCurrentLanguage.swap(language)
    languagePromise.set(.single(language))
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
private let ZeroValueHolder = "_ZeroValueHolder"
private let _otherSuffix = "_other"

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
        pluralizationCode: language.pluralizationCode
    ) ?? "UndefinedKey"

    let capture = LocalizedArguments.active
    if format == "UndefinedKey" {
        capture?.range = nil
        return format
    }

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
        for entry in entries.reversed() where entry.text == text {
            return entry.range
        }
        return nil
    }
}

public enum LocalizedArguments {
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
}

#if DEBUG
public func formatLoomCheckoutString(_ key: String, _ args: [CVarArg], localized: (String) -> String?) -> String? {
    guard key.hasSuffix(_otherSuffix), let count = args.lazy.compactMap({ $0 as? Int }).first else {
        return localized(key).map { applyArguments($0, args) }
    }
    let language = appCurrentLanguage
    let base = String(key.dropLast(_otherSuffix.count))
    let count32 = Int32(clamping: count)
    let form = presentationStringsPluralizationForm(languageCodehash(language.pluralizationCode), count32).name
    let candidates = count32 == 0 ? [base + ZeroValueHolder, base + "_" + form] : [base + "_" + form]
    for candidate in candidates where candidate != key {
        if let edited = localized(candidate) { return applyArguments(edited, args) }
        if _LocalizedStringFor(candidate, primary: language.primaryLanguage, secondary: language.secondaryLanguage, returnNilIfMissing: true) != nil {
            return nil
        }
    }
    return localized(key).map { applyArguments($0, args) }
}
#endif

internal func applyArguments(_ format: String, _ args: [CVarArg], capture: LocalizedTextRecorder? = nil) -> String {
    capture?.range = nil
    let layout = argumentLayout(format)
    let count = layout.ranges.count
    if count == 0 {
        return format
    }
    var values = [String](repeating: "", count: count)
    if args.count >= count {
        let offset = args.count - count
        for index in 0 ..< count {
            values[layout.order[index]] = "\(args[offset + index])"
        }
    }
    let source = format as NSString
    let result = NSMutableString(capacity: source.length)
    var cursor = 0
    for index in 0 ..< count {
        let range = layout.ranges[index]
        result.append(source.substring(with: NSRange(location: cursor, length: range.location - cursor)))
        if let capture, capture.range == nil, !capture.value.isEmpty, values[index] == capture.value {
            capture.range = NSRange(location: result.length, length: (values[index] as NSString).length)
        }
        result.append(values[index])
        cursor = NSMaxRange(range)
    }
    result.append(source.substring(from: cursor))
    return result as String
}

@inline(__always)
private func resolveFormat(
    key: String,
    asciiHash: UInt64?,
    pluralHashes: LocalizedPluralHashes?,
    args: [CVarArg],
    primary: Language,
    secondary: Language?,
    pluralizationCode: String
) -> String? {
    if !key.hasSuffix(_otherSuffix) {
        return _LocalizedStringFor(key, asciiHash: asciiHash, primary: primary, secondary: secondary)
    }

    // `_other`-suffixed key: locate the first numeric arg, derive the
    // language's plural form, and try the more specific key first. The
    // previous implementation walked `args` with a flagged loop just to grab
    // the first Int — same here but kept tight.
    var resolvedCount: Int?
    for arg in args {
        if let count = arg as? Int {
            resolvedCount = count
            break
        }
    }
    guard let count = resolvedCount else {
        return _LocalizedStringFor(key, asciiHash: asciiHash, primary: primary, secondary: secondary)
    }

    // `_other` is the known suffix (we early-exited otherwise). Avoid
    // `range(of:)`/substring slicing — `dropLast` is a plain index op.
    let baseKey = String(key.dropLast(_otherSuffix.count))
    let count32 = Int32(clamping: count)

    if count32 == 0, let value = _LocalizedStringFor(
        baseKey + ZeroValueHolder,
        asciiHash: pluralHashes?.zeroHolder,
        primary: primary,
        secondary: secondary,
        returnNilIfMissing: true
    ) {
        return value
    }

    let code = languageCodehash(pluralizationCode)
    let pluralForm = presentationStringsPluralizationForm(code, count32)
    if pluralForm != .other, let value = _LocalizedStringFor(
        baseKey + "_" + pluralForm.name,
        asciiHash: pluralHashes?.hash(for: pluralForm),
        primary: primary,
        secondary: secondary,
        returnNilIfMissing: true
    ) {
        return value
    }
    return _LocalizedStringFor(key, asciiHash: asciiHash, primary: primary, secondary: secondary)
}

private let argumentRegex = try! NSRegularExpression(pattern: "(%(((\\d+)\\$)?)([0-9])%(((\\d+)\\$)?)([@df]))|(%(((\\d+)\\$)?)([@df]))", options: [])
private let argumentLayoutLock = NSLock()
private var argumentLayoutCache: [String: ArgumentLayout] = [:]

struct ArgumentLayout {
    let ranges: [NSRange]
    let order: [Int]
}

internal func argumentLayout(_ value: String) -> ArgumentLayout {
    argumentLayoutLock.lock()
    if let cached = argumentLayoutCache[value] {
        argumentLayoutLock.unlock()
        return cached
    }
    argumentLayoutLock.unlock()
    let ranges = scanArgumentRanges(value)
    let result = ArgumentLayout(ranges: ranges.map { $0.1 }, order: ranges.sorted(by: { lhs, rhs -> Bool in
        return lhs.2 < rhs.2
    }).map { $0.0 })
    argumentLayoutLock.lock()
    if argumentLayoutCache.count >= 4096 {
        argumentLayoutCache.removeAll()
    }
    argumentLayoutCache[value] = result
    argumentLayoutLock.unlock()
    return result
}

internal func scanArgumentRanges(_ value: String) -> [(Int, NSRange, Int)] {
    var result: [(Int, NSRange, Int)] = []
    let string = value as NSString
    let matches = argumentRegex.matches(in: string as String, options: [], range: NSRange(location: 0, length: string.length))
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
    result.sort(by: { $0.1.location < $1.1.location })
    return result
}

public final class TelegramLocalization : ValueEquatable {
    
    
    public let primaryLanguage: Language
    public let secondaryLanguage: Language?
    public let baseLanguageCode: String
    public let localizedName: String
    public init(primaryLanguage: Language, secondaryLanguage: Language?, localizedName: String) {
        self.primaryLanguage = primaryLanguage
        self.secondaryLanguage = secondaryLanguage
        self.localizedName = localizedName
        self.baseLanguageCode = secondaryLanguage?.languageCode ?? primaryLanguage.languageCode
    }
    
    public var languageCode: String {
        return baseLanguageCode
    }
    
    public func isValueEqual(to rhs: TelegramLocalization) -> Bool {
        let lhs = self
        return lhs.primaryLanguage == rhs.primaryLanguage && lhs.secondaryLanguage == rhs.secondaryLanguage && lhs.baseLanguageCode == rhs.baseLanguageCode
    }
    
    public var pluralizationCode: String {
        return primaryLanguage.customPluralizationCode ?? secondaryLanguage?.customPluralizationCode ?? secondaryLanguage?.languageCode ?? primaryLanguage.languageCode
    }
    
}

private let _appCurrentLanguage:Atomic<TelegramLocalization> = Atomic(value: TelegramLocalization(primaryLanguage: Language(languageCode: "en", customPluralizationCode: nil, strings: [:]), secondaryLanguage: nil, localizedName: "English"))
public var appCurrentLanguage:TelegramLocalization {
    return _appCurrentLanguage.modify {$0}
}
private let languagePromise:Promise<TelegramLocalization> = Promise(appCurrentLanguage)

public var languageSignal:Signal<TelegramLocalization, NoError> {
    return languagePromise.get() |> distinctUntilChanged |> deliverOnMainQueue
}

private let englishCatalogFile = "Localizable.strings"
private let englishCatalogCopyName = "en-catalog.lproj"

private let _englishCatalogCopyDirectory = Atomic<URL?>(value: nil)

public func setEnglishCatalogCopyDirectory(_ url: URL?) {
    _ = _englishCatalogCopyDirectory.swap(url)
}

private func englishCatalogDirectory(_ directory: URL) -> URL? {
    let file = directory.appendingPathComponent(englishCatalogFile).path
    guard FileManager.default.isReadableFile(atPath: file) else {
        return nil
    }
    return directory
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
    if let url = Bundle.main.url(forResource: "en", withExtension: "lproj"), let directory = englishCatalogDirectory(url) {
        return directory
    }
    if let app = containingAppBundleURL(of: Bundle.main.bundleURL), let directory = englishCatalogDirectory(app.appendingPathComponent("Contents/Resources/en.lproj")) {
        return directory
    }
    if let copy = _englishCatalogCopyDirectory.with({ $0 }), let directory = englishCatalogDirectory(copy.appendingPathComponent(englishCatalogCopyName)) {
        return directory
    }
    return nil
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
            let table: LocalizedStringTable? = autoreleasepool {
                guard let dictionary = (try? PropertyListSerialization.propertyList(from: data as Data, options: [], format: nil)) as? NSDictionary else {
                    return nil
                }
                var builder = LocalizedStringTable.Builder(capacity: dictionary.count)
                var valid = true
                dictionary.enumerateKeysAndObjects { key, value, stop in
                    if let key = key as? String, let value = value as? String {
                        builder.set(value, forKey: key)
                    } else {
                        valid = false
                        stop.pointee = true
                    }
                }
                return valid ? LocalizedStringTable(builder) : nil
            }
            if let table = table {
                self = .table(table)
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
    let edits: [String: String]? = autoreleasepool {
        guard let data = try? Data(contentsOf: file),
              let strings = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: String] else {
            return nil
        }
        return strings.filter { key, value in _englishFallback.resolve(key) != value }
    }
    if let edits {
        _ = _checkoutEnglishEdits.swap(edits.isEmpty ? nil : LocalizedStringTable(edits))
    }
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

/// Single combined lookup used by `translate`. Returning `String?` lets the
/// caller skip a second exist+fetch round-trip when a key is missing.
/// When `returnNilIfMissing` is false, mirrors `_NSLocalizedString` and
/// returns the raw key as a last resort (matches `NSLocalizedString` default
/// behavior when the key is absent from the bundle).
internal func _LocalizedStringFor(_ key: String, asciiHash: UInt64? = nil, primary: Language, secondary: Language?, returnNilIfMissing: Bool = false) -> String? {
    #if DEBUG
    if primary.languageCode == "en", let edited = _checkoutEnglishEdits.with({ $0 })?[key, asciiHash] {
        return edited
    }
    #endif
    if let value = primary.table[key, asciiHash], !value.isEmpty {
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
