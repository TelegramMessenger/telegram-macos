import Foundation
import LoomCore

enum AppDataStep {
    case identity
    case peerId, optionalPeerId, emptyOrPeerId
    case collectionId, optionalCollectionId
    case messageId, sessionKey
    case peerIds(limit: Int, nonEmpty: Bool = false, dedupe: Bool = true)
    case text(limit: Int, nonEmpty: Bool = false, nullEmpty: Bool = false, maxChars: Int? = nil, maxUTF16: Int? = nil, trimmed: Bool = false, prefixes: [String]? = nil, nonEmptyPrefix: Bool = false, exclude: String? = nil)
    case choices([String])
    case intChoices([Int])
    case intRange(min: Int, max: Int, coerce: Bool = true)
    case intClamp(min: Int, max: Int)
    case doubleRange(min: Double, max: Double, exclusiveMin: Bool = false, exclusiveMax: Bool = false, preserve: Bool = false)
    case int64String(min: Int64? = nil, max: Int64? = nil, nonZero: Bool = false, coerce: Bool = false, exact: Bool = false)
    case username(stripAt: Bool = false)
    case botUsername(lowercase: Bool = false)
    case inviteLink, languageCode, stickerKind, downloadKind, notificationCategory, notificationToggle, businessMessageKind
    case businessRecipients, businessCategories, businessHours, coordinate, optionalCoordinate
    case entities, reaction, toneId, optionalToneId, toneTarget, proxyServer, adminRights, truthy
    case pollOptions, shareStyle, uuid, animatedEmojiKey
    case shortcutEntries(String)
    indirect case nullable(AppDataStep)
    indirect case array(AppDataStep, max: Int? = nil, nonEmpty: Bool = false, unique: Bool = false)

