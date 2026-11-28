import Foundation
import CoreGraphics

public enum DocumentNativeKind: Int32 {
    case contact = 1, passport, phone, favicon, wallpaper, sizedImage, receivedPDFPreview
    case preparedSVG
    case boundedImage
}

public struct DocumentContact: Codable {
    public struct Field: Codable {
        public enum Kind: String, Codable { case phone, email, url, postal, social, instantMessage }
        public let kind: Kind
        public let label: String?
        public let value: String
        public let identifier: String

        public init(kind: Kind, label: String?, value: String, identifier: String) {
            self.kind = kind
            self.label = label
            self.value = value
            self.identifier = identifier
        }
    }

    public let fields: [Field]
    public let givenName: String
    public let familyName: String
    public let middleName: String
    public let namePrefix: String
    public let nameSuffix: String
    public let organizationName: String
    public let jobTitle: String
    public let birthday: DateComponents?
    public let isValid: Bool

    private enum CodingKeys: String, CodingKey {
        case fields, givenName, familyName, middleName, namePrefix, nameSuffix, organizationName, jobTitle, birthday
    }

    public init(fields: [Field], organizationName: String, jobTitle: String, birthday: DateComponents?, givenName: String = "", familyName: String = "", middleName: String = "", namePrefix: String = "", nameSuffix: String = "") {
        self.fields = fields
        self.givenName = givenName
        self.familyName = familyName
        self.middleName = middleName
        self.namePrefix = namePrefix
        self.nameSuffix = nameSuffix
        self.organizationName = organizationName
        self.jobTitle = jobTitle
        self.birthday = birthday
        self.isValid = Self.validate(fields: fields, names: [givenName, familyName, middleName, namePrefix, nameSuffix, organizationName, jobTitle], birthday: birthday)
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(fields: try values.decode([Field].self, forKey: .fields), organizationName: try values.decode(String.self, forKey: .organizationName), jobTitle: try values.decode(String.self, forKey: .jobTitle), birthday: try values.decodeIfPresent(DateComponents.self, forKey: .birthday), givenName: try values.decode(String.self, forKey: .givenName), familyName: try values.decode(String.self, forKey: .familyName), middleName: try values.decode(String.self, forKey: .middleName), namePrefix: try values.decode(String.self, forKey: .namePrefix), nameSuffix: try values.decode(String.self, forKey: .nameSuffix))
    }

    private static func validate(fields: [Field], names: [String], birthday: DateComponents?) -> Bool {
        guard fields.count <= DocumentContactLimits.maximumFields, names.allSatisfy({ $0.utf16.prefix(1025).count <= 1024 }) else { return false }
        if let birthday {
            guard (0...1).contains(birthday.era ?? 1), birthday.hour == nil, birthday.minute == nil, birthday.second == nil, birthday.nanosecond == nil, birthday.weekday == nil, birthday.weekdayOrdinal == nil, birthday.quarter == nil, birthday.weekOfMonth == nil, birthday.weekOfYear == nil, birthday.yearForWeekOfYear == nil, birthday.isLeapMonth == nil else { return false }
            guard (birthday.year ?? 1) >= 1, (birthday.year ?? 1) <= 10000, (1...12).contains(birthday.month ?? 1), (1...31).contains(birthday.day ?? 1), birthday.calendar == nil, birthday.timeZone == nil else { return false }
        }
        var units = names.reduce(0) { $0 + $1.utf16.count }
        var counts: [Field.Kind: Int] = [:]
        var identifiers: Set<String> = ["job_company", "job_title", "birthday"]
        for field in fields {
            guard field.value.utf16.prefix(2049).count <= 2048, !field.identifier.isEmpty, field.identifier.utf16.prefix(129).count <= 128, (field.label?.utf16.prefix(129).count ?? 0) <= 128, identifiers.insert(field.identifier).inserted else { return false }
            counts[field.kind, default: 0] += 1
            guard counts[field.kind, default: 0] <= DocumentContactLimits.maximumFieldsPerKind else { return false }
            units += field.value.utf16.count + field.identifier.utf16.count + (field.label?.utf16.count ?? 0)
            guard units <= DocumentContactLimits.maximumTextUnits else { return false }
        }
        return true
    }
}

public struct DocumentPassport: Codable {
    public let documentType: String
    public let issuingCountry: String
    public let firstName: String
    public let lastName: String
    public let documentNumber: String
    public let nationality: String
    public let birthDate: Date
    public let gender: String
    public let expiryDate: Date

