import Cocoa
import TGUIKit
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
        let id: String
        let source: String
        let type: ChartItemType?
        let graph: StatsGraph?
        let rate: Double
        let seriesCount: Int
        let record: Value
        let loadDetails: ((StatsGraph, Int64) -> Signal<StatsGraph?, NoError>)?
    }

    private let window: () -> Window?
    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private var detailRequests: [String: MetaDisposable] = [:]
    private var version = 0

    public init(window: @escaping () -> Window? = { nil }) {
        self.window = window
    }

    deinit {
        cancelDetailRequests()
    }

    func cancelDetailRequests() {
        lock.lock()
        let requests = detailRequests
        detailRequests.removeAll()
        lock.unlock()
        for request in requests.values {
            request.dispose()
        }
    }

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
            let request = detailRequests.removeValue(forKey: id)
            lock.unlock()
            request?.dispose()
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
        entries[id] = Entry(id: id, source: source, type: type, graph: graph, rate: rate, seriesCount: seriesCount, record: record, loadDetails: loadDetails)
        let request = detailRequests.removeValue(forKey: id)
        lock.unlock()
        request?.dispose()
        return record
    }

    func installDetailAction(in libraries: LoomLibraries) {
        libraries.implementAction("channelStatistics.loadChartDetail") { [self] args, call in
            guard args.count == 2, let source = args[0].asString, let x = args[1].asDouble,
                  let milliseconds = Int64(exactly: (x * 1_000).rounded()) else { return }
            loadDetail(source: source, milliseconds: milliseconds, reply: call.send)
        }
    }

    private func loadDetail(source: String, milliseconds: Int64, reply: @escaping (String, [Value]) -> Void) {
        let request = MetaDisposable()
        lock.lock()
        guard let entry = entries.values.first(where: { $0.source == source }),
              let type = entry.type, let graph = entry.graph, let load = entry.loadDetails else {
            lock.unlock()
            return
        }
        let previous = detailRequests.updateValue(request, forKey: entry.id)
        lock.unlock()
        previous?.dispose()

        let onDispose: () -> Void = { [weak self, weak request] in
            guard let self, let request else { return }
            self.lock.lock()
            if self.detailRequests[entry.id] === request {
                self.detailRequests[entry.id] = nil
            }
            self.lock.unlock()
        }
        let result = load(graph, milliseconds) |> take(1) |> map { detail -> Value? in
            guard case let .some(.Loaded(_, data)) = detail, let collection = try? Self.parse(data) else { return nil }
            return .record(Self.fields(collection, type: type, rate: entry.rate, zoomed: true))
        } |> deliverOnMainQueue |> afterDisposed(onDispose)
        let signal = window().map { showModalProgress(signal: result, for: $0) } ?? result
        request.set(signal.start(next: { [weak self, weak request] detail in
            guard let self, let request, let detail else { return }
            self.lock.lock()
            let isCurrent = self.detailRequests[entry.id] === request && self.entries[entry.id]?.source == source
            self.lock.unlock()
            if isCurrent {
                reply("statsChartDetail", [.string(entry.id), .string(source), detail])
            }
        }, completed: { [weak request] in
            request?.dispose()
        }))
    }

    private static func parse(_ data: String) throws -> ChartsCollection {
        guard let object = try JSONSerialization.jsonObject(with: Data(data.utf8)) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return try ChartsCollection(from: object)
    }

    private static func fields(_ collection: ChartsCollection, type: ChartItemType, rate: Double, zoomable: Bool = false, zoomed: Bool = false) -> [String: Value] {
        let axis = collection.axisValues.map(\.timeIntervalSince1970)
        let series: [Value] = collection.chartValues.enumerated().map { index, chart in
            .record([
                "id": .string("y\(index)"),
                "name": .string(chart.name),
                "color": .string(hexColor(chart.color)),
                "values": .list(chart.values.map(Value.double)),
            ])
        }
        let interval = axis.count > 1 && type.loomType.usesTrailingBuckets ? axis[1] - axis[0] : 0
        let span = (axis.last ?? 0) - (axis.first ?? 0) + interval
        let start = span > 0 && !zoomed ? max(interval / span, 1 - 60 * 86_400 / span) : 0
        let format: ChartXFormat
        if zoomed {
            format = axis.count > 1 && axis[1] - axis[0] <= 300 ? .minutes5 : .hour
        } else {
            format = type.xFormat
        }
        return [
            "state": "chart",
            "type": .string(type.loomType.rawValue),
            "series": .list(series),
            "x": .list(axis.map(Value.double)),
            "range": [.double(start), 1],
            "options": [
                "dualAxis": .bool(type.dualAxis),
                "xFormat": .string(format.rawValue),
                "currency": .string(type.currency),
                "rate": .double(rate),
                "zoomable": .bool(zoomable),
                "zoomed": .bool(zoomed),
                "zoomToPie": .bool(type.loomType == .percent),
                "minRange": .double(type.minimumRange),
            ],
        ]
    }

    private static func hexColor(_ color: NSColor) -> String {
        guard let rgb = color.usingColorSpace(.sRGB) else { return "" }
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

    public func overview(_ id: String, items: [ChannelOverviewItem]) -> Value {
        StatisticsOverviewLoomLibrary.record(id: id, items: items, skeletonCount: 0)
    }

    public func overviewSkeleton(_ id: String, count: Int) -> Value {
        StatisticsOverviewLoomLibrary.record(id: id, items: [], skeletonCount: count)
    }
}

private extension ChartItemType {
    var loomType: ChartType {
        switch self {
        case .lines, .twoAxis: return .line
        case .pie, .area: return .percent
        case .bars, .currency: return .stackedBars
        case .step, .twoAxisStep, .hourlyStep, .twoAxisHourlyStep, .twoAxis5MinStep: return .step
        }
    }

    var xFormat: ChartXFormat {
        switch self {
        case .hourlyStep: return .timeOfDay
        case .twoAxisHourlyStep: return .hour
        case .twoAxis5MinStep: return .minutes5
        default: return .day
        }
    }

    var dualAxis: Bool {
        switch self {
        case .twoAxis, .twoAxisStep, .twoAxisHourlyStep, .twoAxis5MinStep: return true
        default: return false
        }
    }

    var currency: String {
        if case let .currency(value) = self { return value }
        return ""
    }

    var minimumRange: Double {
        switch self {
        case .pie, .area, .bars, .currency, .step, .hourlyStep: return 0.05
        default: return 0.085
        }
    }

    var supportsDetailZoom: Bool {
        switch self {
        case .step, .twoAxisStep: return true
        default: return false
        }
    }
}
