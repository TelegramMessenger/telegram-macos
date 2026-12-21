import Foundation

final class LocalizedStringTable {
    struct Builder {
        fileprivate var keyBytes: [UInt8] = []
        fileprivate var keyOffsets: [UInt32] = [0]
        fileprivate var values: ContiguousArray<String> = []
        fileprivate var nonASCII: [String: String] = [:]

        init(capacity: Int = 0) {
            guard capacity > 0 else { return }
            let estimatedBytesPerKey = 32
            keyBytes.reserveCapacity(capacity * estimatedBytesPerKey)
            values.reserveCapacity(capacity)
            keyOffsets.reserveCapacity(capacity + 1)
        }

        @inline(__always)
        private mutating func appendASCII(_ key: String) -> Bool {
            if #available(macOS 26.0, *), key.isContiguousUTF8 {
                var utf8 = key.utf8Span
                guard utf8.checkForASCII() else { return false }
                keyBytes.append(contentsOf: key.utf8)
            } else {
                guard isASCII(key) else { return false }
                keyBytes.append(contentsOf: key.utf8)
            }
            return true
        }

        @inline(__always)
        mutating func set(_ value: String, forKey key: String, suffix: String = "") {
            if (suffix.isEmpty || isASCII(suffix)) && appendASCII(key) {
                if !suffix.isEmpty {
                    keyBytes.append(contentsOf: suffix.utf8)
                }
                keyOffsets.append(UInt32(keyBytes.count))
                values.append(value)
                return
            }
            setNonASCII(value, forKey: key, suffix: suffix)
        }

        @inline(never)
        private mutating func setNonASCII(_ value: String, forKey key: String, suffix: String) {
            let fullKey = suffix.isEmpty ? key : key + suffix
            if let normalized = asciiAliasForNonASCIIKey(fullKey) {
                keyBytes.append(contentsOf: normalized.utf8)
                keyOffsets.append(UInt32(keyBytes.count))
                values.append(value)
            } else {
                nonASCII[fullKey] = value
            }
        }
    }

    private let keyBytes: UnsafeMutablePointer<UInt8>
    private let keyOffsets: UnsafeMutablePointer<UInt32>
    private let slots: UnsafeMutablePointer<UInt32>
    private let mask: Int
    private let values: ContiguousArray<String>
    private let nonASCII: [String: String]
    let count: Int

    convenience init(_ dictionary: [String: String]) {
        var builder = Builder(capacity: dictionary.count)
        for (key, value) in dictionary {
            builder.set(value, forKey: key)
        }
        self.init(builder)
    }

    init(_ builder: Builder) {
        let entryCount = builder.values.count
        let keyBytes = UnsafeMutablePointer<UInt8>.allocate(capacity: max(1, builder.keyBytes.count))
        builder.keyBytes.withUnsafeBufferPointer { source in
            if let base = source.baseAddress {
                keyBytes.initialize(from: base, count: source.count)
            }
        }
        let keyOffsets = UnsafeMutablePointer<UInt32>.allocate(capacity: builder.keyOffsets.count)
        builder.keyOffsets.withUnsafeBufferPointer { source in
            keyOffsets.initialize(from: source.baseAddress!, count: source.count)
        }
        var capacity = 16
        while capacity < entryCount * 2 {
            capacity <<= 1
        }
        let mask = capacity - 1
        let slots = UnsafeMutablePointer<UInt32>.allocate(capacity: capacity)
        slots.initialize(repeating: 0, count: capacity)

        var liveEntries = 0
        var values = builder.values
        for index in 0 ..< entryCount {
            let start = Int(keyOffsets[index])
            let length = Int(keyOffsets[index + 1]) - start
            let key = UnsafeRawPointer(keyBytes + start)
            var slot = Int(truncatingIfNeeded: localizedStringTableHash(key, length).hash) & mask
            while true {
                let stored = slots[slot]
                if stored == 0 {
                    slots[slot] = UInt32(index + 1)
                    liveEntries += 1
                    break
                }
                let other = Int(stored) - 1
                let otherStart = Int(keyOffsets[other])
                if Int(keyOffsets[other + 1]) - otherStart == length, memcmp(keyBytes + otherStart, key, length) == 0 {
                    values[other] = values[index]
                    values[index] = ""
                    break
                }
                slot = (slot + 1) & mask
            }
        }
        self.keyBytes = keyBytes
        self.keyOffsets = keyOffsets
        self.slots = slots
        self.mask = mask
        self.values = values
        self.nonASCII = builder.nonASCII
        self.count = liveEntries + builder.nonASCII.count
    }

    deinit {
        keyBytes.deallocate()
        keyOffsets.deallocate()
        slots.deallocate()
    }

    subscript(key: String, asciiHash: UInt64? = nil) -> String? {
        if let result = key.utf8.withContiguousStorageIfAvailable({ lookup($0, asciiHash: asciiHash) }) {
            return result.found ? result.value : lookupNonASCII(key)
        }
        var contiguous = key
        contiguous.makeContiguousUTF8()
        guard let result = contiguous.utf8.withContiguousStorageIfAvailable({ lookup($0, asciiHash: asciiHash) }) else {
            return nil
        }
        return result.found ? result.value : lookupNonASCII(key)
    }

    @inline(__always)
    private func lookup(_ utf8: UnsafeBufferPointer<UInt8>, asciiHash: UInt64?) -> (found: Bool, value: String?) {
        let length = utf8.count
        let key = UnsafeRawPointer(utf8.baseAddress ?? UnsafePointer(keyBytes))
        if let asciiHash {
            return (true, find(key, length, asciiHash))
        }
        let (hash, ascii) = localizedStringTableHash(key, length)
        if !ascii {
            return (false, nil)
        }
        return (true, find(key, length, hash))
    }

    @inline(__always)
    private func find(_ key: UnsafeRawPointer, _ length: Int, _ hash: UInt64) -> String? {
        var slot = Int(truncatingIfNeeded: hash) & mask
        while true {
            let stored = slots[slot]
            if stored == 0 {
                return nil
            }
            let index = Int(stored) - 1
            let start = Int(keyOffsets[index])
            if Int(keyOffsets[index + 1]) - start == length, memcmp(keyBytes + start, key, length) == 0 {
                return values[index]
            }
            slot = (slot + 1) & mask
        }
    }

    private func lookupNonASCII(_ key: String) -> String? {
        if let ascii = asciiAliasForNonASCIIKey(key) {
            return self[ascii]
        }
        return nonASCII.isEmpty ? nil : nonASCII[key]
    }
}

