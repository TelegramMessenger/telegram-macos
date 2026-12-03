import Foundation

final class BinaryPlistStringTable {
    private let data: NSData
    private let base: UnsafePointer<UInt8>
    private let keyOffsets: UnsafeMutablePointer<UInt32>
    private let valueOffsets: UnsafeMutablePointer<UInt32>
    private let slots: UnsafeMutablePointer<UInt32>
    private let mask: Int
    private let limit: Int
    private let nonASCII: [String: String]
    let count: Int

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
        let keyOffsets = UnsafeMutablePointer<UInt32>.allocate(capacity: max(1, entryCount))
        let valueOffsets = UnsafeMutablePointer<UInt32>.allocate(capacity: max(1, entryCount))
        let slots = UnsafeMutablePointer<UInt32>.allocate(capacity: capacity)
        slots.initialize(repeating: 0, count: capacity)
        let mask = capacity - 1
        var nonASCII: [String: String] = [:]
        var stored = 0
        var valid = true
        for entry in 0 ..< entryCount {
            guard let keyOffset = objectOffset(binaryPlistReadInt(pointer + refsStart + entry * refSize, refSize)), let valueOffset = objectOffset(binaryPlistReadInt(pointer + refsStart + (entryCount + entry) * refSize, refSize)), binaryPlistStringIsValid(pointer, valueOffset, limit: offsetTable) else {
                valid = false
                break
            }
            if pointer[keyOffset] >> 4 == 0x5, let (keyLength, keyStart) = binaryPlistObjectLength(pointer, keyOffset, limit: offsetTable), keyStart + keyLength <= offsetTable {
                keyOffsets[stored] = UInt32(keyOffset)
                valueOffsets[stored] = UInt32(valueOffset)
                stored += 1
                let hash = localizedStringTableHash(UnsafeRawPointer(pointer + keyStart), keyLength).hash
                var slot = Int(truncatingIfNeeded: hash) & mask
                while slots[slot] != 0 {
                    slot = (slot + 1) & mask
                }
                slots[slot] = UInt32(stored)
            } else if let key = binaryPlistString(pointer, keyOffset, limit: offsetTable), let value = binaryPlistString(pointer, valueOffset, limit: offsetTable) {
                nonASCII[key] = value
            } else {
                valid = false
                break
            }
        }
        guard valid else {
            keyOffsets.deallocate()
            valueOffsets.deallocate()
            slots.deallocate()
            return nil
        }
        self.data = data
        self.base = pointer
        self.keyOffsets = keyOffsets
        self.valueOffsets = valueOffsets
        self.slots = slots
        self.mask = mask
        self.nonASCII = nonASCII
        self.count = stored + nonASCII.count
        self.limit = offsetTable
    }

    deinit {
        keyOffsets.deallocate()
        valueOffsets.deallocate()
        slots.deallocate()
    }

    subscript(key: String, asciiHash: UInt64? = nil) -> String? {
        if let result = key.utf8.withContiguousStorageIfAvailable({ lookup($0, asciiHash: asciiHash) }) {
            return result.found ? result.value : nonASCII[key]
        }
        var contiguous = key
        contiguous.makeContiguousUTF8()
        guard let result = contiguous.utf8.withContiguousStorageIfAvailable({ lookup($0, asciiHash: asciiHash) }) else {
            return nil
        }
        return result.found ? result.value : nonASCII[key]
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
            let stored = slots[slot]
            if stored == 0 {
                return (true, nil)
            }
            let index = Int(stored) - 1
            let keyOffset = Int(keyOffsets[index])
            let marker = base[keyOffset]
            if marker & 0x0F != 0x0F {
                if Int(marker & 0x0F) == length, memcmp(base + keyOffset + 1, key, length) == 0 {
                    return (true, binaryPlistString(base, Int(valueOffsets[index]), limit: limit))
                }
            } else if let (keyLength, keyStart) = binaryPlistObjectLength(base, keyOffset, limit: limit), keyLength == length, memcmp(base + keyStart, key, length) == 0 {
                return (true, binaryPlistString(base, Int(valueOffsets[index]), limit: limit))
            }
            slot = (slot + 1) & mask
        }
    }
}

@inline(__always)
private func binaryPlistReadInt(_ pointer: UnsafePointer<UInt8>, _ size: Int) -> Int {
    var value = 0
    for index in 0 ..< size {
        value = (value << 8) | Int(pointer[index])
    }
    return value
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
    guard marker >> 4 == 0x1 else {
        return nil
    }
    let size = 1 << Int(marker & 0x0F)
    guard size <= 8, offset + 2 + size <= limit else {
        return nil
    }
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
