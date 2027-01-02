import Foundation

public enum DocumentContactLimits {
    public static let maximumFields = 64
    public static let maximumFieldsPerKind = 16
    public static let maximumTextUnits = 32768
    public static let maximumReplyBytes = 256 * 1024
    public static let maximumCards = 16
}

public struct DocumentContact: Codable {
    public struct Field: Codable {
        public enum Kind: String, Codable { case phone, email, url, postal, social, instantMessage }
        public static let wireKinds: [Kind] = [.phone, .email, .url, .postal, .social, .instantMessage]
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
