import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

public struct LoomAppDataAvatarVideo {
    public let peer: Peer, resource: MediaResource, startTimestamp: Double?, source: String
    public init(peer: Peer, resource: MediaResource, startTimestamp: Double?, source: String) { (self.peer, self.resource, self.startTimestamp, self.source) = (peer, resource, startTimestamp, source) }
}
public struct LoomAppDataImages {
    public let items: [String: ImageMediaReference], webFiles: [String: TelegramMediaWebFile], files: [String: FileMediaReference]
    public let secretItems: [String: ImageMediaReference], secretFiles: [String: FileMediaReference], photos: [String: ImageMediaReference]
    public init(_ items: [String: ImageMediaReference], webFiles: [String: TelegramMediaWebFile] = [:], files: [String: FileMediaReference] = [:], secretItems: [String: ImageMediaReference] = [:], secretFiles: [String: FileMediaReference] = [:], photos: [String: ImageMediaReference] = [:]) {
        (self.items, self.webFiles, self.files, self.secretItems, self.secretFiles, self.photos) = (items, webFiles, files, secretItems, secretFiles, photos)
    }
    var isEmpty: Bool { items.isEmpty && webFiles.isEmpty && files.isEmpty && secretItems.isEmpty && secretFiles.isEmpty && photos.isEmpty }
}

public struct LoomAppDataNatives {
    let items: [Any]
    public init(items: [Any]) { self.items = items }
}

public final class LoomAppDataChartStore {
    public init() {}
    public enum Kind: String {
        case lines, twoAxis, pie, area, bars, step, twoAxisStep, hourlyStep, twoAxisHourlyStep, twoAxis5MinStep, currency
        var zoomable: Bool { self == .step || self == .twoAxisStep }
    }
    public typealias Load = (StatsGraph, Int64) -> Signal<StatsGraph?, NoError>

    private struct Entry { let graph: StatsGraph?, kind: Kind, currency: String, rate: Double, record: Value, source: String, load: Load? }
    private var entries: [String: Entry] = [:]
    private static var version = 0
    private var requested: [String: String] = [:]
    public func placeholders(_ ids: [String]) -> Value {
        requested.removeAll()
        return .record(Dictionary(uniqueKeysWithValues: ids.map { ($0, skeleton($0, seriesCount: $0 == "growthGraph" ? 1 : 2)) }))
    }
    public func loadGraph(_ id: String, _ graph: StatsGraph, _ kind: Kind, _ load: () -> Void, detail: Load? = nil) -> Value {
        if case let .OnDemand(token) = graph {
            if requested.updateValue(token, forKey: id) != token { load() }
        } else { requested[id] = nil }
        return record(id, graph, kind: kind, seriesCount: id == "growthGraph" ? 1 : 2, detail: detail)
    }
    public func skeleton(_ id: String, seriesCount: Int) -> Value {
        if let entry = entries[id], entry.graph == nil, case let .record(fields) = entry.record, fields["seriesCount"] == .int(seriesCount) { return entry.record }
        return store(id, ["state": "skeleton", "seriesCount": .int(seriesCount)], graph: nil, kind: .lines)
    }
    public func clear(_ id: String) { entries[id] = nil }
    public func record(_ id: String, _ graph: StatsGraph, kind: Kind, seriesCount: Int, currency: String = "", rate: Double = 1, detail: Load? = nil) -> Value {
        let load = kind.zoomable ? detail : nil
        if let current = entries[id], current.graph == graph, current.kind == kind, current.currency == currency, current.rate == rate, (current.load == nil) == (load == nil) { return current.record }
        switch graph {
        case let .Loaded(_, data):
            do { return store(id, fields(try StatisticsChartColumns.data(data), kind: kind, currency: currency, rate: rate, zoomable: load != nil, zoomed: false), graph: graph, kind: kind, currency: currency, rate: rate, load: load) } catch {
                return store(id, ["state": "error", "error": .string(error.localizedDescription)], graph: graph, kind: kind)
            }
        case .OnDemand: return store(id, ["state": "skeleton", "seriesCount": .int(seriesCount)], graph: graph, kind: kind, currency: currency, rate: rate, load: load)
        case let .Failed(error): return store(id, ["state": "error", "error": .string(error)], graph: graph, kind: kind)
        case .Empty:
            entries[id] = nil
            return ["id": .string(id), "state": "empty"]
        }
    }
    private func fields(_ data: (x: [Double], series: [Value]), kind: Kind, currency: String = "", rate: Double = 1, zoomable: Bool, zoomed: Bool) -> [String: Value] {
        ["state": "chart", "kind": .string(kind.rawValue), "series": .list(data.series), "x": .list(data.x.map(Value.double)),
         "currency": .string(currency), "rate": .double(rate), "zoomable": .bool(zoomable), "zoomed": .bool(zoomed)]
    }
    public func unavailable(_ id: String) -> Value { store(id, ["state": "unavailable"], graph: nil, kind: .lines) }
    public func detail(source: String, x: Int64) -> Signal<Value?, NoError>? {
        guard let (id, entry) = entries.first(where: { $0.value.source == source }), let graph = entry.graph, let load = entry.load else { return nil }
        let kind = entry.kind, currency = entry.currency, rate = entry.rate
        return load(graph, x) |> take(1) |> map { [weak self] detail -> Value? in
            guard let self, case let .some(.Loaded(_, data)) = detail, let parsed = try? StatisticsChartColumns.data(data) else { return nil }
            var fields = self.fields(parsed, kind: kind, currency: currency, rate: rate, zoomable: false, zoomed: true)
            fields["id"] = .string(id)
            fields["source"] = .string(source)
            return .record(LoomRecord(fields))
        }
    }
    private func store(_ id: String, _ fields: [String: Value], graph: StatsGraph?, kind: Kind, currency: String = "", rate: Double = 1, load: Load? = nil) -> Value {
        Self.version += 1
        let source = "chart:\(id)#\(Self.version)"
        var fields = fields
        fields["source"] = .string(source)
        fields["id"] = .string(id)
        let record = Value.record(LoomRecord(fields))
        entries[id] = Entry(graph: graph, kind: kind, currency: currency, rate: rate, record: record, source: source, load: load)
        return record
    }
}
