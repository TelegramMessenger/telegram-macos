import SwiftSignalKit
import TelegramCore
import NumberPluralization
import Strings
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

public class Language : Equatable {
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

public func ==(lhs:Language, rhs:Language) -> Bool {
    return lhs === rhs
}
private let ZeroValueHolder = "_ZeroValueHolder"
private let _otherSuffix = "_other"

public func translate(key: String, _ args: [CVarArg]) -> String {
    var args = args

    // Snapshot the language ONCE per call. Each `appCurrentLanguage` access
    // takes the Atomic lock — looking up `_NSLocalizedString` four times
    // would otherwise lock four times. Local snapshot is also safe because a
    // mid-call language switch would race with the result anyway.
    let language = appCurrentLanguage
    let primary = language.primaryLanguage
    let secondary = language.secondaryLanguage

    let format: String = resolveFormat(
        key: key,
        args: args,
        primary: primary,
        secondary: secondary,
        pluralizationCode: language.pluralizationCode
    ) ?? "UndefinedKey"

    if format == "UndefinedKey" {
        return format
    }

    let ranges = extractArgumentRanges(format)
    var formatted = format
    while ranges.count != args.count, !args.isEmpty {
        args.removeFirst()
    }
    let argIndexes = ranges.sorted(by: { lhs, rhs -> Bool in
        return lhs.2 < rhs.2
    })

    var argValues: [String] = args.map { "\($0)" }

    for index in argIndexes.map({ $0.0 }) {
        if !args.isEmpty {
            argValues[index] = "\(args.removeFirst())"
        }
    }

    for range in ranges.reversed() {
        if !argValues.isEmpty {
            let value = argValues.removeLast()
            formatted = formatted.nsstring.replacingCharacters(in: range.1, with: value)
        } else {
            formatted = formatted.nsstring.replacingCharacters(in: range.1, with: "")
        }
    }
    return formatted
}

@inline(__always)
private func resolveFormat(key: String, args: [CVarArg], primary: Language, secondary: Language?, pluralizationCode: String) -> String? {
    if !key.hasSuffix(_otherSuffix) {
        return _LocalizedStringFor(key, primary: primary, secondary: secondary)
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
        return _LocalizedStringFor(key, primary: primary, secondary: secondary)
    }

    // `_other` is the known suffix (we early-exited otherwise). Avoid
    // `range(of:)`/substring slicing — `dropLast` is a plain index op.
    let baseKey = String(key.dropLast(_otherSuffix.count))
    let count32 = Int32(min(count, Int(Int32.max)))

    if count32 == 0 {
        if let value = _LocalizedStringFor(baseKey + ZeroValueHolder, primary: primary, secondary: secondary, returnNilIfMissing: true) {
            return value
        }
    }

    let code = languageCodehash(pluralizationCode)
    let pluralForm = "_\(presentationStringsPluralizationForm(code, count32).name)"
    let pluralKey = baseKey + pluralForm
    if let value = _LocalizedStringFor(pluralKey, primary: primary, secondary: secondary, returnNilIfMissing: true) {
        return value
    }
    return _LocalizedStringFor(key, primary: primary, secondary: secondary)
}

private let argumentRegex = try! NSRegularExpression(pattern: "(%(((\\d+)\\$)?)([0-9])%(((\\d+)\\$)?)([@df]))|(%(((\\d+)\\$)?)([@df]))", options: [])
internal func extractArgumentRanges(_ value: String) -> [(Int, NSRange, Int)] {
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

public final class TelegramLocalization : Equatable {
    
    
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
    
    public static func == (lhs: TelegramLocalization, rhs: TelegramLocalization) -> Bool {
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

    func resolve(_ key: String) -> String {
        switch self {
        case let .packed(table):
            return table[key] ?? key
        case let .table(table):
            return table[key] ?? key
        case let .bundle(bundle):
            return NSLocalizedString(key, bundle: bundle, comment: "")
        case .main:
            return NSLocalizedString(key, comment: "")
        }
    }
}

private let _englishFallback = EnglishFallbackCatalog(directory: resolveEnglishCatalogDirectory())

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
internal func _LocalizedStringFor(_ key: String, primary: Language, secondary: Language?, returnNilIfMissing: Bool = false) -> String? {
    if let value = primary.table[key], !value.isEmpty {
        return value
    }
    if let value = secondary?.table[key], !value.isEmpty {
        return value
    }
    let resolved = _englishFallback.resolve(key)
    if returnNilIfMissing && resolved == key {
        return nil
    }
    return resolved
}

public func _NSLocalizedString(_ key: String) -> String {
    let language = appCurrentLanguage
    return _LocalizedStringFor(key, primary: language.primaryLanguage, secondary: language.secondaryLanguage) ?? key
}

public func NativeLocalization(_ key: String) -> String {
    return _englishFallback.resolve(key)
}


public func strings() -> L10n.Type {
    return L10n.self
}
