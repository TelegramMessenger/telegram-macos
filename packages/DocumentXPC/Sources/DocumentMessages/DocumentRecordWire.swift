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

    public static func decodeRecognitions(_ data: Data) -> [DocumentRecognition]? {
        guard let values = decode([DocumentRecognition].self, data: data), isValid(values) else { return nil }
        return values
    }

    public static func isValid(_ values: [DocumentRecognition]) -> Bool {
        values.count <= DocumentLimits.maximumObservations && values.allSatisfy(\.isValid) && values.reduce(0) { $0 + $1.text.utf16.count } <= DocumentLimits.maximumTextUnits
    }
}