    func apply(_ value: Value) -> Value? {
        switch self {
        case .identity: return value
        case .peerId: return LoomAppData.peerId(value).map(Value.string)
        case .optionalPeerId: return LoomAppData.optionalPeerId(value).map(Value.string)
        case .emptyOrPeerId: return value == .string("") ? .string("") : LoomAppData.peerId(value).map(Value.string)
        case .collectionId: return LoomAppData.collectionId(value).map(Value.string)
        case .optionalCollectionId: return (value == .null || value == .string("")) ? .string("") : LoomAppData.collectionId(value).map(Value.string)
        case .messageId: return LoomAppData.messageId(value).map(Value.int)
        case .sessionKey:
            guard case let .string(text) = value, !text.isEmpty, text.utf8.count <= 128 else { return nil }
            return .string(text)
        case let .peerIds(limit, nonEmpty, dedupe):
            if dedupe {
                guard let ids = LoomAppData.peerIds(value, limit: limit), !nonEmpty || !ids.isEmpty else { return nil }
                return .list(ids.map(Value.string))
            }
            guard case let .list(items) = value, items.count <= limit, !nonEmpty || !items.isEmpty else { return nil }
            let ids = items.compactMap(LoomAppData.peerId)
            guard ids.count == items.count else { return nil }
            return .list(ids.map(Value.string))
        case let .text(limit, nonEmpty, nullEmpty, maxChars, maxUTF16, trimmed, prefixes, nonEmptyPrefix, exclude):
            if value == .null { return nullEmpty && !nonEmpty && !trimmed && prefixes == nil && exclude == nil ? .string("") : nil }
            guard case let .string(text) = value, text.utf8.count <= limit else { return nil }
            if nonEmpty && text.isEmpty { return nil }
            if let exclude, text == exclude { return nil }
            if trimmed && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil }
            if let maxChars, text.count > maxChars { return nil }
            if let maxUTF16, text.utf16.count > maxUTF16 { return nil }
            if let prefixes {
                guard let matched = prefixes.first(where: text.hasPrefix), !nonEmptyPrefix || text.count > matched.count else { return nil }
            }
            return .string(text)
        case let .choices(options):
            guard case let .string(text) = value, options.contains(text) else { return nil }
            return .string(text)
        case let .intChoices(options):
            guard let number = LoomAppData.integer(value), options.contains(number) else { return nil }
            return .int(number)
        case let .intRange(min, max, coerce):
            let number: Int?
            if coerce { number = LoomAppData.integer(value) }
            else if case let .int(raw) = value { number = raw }
            else { number = nil }
            guard let number, (min...max).contains(number) else { return nil }
            return .int(number)
        case let .intClamp(min, max):
            guard let number = LoomAppData.integer(value) else { return nil }
            return .int(Swift.min(Swift.max(number, min), max))
        case let .doubleRange(min, max, exclusiveMin, exclusiveMax, preserve):
            guard let number = value.asDouble, number.isFinite else { return nil }
            if exclusiveMin ? number <= min : number < min { return nil }
            if exclusiveMax ? number >= max : number > max { return nil }
            return preserve ? value : .double(number)
        case let .int64String(min, max, nonZero, coerce, exact):
            let number: Int64?
            if coerce { number = LoomAppData.integer(value).map(Int64.init) }
            else if case let .string(raw) = value, let parsed = Int64(raw), !exact || String(parsed) == raw { number = parsed }
            else { number = nil }
            guard let number, !nonZero || number != 0 else { return nil }
            if let min, number < min { return nil }
            if let max, number > max { return nil }
            return .string(String(number))
        case let .username(stripAt):
            guard let raw = LoomAppData.username(value) else { return nil }
            let name = stripAt && raw.hasPrefix("@") ? String(raw.dropFirst()) : raw
            return name.isEmpty ? nil : .string(name)
        case let .botUsername(lowercase):
            guard let name = LoomAppData.botUsername(value) else { return nil }
            return .string(lowercase ? name.lowercased() : name)
        case .inviteLink: return LoomAppData.inviteLink(value).map(Value.string)
        case .languageCode: return LoomAppData.languageCode(value).map(Value.string)
        case .stickerKind: return LoomAppData.stickerKind(value).map(Value.string)
        case .downloadKind: return LoomAppData.downloadKind(value).map(Value.string)
        case .notificationCategory: return LoomAppData.notificationCategory(value).map(Value.string)
        case .notificationToggle:
            guard case let .string(key) = value, LoomAppData.notificationToggles.contains(key) else { return nil }
            return .string(key)
        case .businessMessageKind: return LoomAppData.businessMessageKind(value).map(Value.string)
        case .businessRecipients: return LoomAppData.businessRecipients(value)
        case .businessCategories: return LoomAppData.businessCategories(value).map { .list($0.map(Value.string)) }
        case .businessHours: return LoomAppData.businessHours(value)
        case .coordinate: return LoomAppData.coordinate(value)
        case .optionalCoordinate: return LoomAppData.optionalCoordinate(value)
        case .entities: return LoomAppData.entities(value)
        case .reaction: return LoomAppData.reaction(value)
        case .toneId: return LoomAppData.toneId(value) ? value : nil
        case .optionalToneId:
            guard case let .string(sound) = value, sound.isEmpty || LoomAppData.toneId(value) else { return nil }
            return .string(sound)
        case .toneTarget: return LoomAppData.toneTarget(value)
        case .proxyServer: return LoomAppData.proxyServer(value)
        case .adminRights:
            guard case let .list(items) = value, items.count <= 32 else { return nil }
            let names = items.compactMap(\.asString)
            guard names.count == items.count, names.allSatisfy(LoomAppData.adminRightNames.contains) else { return nil }
            return .list(names.map(Value.string))
        case .truthy: return .bool(value.isTruthy)
        case .pollOptions: return LoomAppData.pollOptions(value) != nil ? value : nil
        case .shareStyle: return LoomShareStyle(value) != nil ? value : nil
        case .uuid: return UUID(uuidString: value.text) != nil ? value : nil
        case .animatedEmojiKey:
            guard case let .string(key) = value, !key.isEmpty, key.utf8.count <= 256 else { return nil }
            let parts = key.split(separator: "_", omittingEmptySubsequences: false)
            guard parts.count == 2, Int32(parts[0]) != nil, Int64(parts[1]) != nil else { return nil }
            return .string(key)
        case let .shortcutEntries(id): return LoomAppData.shortcutEntries(value, id: id)
        case let .nullable(inner): return value == .null ? .null : inner.apply(value)
        case let .array(inner, max, nonEmpty, unique):
            guard case let .list(items) = value, !nonEmpty || !items.isEmpty else { return nil }
            if let max, items.count > max { return nil }
            var out: [Value] = []
            out.reserveCapacity(items.count)
            for item in items {
                guard let normalized = inner.apply(item) else { return nil }
                out.append(normalized)
            }
            if unique, Set(out.map(\.text)).count != out.count { return nil }
            return .list(out)
        }
    }
}

struct AppDataSignature {
    enum Parameter {
        case string, int, number, bool, list, record, any
        case decimalID, messageID, legacyFlag
        indirect case array(Parameter), nullable(Parameter)

