import Foundation

package struct ModelQuarantine {
    package static let maximumBytes = 65_536
    private static let maximumRecords = 256

    private struct Record: Codable, Equatable {
        let size: Int64
        let format: String
        let digest: Data
    }

    private var records: [Record] = []
    private var failures: [TimeInterval] = []

    package init() {}

    package init(data: Data, maximumSize: Int64, formats: Set<String>) {
        guard data.count <= Self.maximumBytes,
              let decoded = try? JSONDecoder().decode([Record].self, from: data) else { return }
        records = Array(decoded.filter {
            $0.digest.count == 32 && $0.size > 0 && $0.size <= maximumSize && formats.contains($0.format)
        }.suffix(Self.maximumRecords))
    }

    package var data: Data? { try? JSONEncoder().encode(records) }

    package func contains(size: Int64, format: String, digest: () -> Data?) -> Bool {
        guard records.contains(where: { $0.size == size && $0.format == format }),
              let digest = digest() else { return false }
        return records.contains(Record(size: size, format: format, digest: digest))
    }

    package mutating func record(size: Int64, format: String, digest: Data) {
        let record = Record(size: size, format: format, digest: digest)
        records.removeAll { $0 == record }
        records.append(record)
        records = Array(records.suffix(Self.maximumRecords))
    }

    package mutating func recordFailure(now: TimeInterval) {
        failures = Array((failures.filter { now - $0 < 60 } + [now]).suffix(8))
    }

    package func allowsConnection(now: TimeInterval) -> Bool {
        failures.filter { now - $0 < 60 }.count < 8
    }
}
