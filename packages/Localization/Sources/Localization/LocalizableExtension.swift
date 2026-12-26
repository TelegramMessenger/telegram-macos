import SwiftSignalKit
import TelegramCore
import NumberPluralization
import Strings
import Foundation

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
        languageObservers.publish(TelegramLocalization(primaryLanguage: primaryLanguage, secondaryLanguage: secondaryLanguage, localizedName: settings.primaryComponent.localizedName))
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

@available(macOS 26.0, *)
private func applyInlineArguments(_ format: String, _ bytes: Span<UInt8>, firstPercent: Int, args: [CVarArg], capture: LocalizedTextRecorder?) -> String? {
    var slots = InlineArray<8, (range: Range<String.Index>, position: Int)>(repeating: (format.startIndex..<format.startIndex, 0))
    var count = 0
    var start = firstPercent
    var lastPosition = 0
    var ordered = true
    while start < bytes.count {
        var typeIndex = start + 1
        if typeIndex == bytes.count { break }
        var position = count
        if bytes[typeIndex] >= UInt8(ascii: "0"), bytes[typeIndex] <= UInt8(ascii: "9"),
           typeIndex + 2 < bytes.count, bytes[typeIndex + 1] == UInt8(ascii: "$") {
            position = Int(bytes[typeIndex] - UInt8(ascii: "0"))
            typeIndex += 2
        }
        let code = bytes[typeIndex]
        if code == UInt8(ascii: "@") || code == UInt8(ascii: "d") || code == UInt8(ascii: "f") {
            let lower = format.utf8.index(format.startIndex, offsetBy: start)
            let upper = format.utf8.index(format.startIndex, offsetBy: typeIndex + 1)
            guard count < slots.count else { return nil }
            if position < lastPosition {
                ordered = false
            }
            lastPosition = position
            slots[count] = (lower..<upper, position)
            count += 1
            start = typeIndex + 1
        } else {
            guard code < 128, !(UInt8(ascii: "0")...UInt8(ascii: "9")).contains(code) else { return nil }
            start = typeIndex
        }
        while start < bytes.count && bytes[start] != UInt8(ascii: "%") {
            start += 1
        }
    }
    guard count > 0 else { return format }
    let args = args.count < count ? sharedArguments(args, in: format) : args
    var result = ""
    let offset = args.count - count
    var cursor = format.startIndex
    for index in 0..<count {
        let slot = slots[index]
        let range = slot.range
        var argument = index
        if !ordered {
            argument = 0
            for other in 0..<count {
                if (slots[other].position, other) < (slot.position, index) {
                    argument += 1
                }
            }
        }
        let value = offset < 0 ? "" : argumentText(args[offset + argument])
        if index == 0, count > 1 {
            result.reserveCapacity(bytes.count + value.utf8.count - 2)
        }
        if cursor < range.lowerBound {
            if count == 1 {
                result = String(format[..<range.lowerBound])
            } else {
                result.append(contentsOf: format[cursor..<range.lowerBound])
            }
        }
        if let capture, capture.range == nil, !capture.value.isEmpty, value == capture.value {
            capture.range = NSRange(location: result.utf16.count, length: value.utf16.count)
        }
        result.append(value)
        cursor = range.upperBound
    }
    if cursor < format.endIndex {
        result.append(contentsOf: format[cursor...])
    }
    return result
}

private func sharedArguments(_ args: [CVarArg], in format: String) -> [CVarArg] {
    let positions = scanArgumentRanges(format).map { $0.2 }.sorted(), distinct = Set(positions).sorted()
    let values = Dictionary(uniqueKeysWithValues: zip(distinct, args.suffix(distinct.count)))
    return positions.compactMap { values[$0] }
}

internal func applyArguments(_ format: String, _ args: [CVarArg], capture: LocalizedTextRecorder? = nil) -> String {
    capture?.range = nil
    if #available(macOS 26.0, *), format.isContiguousUTF8 {
        let bytes = format.utf8Span.span
        var index = 0
        while index < bytes.count {
            if bytes[index] == UInt8(ascii: "%") {
                return applyInlineArguments(format, bytes, firstPercent: index, args: args, capture: capture)
                    ?? applyCachedArguments(format, source: format as NSString, args, capture: capture)
            }
            index += 1
        }
        return format
    }
    let source = format as NSString
    if source.range(of: "%", options: .literal).location == NSNotFound {
        return format
    }
    return applyCachedArguments(format, source: source, args, capture: capture)
}

