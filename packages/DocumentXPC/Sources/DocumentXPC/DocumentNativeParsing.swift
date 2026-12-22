import Foundation
import CoreGraphics
import DocumentRecords

public enum DocumentNativeKind: Int32 {
    case contact = 1, passport, phone, favicon, wallpaper, sizedImage, receivedPDFPreview
    case preparedSVG
    case boundedImage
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

public extension DocumentClient {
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
