import DocumentRecords
import Foundation
import TelegramRust

public enum DocumentVCardParser {
    public static func contact(_ data: Data, formatPhone: (String) -> String?) -> DocumentContact? {
        guard !data.isEmpty, data.count <= DocumentLimits.maximumContactBytes else { return nil }
        let input = [UInt8](data)
        guard let raw = telegram_document_records_cards(0, input, input.count).bytes else { return nil }
        var reader = TelegramRustReader(raw)
        guard let count = reader.count(), (1 ... DocumentContactLimits.maximumCards).contains(count),
              let givenName = reader.string(),
              let familyName = reader.string(),
              let middleName = reader.string(),
              let namePrefix = reader.string(),
              let nameSuffix = reader.string(),
              let organizationName = reader.string(),
              let jobTitle = reader.string(),
              let hasBirthday = reader.u8(), hasBirthday <= 1 else { return nil }
        var birthday: DateComponents?
        if hasBirthday == 1 {
            var date = DateComponents()
            for key in [\DateComponents.era, \.year, \.month, \.day] {
                guard let present = reader.u8(), present <= 1, let value = reader.count() else { return nil }
                if present == 1 { date[keyPath: key] = value }
            }
            birthday = date
        }
        guard let fieldCount = reader.items(of: 10), fieldCount <= DocumentContactLimits.maximumFields else { return nil }
        var fields: [DocumentContact.Field] = []
        fields.reserveCapacity(fieldCount)
        for _ in 0 ..< fieldCount {
            guard let tag = reader.u8(), Int(tag) < DocumentContact.Field.wireKinds.count,
                  let hasLabel = reader.u8(), hasLabel <= 1 else { return nil }
            let kind = DocumentContact.Field.wireKinds[Int(tag)]
            let label = hasLabel == 1 ? reader.string() : nil
            guard hasLabel == 0 || label != nil, var value = reader.string(), let identifier = reader.string() else { return nil }
            if kind == .phone {
                guard value.utf16.prefix(2049).count <= 2048, let formatted = formatPhone(value) else { return nil }
                value = formatted
            }
            fields.append(.init(kind: kind, label: label, value: value, identifier: identifier))
        }
        guard reader.offset == raw.count else { return nil }
        let result = DocumentContact(fields: fields, organizationName: organizationName, jobTitle: jobTitle, birthday: birthday, givenName: givenName, familyName: familyName, middleName: middleName, namePrefix: namePrefix, nameSuffix: nameSuffix)
        return result.isValid ? result : nil
    }
}
