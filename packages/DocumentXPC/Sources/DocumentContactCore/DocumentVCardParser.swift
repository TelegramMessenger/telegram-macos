import DocumentRecords
import Foundation
import TelegramRust

public enum DocumentVCardParser {
    public static func sources(_ data: Data) -> [DocumentContactSource]? {
        guard data.count <= DocumentLimits.maximumContactBytes else { return nil }
        let input = [UInt8](data)
        guard let raw = telegram_document_records_cards(0, input, input.count).bytes else { return nil }
        var reader = TelegramRustReader(raw)
        func optionalInt() -> Int? {
            guard let present = reader.u8(), let value = reader.count() else { return nil }
            return present == 1 ? value : nil
        }
        guard let count = reader.items(of: 33) else { return nil }
        var result: [DocumentContactSource] = []
        result.reserveCapacity(count)
        for _ in 0 ..< count {
            var source = DocumentContactSource()
            guard let givenName = reader.string(),
                  let familyName = reader.string(),
                  let middleName = reader.string(),
                  let namePrefix = reader.string(),
                  let nameSuffix = reader.string(),
                  let organizationName = reader.string(),
                  let jobTitle = reader.string(),
                  let hasBirthday = reader.u8() else { return nil }
            source.givenName = givenName
            source.familyName = familyName
            source.middleName = middleName
            source.namePrefix = namePrefix
            source.nameSuffix = nameSuffix
            source.organizationName = organizationName
            source.jobTitle = jobTitle
            if hasBirthday == 1 {
                var birthday = DateComponents()
                birthday.era = optionalInt()
                birthday.year = optionalInt()
                birthday.month = optionalInt()
                birthday.day = optionalInt()
                source.birthday = birthday
            }
            guard let fieldCount = reader.items(of: 10) else { return nil }
            for _ in 0 ..< fieldCount {
                guard let kind = reader.u8(), let hasLabel = reader.u8() else { return nil }
                let label: String?
                if hasLabel == 1 {
                    guard let decoded = reader.string() else { return nil }
                    label = decoded
                } else {
                    label = nil
                }
                guard let value = reader.string(), let identifier = reader.string() else { return nil }
                let item = DocumentContactSource.Item(label: label, value: value, identifier: identifier)
                switch kind {
                case 0: source.phones.append(item)
                case 1: source.emails.append(item)
                case 2: source.urls.append(item)
                case 3: source.postalAddresses.append(item)
                case 4: source.socialProfiles.append(item)
                case 5: source.instantMessages.append(item)
                default: return nil
                }
            }
            result.append(source)
        }
        return reader.offset == raw.count ? result : nil
    }

    public static func contact(_ data: Data, formatPhone: (String) -> String?) -> DocumentContact? {
        guard !data.isEmpty, data.count <= DocumentLimits.maximumContactBytes else { return nil }
        guard let parsed = sources(data), parsed.count <= DocumentContactLimits.maximumCards, let source = parsed.first else { return nil }
        return source.contact(formatPhone: formatPhone)
    }
}
