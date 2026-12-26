import Foundation
import LoomUI

public struct StudioEdit: Codable, Equatable {
    public let seq: Int
    public var date: Date
    public let actor: String
    public var summary: String
    public var paths: [String]
    public var undone: Bool
}

package final class StudioEditLedger {
    static let maxEntries = 120
    static let maxIndexBytes = 8 * 1024 * 1024

    package let root: URL
    private let metadata: StudioMetadata
    private var loaded: [String: Result<[StudioEdit], StudioError>]

    package init(root: URL, metadata: StudioMetadata, prepared: [String: Result<[StudioEdit], StudioError>] = [:]) {
        self.root = root
        self.metadata = metadata
        loaded = prepared
    }

    package static func prepare(root: URL, metadata: StudioMetadata) throws -> [String: Result<[StudioEdit], StudioError>] {
        guard let folders = try? FileManager.default.contentsOfDirectory(atPath: root.path) else { return [:] }
        var prepared: [String: Result<[StudioEdit], StudioError>] = [:]
        for id in folders.sorted() where DraftStore.validPluginID(id) {
            do {
                prepared[id] = .success(try read(root: root, id: id, metadata: metadata))
            } catch let error as LoomCompilation.Failure where error.transient {
                throw error
            } catch let error where metadata.pendingInputs(error) != nil {
                throw error
            } catch let error as StudioError {
                prepared[id] = .failure(error)
            } catch {
                prepared[id] = .failure(StudioError("Invalid edit history"))
            }
        }
        return prepared
    }

    package func entries(_ id: String) -> [StudioEdit] {
        (try? load(id)) ?? []
    }

    private func load(_ id: String) throws -> [StudioEdit] {
        guard DraftStore.validPluginID(id) else { throw StudioError.denied("Invalid draft id") }
        if let cached = loaded[id] { return try cached.get() }
        let entries = try Self.read(root: root, id: id, metadata: metadata)
        loaded[id] = .success(entries)
        return entries
    }

    private static func read(root: URL, id: String, metadata: StudioMetadata) throws -> [StudioEdit] {
        try StudioSnapshot.checkFolder(root)
        let folder = root.appendingPathComponent(id, isDirectory: true)
        try StudioSnapshot.checkFolder(folder)
        guard let data = try StudioSnapshot.readRegularBytes(folder.appendingPathComponent("index.json"), minimum: 1, maximum: maxIndexBytes) else { return [] }
        return try metadata.decode([StudioEdit].self, from: data)
    }

    @discardableResult
    package func record(_ id: String, actor: String, summary: String, before: [String: Data], after: [String: Data],
                        apply: () throws -> Void = {}) throws -> StudioEdit? {
        guard DraftStore.validPluginID(id) else { return nil }
        let paths = Set(before.keys).union(after.keys).filter { before[$0] != after[$0] }.sorted()
        guard !paths.isEmpty else { return nil }
        let previous = try load(id)
        var list = previous
        let seq = (list.last?.seq ?? 0) + 1
        try StudioSnapshot.write(before, to: snapshotURL(id, seq))
        let edit = StudioEdit(seq: seq, date: Date(), actor: actor, summary: String(summary.prefix(200)), paths: paths, undone: false)
        list.append(edit)
        let discarded = list.dropLast(Self.maxEntries)
        list = Array(list.suffix(Self.maxEntries))
        do {
            try save(id, list)
            do { try apply() } catch {
                try save(id, previous)
                throw error
            }
        } catch {
            if !entries(id).contains(where: { $0.seq == seq }) {
                try? FileManager.default.removeItem(at: snapshotURL(id, seq))
            }
            throw error
        }
        for old in discarded { try? FileManager.default.removeItem(at: snapshotURL(id, old.seq)) }
        return edit
    }

    package func before(_ id: String, seq: Int) -> [String: Data]? {
        guard DraftStore.validPluginID(id),
              (try? StudioSnapshot.checkFolder(root)) != nil, (try? StudioSnapshot.checkFolder(folder(id))) != nil else { return nil }
        return StudioSnapshot.read(snapshotURL(id, seq))
    }

    private func folder(_ id: String) -> URL { root.appendingPathComponent(id, isDirectory: true) }
    private func indexURL(_ id: String) -> URL { folder(id).appendingPathComponent("index.json") }
    private func snapshotURL(_ id: String, _ seq: Int) -> URL { folder(id).appendingPathComponent("\(seq).before.plist") }

    private func save(_ id: String, _ list: [StudioEdit]) throws {
        try StudioSnapshot.writeJSON(list, to: indexURL(id), limit: Self.maxIndexBytes)
        loaded[id] = .success(list)
    }
}
