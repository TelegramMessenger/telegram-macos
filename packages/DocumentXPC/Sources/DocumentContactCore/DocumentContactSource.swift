import DocumentRecords
import Foundation

public struct DocumentContactSource {
    public struct Item {
        public let label: String?
        public let value: String
        public let identifier: String

        public init(label: String?, value: String, identifier: String) {
            self.label = label
            self.value = value
            self.identifier = identifier
        }
    }

    public static let maximumItemsPerKind = DocumentContactLimits.maximumFieldsPerKind + 1

    public var givenName = ""
    public var familyName = ""
    public var middleName = ""
    public var namePrefix = ""
    public var nameSuffix = ""
    public var organizationName = ""
    public var jobTitle = ""
    public var birthday: DateComponents?
    public var phones: [Item] = []
    public var emails: [Item] = []
    public var urls: [Item] = []
    public var postalAddresses: [Item] = []
    public var socialProfiles: [Item] = []
    public var instantMessages: [Item] = []

    public init() {}

    public static func postalText(street: String, city: String, country: String) -> String {
        street + "\n" + city + "\n" + country
    }

    public func contact(formatPhone: (String) -> String?) -> DocumentContact? {
        let groups: [(DocumentContact.Field.Kind, [Item])] = [(.phone, phones), (.email, emails), (.url, urls), (.postal, postalAddresses), (.social, socialProfiles), (.instantMessage, instantMessages)]
        guard groups.allSatisfy({ $0.1.count <= DocumentContactLimits.maximumFieldsPerKind }),
              groups.reduce(0, { $0 + $1.1.count }) <= DocumentContactLimits.maximumFields else { return nil }
        var fields: [DocumentContact.Field] = []
        for (kind, items) in groups {
            for item in items {
                var value = item.value
                if kind == .phone {
                    guard value.utf16.prefix(2049).count <= 2048, let formatted = formatPhone(value) else { return nil }
                    value = formatted
                }
                fields.append(.init(kind: kind, label: item.label, value: value, identifier: item.identifier))
            }
        }
        let result = DocumentContact(fields: fields, organizationName: organizationName, jobTitle: jobTitle, birthday: birthday, givenName: givenName, familyName: familyName, middleName: middleName, namePrefix: namePrefix, nameSuffix: nameSuffix)
        return result.isValid ? result : nil
    }
}