@inline(__always)
func asciiAliasForNonASCIIKey(_ key: String) -> String? {
    let scalars = key.unicodeScalars
    guard let first = scalars.firstIndex(where: { !$0.isASCII }) else { return nil }
    var ascii = String.UnicodeScalarView()
    for scalar in scalars[first...] {
        switch scalar.value {
        case 0 ..< 128: ascii.append(scalar)
        case 0x037E: ascii.append(";")
        case 0x1FEF: ascii.append("`")
        case 0x212A: ascii.append("K")
        default: return nil
        }
    }
    return String(scalars[..<first]) + String(ascii)
}

func isASCII(_ string: String) -> Bool {
    if #available(macOS 26.0, *), string.isContiguousUTF8 {
        var bytes = string.utf8Span
        return bytes.checkForASCII()
    }
    return !string.utf8.contains(where: { $0 >= 0x80 })
}

@inline(__always)
func localizedStringTableHash(_ base: UnsafeRawPointer, _ count: Int) -> (hash: UInt64, ascii: Bool) {
    let multiplier: UInt64 = 0x9E3779B97F4A7C15
    var hash: UInt64 = 0x243F6A8885A308D3 ^ UInt64(truncatingIfNeeded: count)
    var bits: UInt64 = 0
    var offset = 0
    while offset + 8 <= count {
        let word = UInt64(littleEndian: base.loadUnaligned(fromByteOffset: offset, as: UInt64.self))
        bits |= word
        hash = (hash ^ word) &* multiplier
        hash ^= hash >> 29
        offset += 8
    }
    let rest = count - offset
    if rest > 0 {
        var word: UInt64
        if count >= 8 {
            word = UInt64(littleEndian: base.loadUnaligned(fromByteOffset: count - 8, as: UInt64.self)) >> UInt64(8 * (8 - rest))
        } else {
            word = 0
            var shift: UInt64 = 0
            while offset < count {
                word |= UInt64(base.load(fromByteOffset: offset, as: UInt8.self)) << shift
                shift += 8
                offset += 1
            }
        }
        bits |= word
        hash = (hash ^ word) &* multiplier
        hash ^= hash >> 29
    }
    hash ^= hash >> 32
    hash = hash &* 0xD6E8FEB86659FD93
    hash ^= hash >> 32
    return (hash, bits & 0x8080808080808080 == 0)
}
