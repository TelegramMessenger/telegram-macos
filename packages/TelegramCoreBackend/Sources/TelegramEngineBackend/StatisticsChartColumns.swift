import Foundation
import LoomApp
import TelegramRust

enum StatisticsChartColumns {
    static func data(_ json: String) throws -> (x: [Value], series: [Value]) {
        let input = Array(json.utf8)
        guard !input.isEmpty, let bytes = telegram_chart_columns_read(0, input, input.count).bytes else { throw CocoaError(.fileReadCorruptFile) }
        var reader = TelegramRustReader(bytes)
        guard let pointCount = reader.items(of: 8), let seriesCount = reader.items(of: 8) else { throw CocoaError(.fileReadCorruptFile) }
        func points() throws -> [Value] {
            try (0 ..< pointCount).map { _ in
                guard let value = reader.f64() else { throw CocoaError(.fileReadCorruptFile) }
                return .double(value)
            }
        }
        let x = try points()
        let series: [Value] = try (0 ..< seriesCount).map { index in
            guard let name = reader.string(), let color = reader.string() else { throw CocoaError(.fileReadCorruptFile) }
            return .record(["id": .string("y\(index)"), "name": .string(name), "color": .string(color), "values": .list(try points())])
        }
        return (x, series)
    }
}
