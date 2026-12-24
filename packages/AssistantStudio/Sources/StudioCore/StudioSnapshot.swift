import Foundation

package enum StudioSnapshot {
    package static let maximumBytes = DraftStore.maxTotalBytes + (64 << 10)

    package static func read(_ url: URL) -> [String: Data]? {
        guard let details = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              details.isRegularFile == true, details.isSymbolicLink != true,
              let size = details.fileSize, size <= maximumBytes,
              let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { file.closeFile() }
        let bytes: Data
        if #available(macOS 10.15.4, *) {
            guard let read = try? file.read(upToCount: maximumBytes + 1) else { return nil }
            bytes = read
        } else {
            bytes = file.readData(ofLength: maximumBytes + 1)
        }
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
            let limit = path.hasPrefix("assets/") ? DraftStore.maxAssetBytes : DraftStore.maxFileBytes
            guard let data = object(value, kind: 4, maximum: min(remaining, limit)),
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
