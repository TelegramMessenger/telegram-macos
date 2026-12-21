import Foundation

final class BinaryPlistStringTable {
    private let data: NSData
    private let base: UnsafePointer<UInt8>

    private struct Entry {
        static let offsetMask = 0x00ff_ffff

        let keyLocation: UInt32
        let valueOffset: UInt32
    }

    private let slots: [UInt16]
    private let entries: [Entry]
    private let mask: Int
    private let limit: Int
    private let nonASCII: [String: String]?

    init?(data: NSData) {
        let length = data.length
        guard length > 40, length < Int(UInt32.max) else {
            return nil
        }
        let pointer = data.bytes.assumingMemoryBound(to: UInt8.self)
        guard memcmp(pointer, "bplist00", 8) == 0 else {
            return nil
        }
        let trailer = length - 32
        let offsetSize = Int(pointer[trailer + 6])
        let refSize = Int(pointer[trailer + 7])
        let objectCount = binaryPlistReadInt(pointer + trailer + 8, 8)
        let topObject = binaryPlistReadInt(pointer + trailer + 16, 8)
        let offsetTable = binaryPlistReadInt(pointer + trailer + 24, 8)
        guard (1 ... 8).contains(offsetSize), (1 ... 8).contains(refSize), objectCount > 0, objectCount <= length, topObject >= 0, topObject < objectCount, offsetTable >= 8, offsetTable <= trailer, offsetTable + objectCount * offsetSize <= trailer else {
            return nil
        }
        func objectOffset(_ index: Int) -> Int? {
            guard index >= 0, index < objectCount else {
                return nil
            }
            let offset = binaryPlistReadInt(pointer + offsetTable + index * offsetSize, offsetSize)
            return offset >= 8 && offset < offsetTable ? offset : nil
        }
        guard let dictOffset = objectOffset(topObject), pointer[dictOffset] >> 4 == 0xD, let (entryCount, refsStart) = binaryPlistObjectLength(pointer, dictOffset, limit: offsetTable), entryCount >= 0, entryCount <= objectCount, refsStart + entryCount * 2 * refSize <= offsetTable else {
            return nil
        }

        var capacity = 16
        while capacity < entryCount * 2 {
            capacity <<= 1
        }
        let mask = capacity - 1
        let needsHighWords = entryCount > Int(UInt16.max)
        var slots = Array(repeating: UInt16(0), count: needsHighWords ? capacity * 2 : capacity)
        var entries: [Entry] = []
        entries.reserveCapacity(entryCount)
        var nonASCII: [String: String] = [:]
        for entry in 0 ..< entryCount {
            guard let keyOffset = objectOffset(binaryPlistReadInt(pointer + refsStart + entry * refSize, refSize)), let valueOffset = objectOffset(binaryPlistReadInt(pointer + refsStart + (entryCount + entry) * refSize, refSize)), binaryPlistStringIsValid(pointer, valueOffset, limit: offsetTable) else {
                return nil
            }
            if pointer[keyOffset] >> 4 == 0x5, let (keyLength, keyStart) = binaryPlistObjectLength(pointer, keyOffset, limit: offsetTable), keyStart + keyLength <= offsetTable {
                let hash = localizedStringTableHash(UnsafeRawPointer(pointer + keyStart), keyLength).hash
                var slot = Int(truncatingIfNeeded: hash) & mask
                while slots[slot] != 0 || (needsHighWords && slots[capacity + slot] != 0) {
                    slot = (slot + 1) & mask
                }
                let key: Int
                if offsetTable <= Entry.offsetMask, (1 ... 255).contains(keyLength) {
                    key = keyStart | (keyLength << 24)
                } else {
                    key = keyOffset
                }
                entries.append(Entry(keyLocation: UInt32(truncatingIfNeeded: key), valueOffset: UInt32(truncatingIfNeeded: valueOffset)))
                slots[slot] = UInt16(truncatingIfNeeded: entries.count)
                if needsHighWords {
                    slots[capacity + slot] = UInt16(entries.count >> 16)
                }
            } else if let key = binaryPlistString(pointer, keyOffset, limit: offsetTable), let value = binaryPlistString(pointer, valueOffset, limit: offsetTable) {
                nonASCII[key] = value
            } else {
                return nil
            }
        }
        self.data = data
        self.base = pointer
        self.mask = mask
        self.entries = entries
        self.slots = slots
        self.nonASCII = nonASCII.isEmpty ? nil : nonASCII
        self.limit = offsetTable
    }

    @inline(__always)
    subscript(key: String, asciiHash: UInt64? = nil) -> String? {
        let result = probe(key, asciiHash: asciiHash)
        return result.found ? result.value : lookupFallback(key)
    }

