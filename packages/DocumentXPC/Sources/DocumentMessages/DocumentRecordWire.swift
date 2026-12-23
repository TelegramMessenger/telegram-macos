import DocumentRecords
import Foundation

public enum DocumentRecordWire {
    public static func encode<T: Encodable>(_ value: T) -> Data? {
        guard let data = try? JSONEncoder().encode(value), data.count <= DocumentLimits.maximumReplyBytes else { return nil }
        return data
    }

    public static func decode<T: Decodable>(_ type: T.Type, data: Data) -> T? {
        guard data.count <= DocumentLimits.maximumReplyBytes else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    public static func encodeRecognitions(_ values: [DocumentRecognition]) -> Data? {
        validRecognitions(values) ? encode(values) : nil
    }

    public static func decodeRecognitions(_ data: Data) -> [DocumentRecognition]? {
        guard let values = decode([DocumentRecognition].self, data: data), validRecognitions(values) else { return nil }
        return values
    }

    private static func validRecognitions(_ values: [DocumentRecognition]) -> Bool {
        guard values.count <= DocumentLimits.maximumObservations else { return false }
        var remaining = DocumentLimits.maximumTextUnits
        for value in values {
            guard value.isValid else { return false }
            remaining -= value.text.utf16.count
            if remaining < 0 { return false }
        }
        return true
    }
}