    public init(documentType: String, issuingCountry: String, firstName: String, lastName: String, documentNumber: String, nationality: String, birthDate: Date, gender: String, expiryDate: Date) {
        self.documentType = documentType
        self.issuingCountry = issuingCountry
        self.firstName = firstName
        self.lastName = lastName
        self.documentNumber = documentNumber
        self.nationality = nationality
        self.birthDate = birthDate
        self.gender = gender
        self.expiryDate = expiryDate
    }

    public var isValid: Bool {
        [documentType, issuingCountry, firstName, lastName, documentNumber, nationality, gender].allSatisfy { $0.utf16.count <= 1024 } && birthDate.timeIntervalSince1970.isFinite && expiryDate.timeIntervalSince1970.isFinite && abs(birthDate.timeIntervalSince1970) <= 253402300800 && abs(expiryDate.timeIntervalSince1970) <= 253402300800
    }
}

public struct DocumentPassportResult: Codable {
    private let utcPassport: DocumentPassport?
    private enum CodingKeys: String, CodingKey { case utcPassport = "passport" }
    private static let utc = TimeZone(secondsFromGMT: 0)!

    public init(passport: DocumentPassport?) {
        utcPassport = passport.flatMap { Self.convert($0, from: NSTimeZone.default, to: Self.utc) } ?? passport
    }

    public var passport: DocumentPassport? {
        guard isValid, let utcPassport else { return nil }
        return Self.convert(utcPassport, from: Self.utc, to: NSTimeZone.default)
    }

    public var isValid: Bool {
        guard let utcPassport else { return true }
        return utcPassport.isValid && utcPassport.birthDate.timeIntervalSince1970.truncatingRemainder(dividingBy: 86400) == 0 && utcPassport.expiryDate.timeIntervalSince1970.truncatingRemainder(dividingBy: 86400) == 0
    }

    private static func convert(_ passport: DocumentPassport, from source: TimeZone, to destination: TimeZone) -> DocumentPassport? {
        guard passport.isValid else { return nil }
        if source == destination { return passport }
        var sourceCalendar = Calendar(identifier: .gregorian)
        sourceCalendar.timeZone = source
        var destinationCalendar = Calendar(identifier: .gregorian)
        destinationCalendar.timeZone = destination
        func convertDate(_ date: Date) -> Date? {
            var components = sourceCalendar.dateComponents([.era, .year, .month, .day], from: date)
            components.hour = 0
            components.minute = 0
            components.second = 0
            guard let first = destinationCalendar.date(from: components),
                  destinationCalendar.dateComponents([.era, .year, .month, .day, .hour, .minute, .second], from: first) == components else { return nil }
            if destination == Self.utc { return first }
            return destinationCalendar.nextDate(after: first.addingTimeInterval(-1), matching: components, matchingPolicy: .strict, repeatedTimePolicy: .last)
        }
        guard let birthDate = convertDate(passport.birthDate), let expiryDate = convertDate(passport.expiryDate) else { return nil }
        return DocumentPassport(documentType: passport.documentType, issuingCountry: passport.issuingCountry, firstName: passport.firstName, lastName: passport.lastName, documentNumber: passport.documentNumber, nationality: passport.nationality, birthDate: birthDate, gender: passport.gender, expiryDate: expiryDate)
    }
}

public struct DocumentPhone: Codable {
    public let formatted: String
    public init(formatted: String) { self.formatted = formatted }
    public var isValid: Bool { formatted.utf16.count <= 4096 }
}

final class DocumentPhoneFormattingCache {
    private let lock = NSLock()
    private let capacity: Int
    private let lifetime: TimeInterval
    private var values: [String: (String, TimeInterval)] = [:]

    init(capacity: Int = 512, lifetime: TimeInterval = 60) {
        self.capacity = max(1, capacity)
        self.lifetime = lifetime
    }

    func value(for key: String, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = values[key] else { return nil }
        guard now - entry.1 < lifetime else { values.removeValue(forKey: key); return nil }
        values[key] = (entry.0, now)
        return entry.0
    }

    func store(_ value: String?, for key: String, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard let value, key.utf16.count <= 4096, value.utf16.count <= 4096 else { return }
        lock.lock()
        defer { lock.unlock() }
        if values[key] == nil, values.count >= capacity, let oldest = values.min(by: { $0.value.1 < $1.value.1 })?.key {
            values.removeValue(forKey: oldest)
        }
        values[key] = (value, now)
    }
}

