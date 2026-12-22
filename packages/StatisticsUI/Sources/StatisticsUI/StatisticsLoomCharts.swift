import Foundation; import Colors
import GraphCore
import SwiftSignalKit
import TelegramCore
import LoomCore
import LoomUI

public final class StatisticsLoomCharts {
    public enum Content {
        case skeleton(seriesCount: Int)
        case error(String?)
    }

    private struct Entry {
        let type: ChartItemType?
        let graph: StatsGraph?
        let rate: Double
        let seriesCount: Int
        let record: Value
        let loadDetails: ((StatsGraph, Int64) -> Signal<StatsGraph?, NoError>)?
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private var version = 0

    public init() {}

    @discardableResult
    public func update(_ id: String, graph: StatsGraph?, type: ChartItemType, seriesCount: Int = 2, rate: Double = 1, loadDetails: ((StatsGraph, Int64) -> Signal<StatsGraph?, NoError>)? = nil) -> Value {
        lock.lock()
        let current = entries[id]
        lock.unlock()

        let details = type.supportsDetailZoom ? loadDetails : nil
        if let current, current.graph == graph, current.type == type, current.rate == rate, current.seriesCount == seriesCount,
           (current.loadDetails == nil) == (details == nil) {
            return current.record
        }

        let fields: [String: Value]
        switch graph {
        case let .Loaded(_, string):
            do {
                let collection = try Self.parse(string)
                fields = Self.fields(collection, type: type, rate: rate, zoomable: details != nil)
            } catch {
                fields = Self.placeholder(.error(error.localizedDescription))
            }
        case .OnDemand:
            fields = Self.placeholder(.skeleton(seriesCount: seriesCount))
        case let .Failed(error):
            fields = Self.placeholder(.error(error))
        case .Empty:
            return set(id, nil)
        case nil:
            fields = ["state": "unavailable"]
        }
        return store(id, fields: fields, graph: graph, type: type, seriesCount: seriesCount, rate: rate, loadDetails: details)
    }

    @discardableResult
    public func set(_ id: String, _ content: Content?) -> Value {
        guard let content else {
            lock.lock()
            entries[id] = nil
            lock.unlock()
            return ["id": .string(id), "state": "empty"]
        }
        return store(id, fields: Self.placeholder(content))
    }

    private func store(_ id: String, fields: [String: Value], graph: StatsGraph? = nil, type: ChartItemType? = nil, seriesCount: Int = 0, rate: Double = 1, loadDetails: ((StatsGraph, Int64) -> Signal<StatsGraph?, NoError>)? = nil) -> Value {
        lock.lock()
        version += 1
        let source = "chart:\(id)#\(version)"
        var fields = fields
        fields["source"] = .string(source)
        fields["id"] = .string(id)
        let record = Value.record(fields)
        entries[id] = Entry(type: type, graph: graph, rate: rate, seriesCount: seriesCount, record: record, loadDetails: loadDetails)
        lock.unlock()
        return record
    }

    public static func data(_ json: String) throws -> (x: [Double], series: [Value]) {
        let collection = try parse(json)
        let series: [Value] = collection.chartValues.enumerated().map { index, chart in
            .record([
                "id": .string("y\(index)"),
                "name": .string(chart.name),
                "color": .string(hexColor(PlatformColor(chart.color))),
                "values": .list(chart.values.map(Value.double)),
            ])
        }
        return (collection.axisValues.map(\.timeIntervalSince1970), series)
    }

    private static func parse(_ data: String) throws -> ChartsCollection {
        guard let object = try JSONSerialization.jsonObject(with: Data(data.utf8)) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return try ChartsCollection(from: object)
    }

    private static func fields(_ collection: ChartsCollection, type: ChartItemType, rate: Double, zoomable: Bool = false) -> [String: Value] {
        let axis = collection.axisValues.map(\.timeIntervalSince1970)
        let series: [Value] = collection.chartValues.enumerated().map { index, chart in
            .record([
                "id": .string("y\(index)"),
                "name": .string(chart.name),
                "color": .string(hexColor(PlatformColor(chart.color))),
                "values": .list(chart.values.map(Value.double)),
            ])
        }
        return [
            "state": "chart",
            "kind": .string(type.kindName),
            "series": .list(series),
            "x": .list(axis.map(Value.double)),
            "currency": .string(type.currency),
            "rate": .double(rate),
            "zoomable": .bool(zoomable),
            "zoomed": false,
        ]
    }

    private static func hexColor(_ color: PlatformColor) -> String {
        let rgb = color.sRGB
        return String(format: "#%02X%02X%02X", Int((rgb.redComponent * 255).rounded()),
                      Int((rgb.greenComponent * 255).rounded()), Int((rgb.blueComponent * 255).rounded()))
    }

    private static func placeholder(_ content: Content) -> [String: Value] {
        switch content {
        case let .skeleton(seriesCount):
            return ["state": "skeleton", "seriesCount": .int(seriesCount)]
        case let .error(error):
            return ["state": "error", "error": .string(error ?? "")]
        }
    }
}

private extension ChartItemType {
    var kindName: String {
        switch self {
        case .lines: return "lines"
        case .twoAxis: return "twoAxis"
        case .pie: return "pie"
        case .area: return "area"
        case .bars: return "bars"
        case .step: return "step"
        case .twoAxisStep: return "twoAxisStep"
        case .hourlyStep: return "hourlyStep"
        case .twoAxisHourlyStep: return "twoAxisHourlyStep"
        case .twoAxis5MinStep: return "twoAxis5MinStep"
        case .currency: return "currency"
        }
    }

    var currency: String {
        if case let .currency(value) = self { return value }
        return ""
    }

    var supportsDetailZoom: Bool {
        self == .step || self == .twoAxisStep
    }
}
