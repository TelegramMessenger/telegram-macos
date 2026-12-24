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
    static let coalesceWindow: TimeInterval = 30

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
        try checkFolder(root)
        let folder = root.appendingPathComponent(id, isDirectory: true)
        try checkFolder(folder)
        guard let data = try read(folder.appendingPathComponent("index.json"), maximum: maxIndexBytes) else { return [] }
        return try metadata.decode([StudioEdit].self, from: data)
    }

    private static func checkFolder(_ url: URL) throws {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        do {
            let values = try url.resourceValues(forKeys: keys)
            guard values.isDirectory == true, values.isSymbolicLink != true else {
                throw StudioError.denied("Invalid edit history folder")
            }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return
        }
    }

    private static func read(_ url: URL, maximum: Int) throws -> Data? {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        do {
            let values = try url.resourceValues(forKeys: keys)
            guard values.isRegularFile == true, values.isSymbolicLink != true,
                  let size = values.fileSize, (1...maximum).contains(size) else {
                throw StudioError.denied("Invalid edit history file")
            }
            let data = try Data(contentsOf: url)
            guard data.count == size else { throw StudioError.denied("Edit history changed while reading") }
            return data
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    @discardableResult
    package func record(_ id: String, actor: String, summary: String, before: [String: Data], after: [String: Data], coalesce: Bool = false,
                undoFrom: Int? = nil, apply: () throws -> Void = {}) throws -> StudioEdit? {
        guard DraftStore.validPluginID(id) else { return nil }
        let paths = Set(before.keys).union(after.keys).filter { before[$0] != after[$0] }.sorted()
        guard !paths.isEmpty else { return nil }
        let previous = try load(id)
        var list = previous
        if let undoFrom {
            for index in list.indices where list[index].seq >= undoFrom && list[index].actor != "undo" {
                list[index].undone = true
            }
        }
        if coalesce, var last = list.last, last.actor == actor, !last.undone, Date().timeIntervalSince(last.date) < Self.coalesceWindow {
            last.date = Date()
            last.paths = Array(Set(last.paths).union(paths).sorted().prefix(DraftStore.maxFiles * 2))
            last.summary = String(summary.prefix(200))
            list[list.count - 1] = last
            try save(id, list)
            do { try apply() } catch {
                try? save(id, previous)
                throw error
            }
            return last
        }
        let seq = (list.last?.seq ?? 0) + 1
        try FileManager.default.createDirectory(at: folder(id), withIntermediateDirectories: true)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(before).write(to: snapshotURL(id, seq), options: .atomic)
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
              (try? Self.checkFolder(root)) != nil, (try? Self.checkFolder(folder(id))) != nil,
              let data = try? Self.read(snapshotURL(id, seq), maximum: DraftStore.maxTotalBytes + 64 * 1024) else { return nil }
        return StudioSnapshot.decode(data)
    }

    private func folder(_ id: String) -> URL { root.appendingPathComponent(id, isDirectory: true) }
    private func indexURL(_ id: String) -> URL { folder(id).appendingPathComponent("index.json") }
    private func snapshotURL(_ id: String, _ seq: Int) -> URL { folder(id).appendingPathComponent("\(seq).before.plist") }

    private func save(_ id: String, _ list: [StudioEdit]) throws {
        try FileManager.default.createDirectory(at: folder(id), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(list)
        guard data.count <= Self.maxIndexBytes else { throw StudioError.budget("Edit history exceeds its size limit") }
        try data.write(to: indexURL(id), options: .atomic)
        loaded[id] = .success(list)
    }
}