public extension DocumentClient {
    func cachedPhone(_ number: String) -> String? {
        guard number.utf16.prefix(4097).count <= 4096 else { return nil }
        return phoneFormattingCache.value(for: number)
    }

    @discardableResult
    internal func parseNativeValue<Value>(data: Data, kind: DocumentNativeKind, image: CGImage? = nil, decode: @escaping (Data) -> Value?, completion: @escaping (Value?) -> Void) -> DocumentCancellation {
        var value: Value?
        return parseNative(data: data, kind: kind.rawValue, image: image, validate: { data in
            value = decode(data)
            return value != nil
        }) { data in
            completion(data == nil ? nil : value)
        }
    }

    @discardableResult
    func parseContact(data: Data, completion: @escaping (DocumentContact?) -> Void) -> DocumentCancellation {
        return parseNativeValue(data: data, kind: .contact, decode: { data -> DocumentContact? in
            guard let result = DocumentWire.decode(DocumentContact.self, data: data), result.isValid else { return nil }
            return result
        }, completion: completion)
    }

    func cachedContact(vCard: String) -> DocumentContact? {
        guard vCard.utf8.prefix(DocumentLimits.maximumContactBytes + 1).count <= DocumentLimits.maximumContactBytes else { return nil }
        return contactCache.value(for: Data(vCard.utf8))
    }

    @discardableResult
    func parseContact(vCard: String, completion: @escaping (DocumentContact?) -> Void) -> DocumentCancellation {
        guard vCard.utf8.prefix(DocumentLimits.maximumContactBytes + 1).count <= DocumentLimits.maximumContactBytes else {
            let cancellation = DocumentCancellation()
            DispatchQueue.global(qos: .userInitiated).async { if !cancellation.isCancelled { completion(nil) } }
            return cancellation
        }
        let data = Data(vCard.utf8)
        if let value = contactCache.value(for: data) { return deliverContact(value, completion: completion) }
        return contactRequests.parse(data, start: { reply in
            if let value = contactCache.value(for: data) { return deliverContact(value, completion: reply) }
            return parseContact(data: data) { [weak self] value in
                self?.contactCache.store(value, for: data)
                reply(value)
            }
        }, rejected: rejectContact, completion: completion)
    }

    @discardableResult
    func recognizePassport(image: CGImage, model: Data, completion: @escaping (DocumentPassport?) -> Void) -> DocumentCancellation {
        parseNativeValue(data: model, kind: .passport, image: image, decode: { data -> DocumentPassportResult? in
            guard let result = DocumentWire.decode(DocumentPassportResult.self, data: data), result.isValid else { return nil }
            return result
        }) { result in
            completion(result?.passport)
        }
    }

    @discardableResult
    func formatPhone(_ number: String, completion: @escaping (String?) -> Void) -> DocumentCancellation {
        guard number.utf16.prefix(4097).count <= 4096 else {
            let cancellation = DocumentCancellation()
            DispatchQueue.global(qos: .userInitiated).async { if !cancellation.isCancelled { completion(nil) } }
            return cancellation
        }
        if let cached = cachedPhone(number) {
            let cancellation = DocumentCancellation()
            DispatchQueue.global(qos: .userInitiated).async {
                if !cancellation.isCancelled { completion(cached) }
            }
            return cancellation
        }
        let cache = phoneFormattingCache
        return parseNativeValue(data: Data(number.utf8), kind: .phone, decode: { data -> DocumentPhone? in
            guard let result = DocumentWire.decode(DocumentPhone.self, data: data), result.isValid else { return nil }
            return result
        }) { result in
            let formatted = result?.formatted
            cache.store(formatted, for: number)
            completion(formatted)
        }
    }
}

public struct DocumentFaviconInput: Codable {
    public let data: Data
    public let size: CGSize
    public let scale: CGFloat
    public let allowSVG: Bool

    public init(data: Data, size: CGSize, scale: CGFloat, allowSVG: Bool) {
        self.data = data
        self.size = size
        self.scale = scale
        self.allowSVG = allowSVG
    }

    public var isValid: Bool {
        !data.isEmpty && data.count <= DocumentLimits.maximumInputBytes - 40 && size.width.isFinite && size.height.isFinite && size.width >= 0 && size.height >= 0 && size.width <= 8192 && size.height <= 8192 && scale.isFinite && scale >= 1 && scale <= 4 && size.width * scale <= 8192 && size.height * scale <= 8192
    }
}
