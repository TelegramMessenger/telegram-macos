import Foundation
import LoomCore
import TelegramRust

enum StatisticsChartColumns {
    static func data(_ json: String) throws -> (x: [Double], series: [Value]) {
        let input = Array(json.utf8)
        guard !input.isEmpty, let bytes = telegram_chart_columns_read(0, input, input.count).bytes else { throw CocoaError(.fileReadCorruptFile) }
        var at = 0
        func u32() throws -> Int {
            guard at + 4 <= bytes.count else { throw CocoaError(.fileReadCorruptFile) }
            defer { at += 4 }
            return Int(UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24)
        }
        func f64() throws -> Double {
            guard at + 8 <= bytes.count else { throw CocoaError(.fileReadCorruptFile) }
            defer { at += 8 }
            return Double(bitPattern: (0 ..< 8).reduce(UInt64(0)) { $0 | UInt64(bytes[at + $1]) << ($1 * 8) })
        }
        func text() throws -> String {
            let n = try u32()
            guard n <= bytes.count - at else { throw CocoaError(.fileReadCorruptFile) }
            defer { at += n }
            return String(decoding: bytes[at ..< at + n], as: UTF8.self)
        }
        let pointCount = try u32(), seriesCount = try u32()
        let x = try (0 ..< pointCount).map { _ in try f64() }
        let series: [Value] = try (0 ..< seriesCount).map { index in
            let name = try text(), color = try text(), values = try (0 ..< pointCount).map { _ in Value.double(try f64()) }
            return .record(["id": .string("y\(index)"), "name": .string(name), "color": .string(color), "values": .list(values)])
        }
        return (x, series)
    }
}
