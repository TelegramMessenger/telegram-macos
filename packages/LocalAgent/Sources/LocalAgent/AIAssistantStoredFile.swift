import Foundation
import TelegramCore

enum AIAssistantStorageLog {
    private static let lock = NSLock()
    private static var sink: (String) -> Void = { Logger.shared.log("AIAssistant", $0) }

    static func write(_ text: String) {
        lock.lock()
        let sink = self.sink
        lock.unlock()
        sink(text)
    }

    static func setSink(_ sink: @escaping (String) -> Void) {
        lock.lock()
        self.sink = sink
        lock.unlock()
    }
}

struct AIAssistantLossyArray<Element: Decodable>: Decodable {
    private struct Skipped: Decodable {}

    let elements: [Element]
    let dropped: Int

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        var elements: [Element] = []
        var dropped = 0
        while !container.isAtEnd {
            let index = container.currentIndex
            if let element = try? container.decode(Element.self) {
                elements.append(element)
                continue
            }
            dropped += 1
            if (try? container.decode(Skipped.self)) == nil {
                _ = try? container.decodeNil()
            }
            guard container.currentIndex > index else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "An element can't be skipped")
            }
        }
        self.elements = elements
        self.dropped = dropped
    }
}

enum AIAssistantDamagedFile {
    static let maximumCopies = 2

    private static func marker(for file: URL) -> String {
        return file.deletingPathExtension().lastPathComponent + ".damaged-"
    }

    static func copies(of file: URL) -> [URL] {
        let directory = file.deletingLastPathComponent()
        let prefix = marker(for: file)
        let suffix = "." + file.pathExtension
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else {
            return []
        }
        let found = names.compactMap { name -> (name: String, stamp: Int, index: Int)? in
            guard name.hasPrefix(prefix), name.hasSuffix(suffix), name.count > prefix.count + suffix.count else {
                return nil
            }
            let parts = name.dropFirst(prefix.count).dropLast(suffix.count).split(separator: "-", omittingEmptySubsequences: false)
            guard parts.count <= 2, let stamp = Int(parts[0]), let index = parts.count == 2 ? Int(parts[1]) : 1 else {
                return nil
            }
            return (name, stamp, index)
        }
        return found.sorted { $0.stamp != $1.stamp ? $0.stamp < $1.stamp : $0.index < $1.index }.map { directory.appendingPathComponent($0.name) }
    }

    private static func signature(_ file: URL) -> (size: NSNumber, modified: Date)? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path), let size = attributes[.size] as? NSNumber, let modified = attributes[.modificationDate] as? Date else {
            return nil
        }
        return (size, modified)
    }

    @discardableResult
    static func setAside(_ file: URL, keepingOriginal: Bool, now: Date = Date()) -> URL? {
        let manager = FileManager.default
        guard (try? AIAssistantEncryptedStorage.read(from: file)) != nil else { return nil }
        let existing = copies(of: file)
        if keepingOriginal, let original = signature(file), let same = existing.last(where: { signature($0).map { $0.size == original.size && $0.modified == original.modified } ?? false }) {
            return same
        }
        let directory = file.deletingLastPathComponent()
        let stamp = Int(now.timeIntervalSince1970)
        let names = (0 ..< 10).map { marker(for: file) + "\(stamp)" + ($0 == 0 ? "" : "-\($0 + 1)") + "." + file.pathExtension }
        guard let name = names.first(where: { !manager.fileExists(atPath: directory.appendingPathComponent($0).path) }) else {
            AIAssistantStorageLog.write("storage: \(file.lastPathComponent) in \(directory.lastPathComponent) is damaged and no free name is left for a copy")
            return nil
        }
        let target = directory.appendingPathComponent(name)
        do {
            try AIAssistantEncryptedStorage.keepAside(file, at: target, keepingOriginal: keepingOriginal)
        } catch {
            AIAssistantStorageLog.write("storage: \(file.lastPathComponent) in \(directory.lastPathComponent) is damaged and can't be kept aside (\(error.localizedDescription))")
            return nil
        }
        for old in copies(of: file).filter({ $0 != target }).dropLast(maximumCopies - 1) {
            AIAssistantEncryptedStorage.removeItem(at: old)
        }
        AIAssistantStorageLog.write("storage: \(file.lastPathComponent) in \(directory.lastPathComponent) \(keepingOriginal ? "has entries this build can't read; a copy is kept as" : "can't be read and is kept aside as") \(name)")
        return target
    }

    static func copied(beforeWritingOver file: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: file.path) else {
            return true
        }
        return setAside(file, keepingOriginal: true) != nil
    }

    static func read<Value: Decodable>(_ type: Value.Type, from file: URL, dropped: (Value) -> Int) -> Value? {
        return load(type, from: file, dropped: dropped).value
    }

    static func load<Value: Decodable>(_ type: Value.Type, from file: URL, dropped: (Value) -> Int) -> (value: Value?, damaged: Bool, keptAside: Bool, unavailable: Bool) {
        guard FileManager.default.fileExists(atPath: file.path) else {
            return (nil, false, false, false)
        }
        let data: Data
        do {
            data = try AIAssistantEncryptedStorage.read(from: file)
        } catch {
            return (nil, false, false, true)
        }
        guard !data.isEmpty else {
            return (nil, true, true, false)
        }
        guard let value = try? JSONDecoder().decode(type, from: data) else {
            return (nil, true, setAside(file, keepingOriginal: false) != nil, false)
        }
        if dropped(value) > 0 {
            return (value, true, setAside(file, keepingOriginal: true) != nil, false)
        }
        return (value, false, false, false)
    }
}
