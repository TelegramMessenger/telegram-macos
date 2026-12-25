import Foundation

struct PCMRingBuffer {
    private(set) var storage: [UInt8]
    private var head = 0
    private(set) var availableBytes = 0

    init(size: Int) {
        storage = [UInt8](repeating: 0, count: size)
    }

    var size: Int { storage.count }

    mutating func enqueue(_ data: Data, count: Int) {
        let count = min(count, data.count, size - availableBytes)
        guard count > 0 else { return }
        let tail = (head + availableBytes) % size
        let first = min(count, size - tail)
        let start = data.startIndex
        storage.replaceSubrange(tail ..< tail + first, with: data[start ..< start + first])
        if first < count {
            storage.replaceSubrange(0 ..< count - first, with: data[start + first ..< start + count])
        }
        availableBytes += count
    }

    mutating func dequeue(into bytes: inout [UInt8], count: Int) -> Int {
        let count = min(count, bytes.count, availableBytes)
        guard count > 0 else { return 0 }
        let first = min(count, size - head)
        bytes.replaceSubrange(0 ..< first, with: storage[head ..< head + first])
        if first < count {
            bytes.replaceSubrange(first ..< count, with: storage[0 ..< count - first])
        }
        head = (head + count) % size
        availableBytes -= count
        return count
    }

    mutating func drop(_ count: Int) {
        let count = min(count, availableBytes)
        guard count > 0 else { return }
        head = (head + count) % size
        availableBytes -= count
    }

    var unread: (head: Int, count: Int) { (head, availableBytes) }

    static func copy(_ storage: [UInt8], head: Int, count: Int) -> Data {
        let first = min(count, storage.count - head)
        var data = Data(storage[head ..< head + first])
        data.append(contentsOf: storage[0 ..< count - first])
        return data
    }

    mutating func clear() {
        head = 0
        availableBytes = 0
    }
}
