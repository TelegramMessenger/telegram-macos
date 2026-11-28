import Foundation

public enum DocumentContactLimits {
    public static let maximumFields = 64
    public static let maximumFieldsPerKind = 16
    public static let maximumTextUnits = 32768
    public static let maximumReplyBytes = 256 * 1024
    public static let maximumCards = 16
}

enum DocumentContactWire {
    private static let magic = Data([68, 79, 67, 67, 65, 82, 68, 1])
    private static let kinds: [DocumentContact.Field.Kind] = [.phone, .email, .url, .postal, .social, .instantMessage]

    static func encode(_ value: DocumentContact) -> Data? {
        guard value.isValid else { return nil }
        var writer = DocumentWireWriter(data: magic)
        for name in [value.givenName, value.familyName, value.middleName, value.namePrefix, value.nameSuffix, value.organizationName, value.jobTitle] {
            writer.string(name)
        }
        writer.integer(value.birthday == nil ? 0 : 1)
        if let birthday = value.birthday {
            for component in [birthday.era, birthday.year, birthday.month, birthday.day] {
                writer.integer(component == nil ? 0 : component! + 1)
            }
        }
        writer.integer(value.fields.count)
        for field in value.fields {
            guard let kind = kinds.firstIndex(of: field.kind) else { return nil }
            writer.integer(kind)
            writer.integer(field.label == nil ? 0 : 1)
            if let label = field.label { writer.string(label) }
            writer.string(field.value)
            writer.string(field.identifier)
        }
        return writer.data.count <= DocumentContactLimits.maximumReplyBytes ? writer.data : nil
    }

    static func decode(_ data: Data) -> DocumentContact? {
        guard data.count <= DocumentContactLimits.maximumReplyBytes, data.starts(with: magic) else { return nil }
        return try? data.withUnsafeBytes { bytes in
            var reader = DocumentWireReader(data: data, bytes: bytes)
            var names: [String] = []
            for _ in 0..<7 { names.append(try reader.string(limit: 4096)) }
            let hasBirthday = try reader.integer()
            guard hasBirthday <= 1 else { throw DocumentWireError.invalid }
            var birthday: DateComponents?
            if hasBirthday == 1 {
                var components: [Int?] = []
                for _ in 0..<4 {
                    let value = try reader.integer()
                    components.append(value == 0 ? nil : value - 1)
                }
                birthday = DateComponents(era: components[0], year: components[1], month: components[2], day: components[3])
            }
            let count = try reader.integer()
            guard count <= DocumentContactLimits.maximumFields else { throw DocumentWireError.invalid }
            var fields: [DocumentContact.Field] = []
            for _ in 0..<count {
                let kind = try reader.integer()
                let hasLabel = try reader.integer()
                guard kind < kinds.count, hasLabel <= 1 else { throw DocumentWireError.invalid }
                let label = hasLabel == 1 ? try reader.string(limit: 512) : nil
                let value = try reader.string(limit: 8192)
                let identifier = try reader.string(limit: 512)
                fields.append(.init(kind: kinds[kind], label: label, value: value, identifier: identifier))
            }
            let value = DocumentContact(fields: fields, organizationName: names[5], jobTitle: names[6], birthday: birthday, givenName: names[0], familyName: names[1], middleName: names[2], namePrefix: names[3], nameSuffix: names[4])
            guard reader.offset == data.count, value.isValid else { throw DocumentWireError.invalid }
            return value
        }
    }
}
