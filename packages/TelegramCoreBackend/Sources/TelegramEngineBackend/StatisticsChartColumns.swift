import Foundation
import LoomCore

enum StatisticsChartColumns {
    private static let palette = [
        "red": "#FF3B30", "green": "#34C759", "blue": "#007AFF", "golden": "#FFCC00",
        "yellow": "#FFCC00", "lightgreen": "#7ED321", "lightblue": "#5AC8FA", "seablue": "#35AFDC",
        "orange": "#FF9500", "violet": "#AF52DE", "emerald": "#50E3C2", "pink": "#FF2D55", "indigo": "#5E5CE6",
    ]

    static func data(_ json: String) throws -> (x: [Double], series: [Value]) {
        guard let object = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return try data(object)
    }

    static func data(_ object: [String: Any]) throws -> (x: [Double], series: [Value]) {
        guard let columns = object["columns"] as? [[Any]], let count = columns.first?.count, count > 1,
              let types = object["types"] as? [String: String], let names = object["names"] as? [String: String],
              let colors = object["colors"] as? [String: String] else { throw CocoaError(.fileReadCorruptFile) }
        var x = [Double]()
        var series = [Value]()
        for column in columns {
            guard column.count == count, let id = column.first as? String, let type = types[id] else {
                throw CocoaError(.fileReadCorruptFile)
            }
            switch type {
            case "x":
                x = try column.dropFirst().map {
                    let value = try number($0)
                    return Date(timeIntervalSince1970: value < 24 ? value : value / 1000).timeIntervalSince1970
                }
            case "line", "bar", "area", "step":
                guard let name = names[id], let literal = colors[id], let color = color(literal) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                let values = try column.dropFirst().map { Value.double(try number($0)) }
                series.append(.record([
                    "id": .string("y\(series.count)"), "name": .string(name),
                    "color": .string(color), "values": .list(values),
                ]))
            default:
                throw CocoaError(.fileReadCorruptFile)
            }
        }
        guard !x.isEmpty, !series.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        return (x, series)
    }

    private static func number(_ value: Any) throws -> Double {
        if let n = value as? Int { return Double(n) }
        if let n = value as? Double, n.isFinite { return n }
        if let n = value as? Int64 { return Double(n) }
        if let s = value as? String, let n = Double(s), n.isFinite { return n }
        throw CocoaError(.fileReadCorruptFile)
    }

    private static func color(_ literal: String) -> String? {
        let parts = literal.split(separator: "#", omittingEmptySubsequences: false)
        if let name = parts.first, let color = palette[name.lowercased()] { return color }
        guard let hex = parts.last, hex.count == 6 || hex.count == 8,
              let value = UInt32(hex, radix: 16) else { return nil }
        return String(format: "#%06X", hex.count == 8 ? value >> 8 : value)
    }
}