    @inline(__always)
    private func probe(_ key: String, asciiHash: UInt64?) -> (found: Bool, value: String?) {
        if let result = key.utf8.withContiguousStorageIfAvailable({ lookup($0, asciiHash: asciiHash) }) {
            return result
        }
        var contiguous = key
        contiguous.makeContiguousUTF8()
        guard let result = contiguous.utf8.withContiguousStorageIfAvailable({ lookup($0, asciiHash: asciiHash) }) else {
            return (true, nil)
        }
        return result
    }

    private func lookupFallback(_ key: String) -> String? {
        if let nonASCII {
            if let value = nonASCII[key] { return value }
            guard !isASCII(key) else { return nil }
        }
        guard let ascii = asciiAliasForNonASCIIKey(key) else { return nil }
        return probe(ascii, asciiHash: nil).value
    }

    @inline(__always)
    private func lookup(_ utf8: UnsafeBufferPointer<UInt8>, asciiHash: UInt64?) -> (found: Bool, value: String?) {
        let length = utf8.count
        let key = UnsafeRawPointer(utf8.baseAddress ?? UnsafePointer(base))
        let hash: UInt64
        if let asciiHash {
            hash = asciiHash
        } else {
            let computed = localizedStringTableHash(key, length)
            guard computed.ascii else {
                return (false, nil)
            }
            hash = computed.hash
        }
        var slot = Int(truncatingIfNeeded: hash) & mask
        while true {
            var index = Int(slots[slot])
            if entries.count > Int(UInt16.max) {
                index |= Int(slots[mask + 1 + slot]) << 16
            }
            if index == 0 {
                return (nonASCII == nil, nil)
            }
            let stored = entries[index - 1]
            slot = (slot + 1) & mask
            let encodedKey = Int(stored.keyLocation)
            let keyStart: Int
            if limit <= Entry.offsetMask, encodedKey > Entry.offsetMask {
                guard encodedKey >> 24 == length else { continue }
                keyStart = encodedKey & Entry.offsetMask
            } else {
                guard let (keyLength, start) = binaryPlistObjectLength(base, encodedKey, limit: limit), keyLength == length else { continue }
                keyStart = start
            }
            if memcmp(base + keyStart, key, length) == 0 {
                return (true, binaryPlistString(base, Int(stored.valueOffset), limit: limit))
            }
        }
    }
}

@inline(__always)
private func binaryPlistReadInt(_ pointer: UnsafePointer<UInt8>, _ size: Int) -> Int {
    @inline(__always)
    func read(_ size: Int) -> Int {
        var value = 0
        for index in 0 ..< size {
            value = (value << 8) | Int(pointer[index])
        }
        return value
    }
    switch size {
    case 1: return read(1)
    case 2: return read(2)
    case 4: return read(4)
    default: return read(size)
    }
}

@inline(__always)
private func binaryPlistObjectLength(_ base: UnsafePointer<UInt8>, _ offset: Int, limit: Int) -> (Int, Int)? {
    let info = Int(base[offset] & 0x0F)
    if info != 0x0F {
        return (info, offset + 1)
    }
    guard offset + 2 <= limit else {
        return nil
    }
    let marker = base[offset + 1]
    let size: Int
    if marker == 0x10 {
        size = 1
    } else {
        guard (0x11 ... 0x13).contains(marker) else { return nil }
        size = 1 << (marker & 3)
    }
    guard offset + 2 + size <= limit else { return nil }
    let value = binaryPlistReadInt(base + offset + 2, size)
    guard value >= 0, value <= limit else {
        return nil
    }
    return (value, offset + 2 + size)
}

@inline(__always)
private func binaryPlistString(_ base: UnsafePointer<UInt8>, _ offset: Int, limit: Int) -> String? {
    let type = base[offset] >> 4
    guard type == 0x5 || type == 0x6, let (length, start) = binaryPlistObjectLength(base, offset, limit: limit) else {
        return nil
    }
    if type == 0x5 {
        guard start + length <= limit else {
            return nil
        }
        return String(decoding: UnsafeBufferPointer(start: base + start, count: length), as: UTF8.self)
    }
    guard start + length * 2 <= limit else {
        return nil
    }
    let units = UnsafeRawPointer(base + start)
    return withUnsafeTemporaryAllocation(of: UInt16.self, capacity: max(1, length)) { buffer -> String in
        for index in 0 ..< length {
            buffer[index] = UInt16(bigEndian: units.loadUnaligned(fromByteOffset: index * 2, as: UInt16.self))
        }
        return String(decoding: UnsafeBufferPointer(start: buffer.baseAddress, count: length), as: UTF16.self)
    }
}

@inline(__always)
private func binaryPlistStringIsValid(_ base: UnsafePointer<UInt8>, _ offset: Int, limit: Int) -> Bool {
    let type = base[offset] >> 4
    guard type == 0x5 || type == 0x6, let (length, start) = binaryPlistObjectLength(base, offset, limit: limit) else {
        return false
    }
    return start + (type == 0x5 ? length : length * 2) <= limit
}