private func applyCachedArguments(_ format: String, source: NSString, _ args: [CVarArg], capture: LocalizedTextRecorder?) -> String {
    let layout = argumentLayout(source)
    guard !layout.isEmpty else { return format }
    if layout.count == 1 {
        let value = args.last.map(argumentText) ?? ""
        let range = layout[0].range
        if let capture, !capture.value.isEmpty, value == capture.value {
            capture.range = NSRange(location: range.location, length: value.utf16.count)
        }
        if #available(macOS 10.15, *), format.isContiguousUTF8, let bounds = Range(range, in: format) {
            var result = format
            result.replaceSubrange(bounds, with: value)
            return result
        }
        return source.replacingCharacters(in: range, with: value)
    }
    func appendLiteral(_ slice: NSRange, to result: inout String) {
        if #available(macOS 10.15, *), format.isContiguousUTF8, let bounds = Range(slice, in: format) {
            result.append(contentsOf: format[bounds])
        } else {
            result.append(source.substring(with: slice))
        }
    }
    var result = ""
    result.reserveCapacity(format.utf8.count)
    let args = args.count < layout.count ? sharedArguments(args, in: format) : args
    let offset = args.count - layout.count
    var cursor = 0
    for slot in layout {
        let range = slot.range
        if cursor < range.location {
            appendLiteral(NSRange(location: cursor, length: range.location - cursor), to: &result)
        }
        let value = offset < 0 ? "" : argumentText(args[offset + slot.index])
        if let capture, capture.range == nil, !capture.value.isEmpty, value == capture.value {
            capture.range = NSRange(location: result.utf16.count, length: value.utf16.count)
        }
        result.append(value)
        cursor = NSMaxRange(range)
    }
    if cursor < source.length {
        appendLiteral(NSRange(location: cursor, length: source.length - cursor), to: &result)
    }
    return result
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
    if args.isEmpty || !key.hasSuffix(_otherSuffix) {
        return _LocalizedStringFor(key, asciiHash: asciiHash, primary: primary, secondary: secondary)
    }

    guard let count = args.lazy.compactMap({ $0 as? Int }).first else {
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
        let omitsCount = argumentLayout(singular as NSString).count < argumentLayout(general as NSString).count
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
private let argumentLayoutLock = NSLock()
private var argumentLayoutCache: [NSString: [ArgumentSlot]] = [:]
private var largeArgumentLayouts: [(key: NSString, bytes: Int)] = []
private var largeArgumentLayoutBytes = 0

private struct ArgumentSlot {
    let range: NSRange
    var index: Int
}

@inline(never)
private func simpleArgumentRanges(_ value: NSString) -> [(Int, NSRange, Int)]? {
    let length = value.length
    guard length <= 1024 else { return nil }
    let digits = UInt16(UInt8(ascii: "0"))...UInt16(UInt8(ascii: "9"))
    var result: [(Int, NSRange, Int)] = []
    var start = 0
    while start < length - 1 {
        let percent = value.range(of: "%", options: .literal, range: NSRange(location: start, length: length - start)).location
        guard percent != NSNotFound, percent + 1 < length else { break }
        var end = percent + 1
        var position = result.count
        var code = value.character(at: end)
        if digits.contains(code) {
            position = 0
            repeat {
                guard end - percent <= 9 else { return nil }
                position = position * 10 + Int(code - digits.lowerBound)
                end += 1
                guard end < length else { return nil }
                code = value.character(at: end)
            } while digits.contains(code)
            guard code == UInt8(ascii: "$"), end + 1 < length else { return nil }
            end += 1
            code = value.character(at: end)
        }
        if code == UInt8(ascii: "@") || code == UInt8(ascii: "d") || code == UInt8(ascii: "f") {
            start = end + 1
            result.append((result.count, NSRange(location: percent, length: start - percent), position))
        } else {
            guard code < 128, end == percent + 1 else { return nil }
            start = end
        }
    }
    return result
}

private func argumentLayout(_ value: NSString) -> [ArgumentSlot] {
    argumentLayoutLock.lock()
    if let cached = argumentLayoutCache[value] {
        argumentLayoutLock.unlock()
        return cached
    }
    argumentLayoutLock.unlock()
    let ranges = simpleArgumentRanges(value) ?? scanArgumentRanges(value as String)
    var result = ranges.map { ArgumentSlot(range: $0.1, index: $0.0) }
    if ranges.indices.dropFirst().contains(where: { ranges[$0 - 1].2 > ranges[$0].2 }) {
        for (index, match) in ranges.sorted(by: { $0.2 < $1.2 }).enumerated() {
            result[match.0].index = index
        }
    }
    let estimatedBytes = value.length * MemoryLayout<UInt16>.stride + result.count * MemoryLayout<ArgumentSlot>.stride
    let largeLayoutBudget = 128 * 1024
    guard estimatedBytes <= largeLayoutBudget else { return result }
    argumentLayoutLock.lock()
    if argumentLayoutCache.count >= 4096 {
        argumentLayoutCache.removeAll()
        largeArgumentLayouts.removeAll()
        largeArgumentLayoutBytes = 0
    }
    if argumentLayoutCache.updateValue(result, forKey: value) == nil, estimatedBytes > 1024 {
        largeArgumentLayouts.append((value, estimatedBytes))
        largeArgumentLayoutBytes += estimatedBytes
        while largeArgumentLayoutBytes > largeLayoutBudget {
            let oldest = largeArgumentLayouts.removeFirst()
            largeArgumentLayoutBytes -= oldest.bytes
            argumentLayoutCache.removeValue(forKey: oldest.key)
        }
    }
    argumentLayoutLock.unlock()
    return result
}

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

    func publish(_ language: TelegramLocalization) {
        lock.lock()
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
        if let text = language?.table[key, asciiHash], !text.isEmpty { return text == resolveEnglish(key, asciiHash: asciiHash) ? english : nil }
    }
    return english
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
    switch key {
    case "ChatList.Filter.EmptyFocus", "FocusFilter.Unavailable.Title", "FocusFilter.Unavailable.Message":
        // These keys may not be available in the downloaded language pack yet.
        for code in [primary.languageCode, secondary?.languageCode].compactMap({ $0 }) {
            let language = code.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first
            if language == "en" { break }
            if language == "ru", let value = localizationBundles["ru"]?.localizedString(forKey: key, value: nil, table: nil),
               !value.isEmpty, value != key { return value }
        }
    default:
        break
    }
    let resolved = resolveEnglish(key, asciiHash: asciiHash)
    if returnNilIfMissing && resolved == key {
        return nil
    }
    return resolved
}

private let localizationBundles: [String: Bundle] = Dictionary(uniqueKeysWithValues:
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
        if let value = localizationBundles[bundleCode]?.localizedString(forKey: key, value: nil, table: nil),
           value != key { return value }
        return resolveEnglish(key)
    }
    return _LocalizedStringFor(key, primary: language.primaryLanguage, secondary: language.secondaryLanguage) ?? key
}

public func NativeLocalization(_ key: String) -> String {
    return resolveEnglish(key)
}
