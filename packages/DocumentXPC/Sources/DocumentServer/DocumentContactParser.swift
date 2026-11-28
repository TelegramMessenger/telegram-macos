import Foundation
import Contacts
import DocumentXPC
import DocumentNative

#if VCARD_LAB
public enum DocumentContactLab {
    public static let crashMarker = Data("X-TELEGRAM-VCARD-LAB-CRASH:1".utf8)
    public static var parserEntered: ((Data) -> Void)?
    public static var recognitionEntered: (() -> Void)?
    public static var pdfEntered: (() -> Void)?
}
#endif

enum DocumentContactParser {
    static func parse(_ data: Data, formatPhone: (String) -> DocumentPhone?) -> DocumentContact? {
        guard !data.isEmpty, data.count <= DocumentLimits.maximumContactBytes else { return nil }
        #if VCARD_LAB
        DocumentContactLab.parserEntered?(data)
        #endif
        var parsed: [CNContact]?
        guard document_catch_exception({ parsed = try? CNContactVCardSerialization.contacts(with: data) }), let contacts = parsed, contacts.count <= DocumentContactLimits.maximumCards, let contact = contacts.first else { return nil }
        let counts = [contact.phoneNumbers.count, contact.emailAddresses.count, contact.urlAddresses.count, contact.postalAddresses.count, contact.socialProfiles.count, contact.instantMessageAddresses.count]
        guard counts.allSatisfy({ $0 <= DocumentContactLimits.maximumFieldsPerKind }), counts.reduce(0, +) <= DocumentContactLimits.maximumFields else { return nil }
        var fields: [DocumentContact.Field] = []
        for item in contact.phoneNumbers {
            guard item.value.stringValue.utf16.prefix(2049).count <= 2048, let formatted = formatPhone(item.value.stringValue) else { return nil }
            fields.append(.init(kind: .phone, label: item.label, value: formatted.formatted, identifier: item.identifier))
        }
        for item in contact.emailAddresses {
            fields.append(.init(kind: .email, label: item.label, value: item.value as String, identifier: item.identifier))
        }
        for item in contact.urlAddresses {
            fields.append(.init(kind: .url, label: item.label, value: item.value as String, identifier: item.identifier))
        }
        for item in contact.postalAddresses {
            fields.append(.init(kind: .postal, label: item.label, value: item.value.street + "\n" + item.value.city + "\n" + item.value.country, identifier: item.identifier))
        }
        for item in contact.socialProfiles {
            fields.append(.init(kind: .social, label: item.value.service, value: item.value.urlString, identifier: item.identifier))
        }
        for item in contact.instantMessageAddresses {
            fields.append(.init(kind: .instantMessage, label: item.value.service, value: item.value.username, identifier: item.identifier))
        }
        var birthday: DateComponents?
        if let source = contact.birthday {
            birthday = DateComponents(era: source.era, year: source.year, month: source.month, day: source.day)
        }
        let result = DocumentContact(fields: fields, organizationName: contact.organizationName, jobTitle: contact.jobTitle, birthday: birthday, givenName: contact.givenName, familyName: contact.familyName, middleName: contact.middleName, namePrefix: contact.namePrefix, nameSuffix: contact.nameSuffix)
        return result.isValid ? result : nil
    }

}
