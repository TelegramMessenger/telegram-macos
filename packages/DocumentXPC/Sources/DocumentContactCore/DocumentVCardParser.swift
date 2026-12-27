import DocumentRecords
import Foundation
import TelegramRust

public enum DocumentVCardParser {
    public static func sources(_ data: Data) -> [DocumentContactSource]? {
        guard data.count <= DocumentLimits.maximumContactBytes else { return nil }
        let input = [UInt8](data)
        guard let raw = telegram_document_records_cards(0, input, input.count).bytes else { return nil }
        var offset = 0
        func u8() -> UInt8? {
            guard offset < raw.count else { return nil }
            defer { offset += 1 }
            return raw[offset]
        }
        func u32() -> Int? {
            guard raw.count - offset >= 4 else { return nil }
            defer { offset += 4 }
            let word = UInt32(raw[offset]) | UInt32(raw[offset + 1]) << 8 | UInt32(raw[offset + 2]) << 16 | UInt32(raw[offset + 3]) << 24
            return Int(exactly: word)
        }
        func optionalInt() -> Int? {
            guard let present = u8(), let value = u32() else { return nil }
            return present == 1 ? value : nil
        }
        func string() -> String? {
            guard let length = u32(), raw.count - offset >= length else { return nil }
            defer { offset += length }
            return String(decoding: raw[offset ..< offset + length], as: UTF8.self)
        }
        guard let count = u32() else { return nil }
        var result: [DocumentContactSource] = []
        result.reserveCapacity(count)
        for _ in 0 ..< count {
            var source = DocumentContactSource()
            guard let givenName = string(),
                  let familyName = string(),
                  let middleName = string(),
                  let namePrefix = string(),
                  let nameSuffix = string(),
                  let organizationName = string(),
                  let jobTitle = string(),
                  let hasBirthday = u8() else { return nil }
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
            guard let fieldCount = u32() else { return nil }
            for _ in 0 ..< fieldCount {
                guard let kind = u8(), let hasLabel = u8() else { return nil }
                let label: String?
                if hasLabel == 1 {
                    guard let decoded = string() else { return nil }
                    label = decoded
                } else {
                    label = nil
                }
                guard let value = string(), let identifier = string() else { return nil }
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
        return offset == raw.count ? result : nil
    }

    public static func contact(_ data: Data, formatPhone: (String) -> String?) -> DocumentContact? {
        guard !data.isEmpty, data.count <= DocumentLimits.maximumContactBytes else { return nil }
        guard let parsed = sources(data), parsed.count <= DocumentContactLimits.maximumCards, let source = parsed.first else { return nil }
        return source.contact(formatPhone: formatPhone)
    }
}
