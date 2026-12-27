import Foundation
import LoomCore
import TelegramRust

enum StatisticsChartColumns {
    static func data(_ json: String) throws -> (x: [Double], series: [Value]) {
        let input = [UInt8](json.utf8)
        guard let output = telegram_chart_columns(0, input, input.count).bytes else { throw CocoaError(.fileReadCorruptFile) }
        var rest = output[...]
        func integer(_ width: Int) -> UInt64 {
            defer { rest = rest.dropFirst(width) }
            return rest.prefix(width).reversed().reduce(0) { $0 << 8 | UInt64($1) }
        }
        func text() -> String {
            let count = Int(integer(4))
            defer { rest = rest.dropFirst(count) }
            return String(decoding: rest.prefix(count), as: UTF8.self)
        }
        func numbers() -> [Double] { (0..<Int(integer(4))).map { _ in Double(bitPattern: integer(8)) } }
        let x = numbers()
        let series = (0..<Int(integer(4))).map { index in
            let name = text(), color = text()
            return Value.record([
                "id": .string("y\(index)"), "name": .string(name),
                "color": .string(color), "values": .list(numbers().map(Value.double)),
            ])
        }
        return (x, series)
    }
}
