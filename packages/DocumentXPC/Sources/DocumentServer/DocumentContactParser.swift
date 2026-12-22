import Foundation
import Contacts
import DocumentContactCore
import DocumentXPC
import DocumentNative

#if VCARD_LAB
public enum DocumentContactLab {
    public static var parserEntered: ((Data) -> Void)?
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
        var source = DocumentContactSource()
        source.phones = items(contact.phoneNumbers) { $0.stringValue }
        source.emails = items(contact.emailAddresses) { $0 as String }
        source.urls = items(contact.urlAddresses) { $0 as String }
        source.postalAddresses = items(contact.postalAddresses) { DocumentContactSource.postalText(street: $0.street, city: $0.city, country: $0.country) }
        source.socialProfiles = items(contact.socialProfiles, label: { $0.service }) { $0.urlString }
        source.instantMessages = items(contact.instantMessageAddresses, label: { $0.service }) { $0.username }
        if let birthday = contact.birthday {
            source.birthday = DateComponents(era: birthday.era, year: birthday.year, month: birthday.month, day: birthday.day)
        }
        source.organizationName = contact.organizationName
        source.jobTitle = contact.jobTitle
        source.givenName = contact.givenName
        source.familyName = contact.familyName
        source.middleName = contact.middleName
        source.namePrefix = contact.namePrefix
        source.nameSuffix = contact.nameSuffix
        return source.contact { formatPhone($0)?.formatted }
    }

    private static func items<Value: NSCopying & NSSecureCoding>(_ values: [CNLabeledValue<Value>], label: ((Value) -> String)? = nil, text: (Value) -> String) -> [DocumentContactSource.Item] {
        values.prefix(DocumentContactSource.maximumItemsPerKind).map {
            .init(label: label?($0.value) ?? $0.label, value: text($0.value), identifier: $0.identifier)
        }
    }
}
