import Foundation
import PlatformServices

package enum StudioSnapshot {
    package static let maximumBytes = DraftStore.maxTotalBytes + (64 << 10)

    package static func checkFolder(_ url: URL) throws {
        do {
            _ = try Platform.current.regularFiles.openFolder(url.path)
        } catch let error as POSIXError where error.code == .ENOENT {
            return
        } catch {
            throw StudioError.denied("Invalid studio storage folder")
        }
    }

    package static func readRegularBytes(_ url: URL, minimum: Int = 0, maximum: Int) throws -> Data? {
        let file: PlatformOpenFile
        do {
            file = try Platform.current.regularFiles.openFile(url.path)
        } catch let error as POSIXError where error.code == .ENOENT {
            return nil
        } catch {
            throw StudioError.denied("Invalid studio storage file")
        }
        guard file.kind == .file, (minimum...maximum).contains(file.size) else {
            throw StudioError.denied("Invalid studio storage file")
        }
        let data = try file.read(upTo: maximum + 1)
        guard data.count == file.size else { throw StudioError.denied("Studio storage file changed while reading") }
        return data
    }

    package static func write(_ files: [String: Data], to url: URL) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try DraftStore.writeAtomically(try encoder.encode(files), to: url)
    }

    package static func writeJSON<T: Encodable>(_ value: T, to url: URL, limit: Int? = nil) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(value)
        if let limit, data.count > limit { throw StudioError.budget("Studio index exceeds its size limit") }
        try DraftStore.writeAtomically(data, to: url)
    }

    package static func read(_ url: URL) -> [String: Data]? {
        guard let bytes = (try? readRegularBytes(url, maximum: maximumBytes)) ?? nil else { return nil }
        return decode(bytes)
    }

    package static func decode(_ bytes: Data) -> [String: Data]? {
        guard (41...maximumBytes).contains(bytes.count), bytes.prefix(8).elementsEqual("bplist00".utf8) else { return nil }
        let start = bytes.startIndex
        let trailer = bytes.endIndex - 32
        let offsetWidth = Int(bytes[trailer + 6])
        let referenceWidth = Int(bytes[trailer + 7])
        guard (1...8).contains(offsetWidth), (1...8).contains(referenceWidth),
              let objectCount = integer(bytes, at: trailer + 8, width: 8, until: bytes.endIndex),
              (1...(DraftStore.maxFiles * 2 + 1)).contains(objectCount),
              let root = integer(bytes, at: trailer + 16, width: 8, until: bytes.endIndex), root < objectCount,
              let tableOffset = integer(bytes, at: trailer + 24, width: 8, until: bytes.endIndex),
              tableOffset >= 8, tableOffset == trailer - start - objectCount * offsetWidth else { return nil }
        let table = start + tableOffset
        var starts: [Int] = []
        starts.reserveCapacity(objectCount)
        for i in 0..<objectCount {
            guard let offset = integer(bytes, at: table + i * offsetWidth, width: offsetWidth, until: trailer),
                  (8..<tableOffset).contains(offset) else { return nil }
            starts.append(start + offset)
        }
        guard Set(starts).count == starts.count else { return nil }
        let sorted = starts.sorted()
        let ends = Dictionary(uniqueKeysWithValues: zip(sorted, sorted.dropFirst() + [table]))

        func object(_ index: Int, kind: UInt8, maximum: Int) -> (start: Int, count: Int, end: Int)? {
            guard starts.indices.contains(index) else { return nil }
            let marker = starts[index]
            guard let end = ends[marker], marker < end, bytes[marker] >> 4 == kind else { return nil }
            var content = marker + 1
            var count = Int(bytes[marker] & 15)
            if count == 15 {
                guard content < end, bytes[content] >> 4 == 1, (bytes[content] & 15) <= 3 else { return nil }
                let width = 1 << Int(bytes[content] & 15)
                content += 1
                guard let length = integer(bytes, at: content, width: width, until: end) else { return nil }
                count = length
                content += width
            }
            guard count <= maximum else { return nil }
            return (content, count, end)
        }

        guard let dictionary = object(root, kind: 13, maximum: DraftStore.maxFiles),
              dictionary.count <= (dictionary.end - dictionary.start) / (2 * referenceWidth),
              dictionary.end - dictionary.start == dictionary.count * 2 * referenceWidth else { return nil }
        let valuesBase = dictionary.start + dictionary.count * referenceWidth
        var files: [String: Data] = [:]
        var names = Set<String>()
        var remaining = DraftStore.maxTotalBytes
        for index in 0..<dictionary.count {
            let offset = index * referenceWidth
            guard let key = integer(bytes, at: dictionary.start + offset, width: referenceWidth, until: valuesBase),
                  let value = integer(bytes, at: valuesBase + offset, width: referenceWidth, until: dictionary.end),
                  let name = object(key, kind: 5, maximum: 200),
                  name.end - name.start == name.count,
                  let path = String(data: bytes[name.start..<name.end], encoding: .ascii),
                  DraftStore.allowedPath(path), names.insert(path.lowercased()).inserted else { return nil }
            guard let data = object(value, kind: 4, maximum: min(remaining, DraftStore.fileLimit(for: path))),
                  data.end - data.start == data.count else { return nil }
            files[path] = Data(bytes[data.start..<data.end])
            remaining -= data.count
        }
        return files
    }

    private static func integer(_ bytes: Data, at offset: Int, width: Int, until end: Int) -> Int? {
        guard offset >= bytes.startIndex, end <= bytes.endIndex, offset <= end, width <= end - offset else { return nil }
        var value: UInt64 = 0
        for index in offset..<(offset + width) { value = (value << 8) | UInt64(bytes[index]) }
        return Int(exactly: value)
    }
}