        func accepts(_ value: Value) -> Bool {
            switch (self, value) {
            case (.decimalID, .string), (.legacyFlag, .bool), (.legacyFlag, .string("yes")): return true
            case (.decimalID, _), (.messageID, _): return LoomAppData.integer(value) != nil
            case (.any, _), (.string, .string), (.int, .int), (.number, .int), (.bool, .bool), (.list, .list), (.record, .record): return true
            case let (.number, .double(n)): return n.isFinite
            case let (.int, .double(n)): return Int(exactly: n) != nil
            case let (.array(element), .list(items)): return items.allSatisfy(element.accepts)
            case let (.nullable(type), _): return value.isNull || type.accepts(value)
            default: return false
            }
        }
    }

    let minimum: Int
    let parameters: [Parameter]
    let steps: [AppDataStep]
    let defaults: [Value]

    init(minimum: Int, parameters: [Parameter], steps: [AppDataStep] = [], defaults: [Value] = []) {
        self.minimum = minimum
        self.parameters = parameters
        self.steps = steps
        self.defaults = defaults
    }

    func accepts(_ values: [Value]) -> Bool {
        (minimum...parameters.count).contains(values.count) && zip(parameters, values).allSatisfy { $0.accepts($1) }
    }

    func normalize(_ values: [Value]) -> [Value]? {
        guard accepts(values) else { return nil }
        var out: [Value]
        if steps.isEmpty {
            out = values
        } else {
            out = []
            out.reserveCapacity(max(values.count, minimum + defaults.count))
            for (step, value) in zip(steps, values) {
                guard let normalized = step.apply(value) else { return nil }
                out.append(normalized)
            }
            if values.count > steps.count { out.append(contentsOf: values.dropFirst(steps.count)) }
        }
        let missing = values.count - minimum
        if missing < defaults.count {
            out.append(contentsOf: defaults.dropFirst(max(0, missing)))
        }
        return out
    }
}

protocol AppDataOperation: RawRepresentable where RawValue == String {
    var signature: AppDataSignature { get }
    func canonicalize(_ values: [Value]) -> [Value]?
}

extension AppDataOperation {
    func normalized(_ values: [Value]) -> [Value]? {
        guard let checked = signature.normalize(values), let result = canonicalize(checked) else {
            #if DEBUG
            print("Rejected arguments for \(rawValue) (\(values.count) supplied)")
            #endif
            return nil
        }
        return result
    }
}

struct AppDataField<T> {
    let read: (Value) -> T?

    static var string: AppDataField<String> { .init { $0.asString } }
    static var int: AppDataField<Int> { .init { LoomAppData.integer($0) } }
    static var int64: AppDataField<Int64> { .init { LoomAppData.integer($0).map(Int64.init) } }
    static var number: AppDataField<Double> { .init { $0.asFiniteDouble } }
    static var bool: AppDataField<Bool> { .init { if case let .bool(b) = $0 { return b }; return nil } }
    static var record: AppDataField<LoomRecord> { .init { if case let .record(r) = $0 { return r }; return nil } }
    static var list: AppDataField<[Value]> { .init { $0.asList } }
    static var strings: AppDataField<[String]> { array { $0.asString } }
    static var integers: AppDataField<[Int]> { array(LoomAppData.integer) }

    private static func array<Element>(_ decode: @escaping (Value) -> Element?) -> AppDataField<[Element]> {
        .init { value in
            guard let list = value.asList else { return nil }
            let items = list.compactMap(decode)
            return items.count == list.count ? items : nil
        }
    }
}

struct AppDataDecoder {
    struct Invalid: Error {}
    private var remaining: ArraySlice<Value>
    var finished: Bool { remaining.isEmpty }

    init(_ values: [Value]) { remaining = values[...] }

    mutating func value() -> Value { remaining.popFirst() ?? .null }

    mutating func required<T>(_ field: AppDataField<T>) throws -> T {
        guard let raw = remaining.popFirst(), let result = field.read(raw) else { throw Invalid() }
        return result
    }

    mutating func optional<T>(_ field: AppDataField<T>) throws -> T? {
        guard let raw = remaining.popFirst(), !raw.isNull else { return nil }
        guard let result = field.read(raw) else { throw Invalid() }
        return result
    }
}

public extension LoomReadRequest {
    func observe<T>(_ body: (String, [Value], LoomCall, @escaping (Value) -> Void) -> T, _ call: LoomCall, _ update: @escaping (Value) -> Void) -> T {
        body(operation.rawValue, values, call, update)
    }
}

public extension LoomActionRequest {
    func perform<T>(_ body: (String, [Value], LoomCall) -> T, _ call: LoomCall) -> T { body(operation.rawValue, values, call) }
    func performRoom(_ body: (String, [Value]) -> Void) { body(String(operation.rawValue.dropFirst(6)), Array(values.dropFirst())) }
}
