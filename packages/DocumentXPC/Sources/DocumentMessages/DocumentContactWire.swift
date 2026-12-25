import Foundation
import DocumentRecords

public enum DocumentContactWire {
    private static let magic = Data([68, 79, 67, 67, 65, 82, 68, 1])
    private static let kinds: [DocumentContact.Field.Kind] = [.phone, .email, .url, .postal, .social, .instantMessage]

    public static func encode(_ value: DocumentContact) -> Data? {
        guard value.isValid else { return nil }
        var writer = DocumentWireWriter(magic: magic)
        for name in [value.givenName, value.familyName, value.middleName, value.namePrefix, value.nameSuffix, value.organizationName, value.jobTitle] {
            writer.string(name)
        }
        writer.bool(value.birthday != nil)
        if let birthday = value.birthday {
            for component in [birthday.era, birthday.year, birthday.month, birthday.day] {
                writer.integer(component.map { $0 + 1 } ?? 0)
            }
        }
        writer.integer(value.fields.count)
        for field in value.fields {
            guard let kind = kinds.firstIndex(of: field.kind) else { return nil }
            writer.integer(kind)
            writer.optionalString(field.label)
            writer.string(field.value)
            writer.string(field.identifier)
        }
        return writer.finish(limit: DocumentContactLimits.maximumReplyBytes)
    }

    public static func decode(_ data: Data) -> DocumentContact? {
        DocumentWireReader.decode(data, magic: magic, limit: DocumentContactLimits.maximumReplyBytes) { reader in
            let names = try (0 ..< 7).map { _ in try reader.string(limit: 4096) }
            let birthday: DateComponents? = try reader.bool() ? {
                let components = try (0 ..< 4).map { _ -> Int? in
                    let value = try reader.integer()
                    return value == 0 ? nil : value - 1
                }
                return DateComponents(era: components[0], year: components[1], month: components[2], day: components[3])
            }() : nil
            let count = try reader.integer()
            guard count <= DocumentContactLimits.maximumFields else { throw DocumentWireError.invalid }
            var fields: [DocumentContact.Field] = []
            for _ in 0 ..< count {
                let kind = try reader.integer()
                guard kind < kinds.count else { throw DocumentWireError.invalid }
                fields.append(.init(kind: kinds[kind], label: try reader.optionalString(limit: 512), value: try reader.string(limit: 8192), identifier: try reader.string(limit: 512)))
            }
            let value = DocumentContact(fields: fields, organizationName: names[5], jobTitle: names[6], birthday: birthday, givenName: names[0], familyName: names[1], middleName: names[2], namePrefix: names[3], nameSuffix: names[4])
            return value.isValid ? value : nil
        }
    }
}
