import DocumentRecords
import Foundation
import TelegramRust

public final class PortableSubjectReader: DocumentSubjectReader {
    private let id: UInt64
    private let width: Int
    private let height: Int
    private let lock = NSLock()
    private var isStopped = false
    private var hasSubjects = false

    public init?(_ data: Data, width: Int, height: Int, bytesPerRow: Int, isBGRA: Bool, point: CGPoint?) {
        guard DocumentLimits.validPixels(width: width, height: height, bytesPerRow: bytesPerRow), data.count >= bytesPerRow * height else { return nil }
        let validPoint = point.flatMap { (0 ... 1).contains($0.x) && (0 ... 1).contains($0.y) ? $0 : nil }
        let flags: UInt64 = (isBGRA ? 1 : 0) | (validPoint != nil ? 2 : 0)
        var input = [UInt8]()
        input.reserveCapacity(48 + data.count)
        for word in [UInt64(width), UInt64(height), UInt64(bytesPerRow), flags, Double(validPoint?.x ?? 0).bitPattern, Double(validPoint?.y ?? 0).bitPattern] {
            for shift in 0 ..< 8 { input.append(UInt8(truncatingIfNeeded: word >> (shift * 8))) }
        }
        input.append(contentsOf: data)
        guard let id = telegram_subject_cutout_open(0, input, input.count).object else { return nil }
        (self.id, self.width, self.height) = (id, width, height)
    }

    deinit {
        _ = loom_bridge_free(id)
    }

    public func cancel() {
        lock.withLock { isStopped = true }
        let none: [UInt8] = []
        var empty: [UInt8] = []
        _ = telegram_subject_cutout_cancel(id, none, 0, &empty, 0)
    }

    private func isCancelled() -> Bool { lock.withLock { isStopped } }

    public func read() throws -> Mask? {
        if isCancelled() { throw CocoaError(.userCancelled) }
        let none: [UInt8] = []
        guard let bytes = telegram_subject_cutout_read(id, none, 0).bytes, let status = bytes.first else { return nil }
        if status == 2 { throw CocoaError(.userCancelled) }
        guard status == 1, bytes.count >= 9 else { return nil }
        func u32(_ offset: Int) -> Int {
            Int(UInt32(bytes[offset]) | (UInt32(bytes[offset + 1]) << 8) | (UInt32(bytes[offset + 2]) << 16) | (UInt32(bytes[offset + 3]) << 24))
        }
        let gridWidth = u32(1), gridHeight = u32(5), count = gridWidth * gridHeight
        guard bytes.count == 9 + count * 4 else { return nil }
        var labels = [Int](repeating: 0, count: count)
        var instances = IndexSet()
        for index in 0 ..< count {
            let value = u32(9 + index * 4)
            labels[index] = value
            if value > 0 { instances.insert(value) }
        }
        guard !instances.isEmpty else { return nil }
        hasSubjects = true
        return (instances, gridWidth, gridHeight, { labels[$1 * gridWidth + $0] })
    }

    public func pixels(of instances: IndexSet) throws -> Pixels? {
        guard hasSubjects else { return nil }
        if isCancelled() { throw CocoaError(.userCancelled) }
        var wanted: [UInt8] = []
        wanted.reserveCapacity(instances.count * 4)
        for value in instances {
            let word = UInt32(truncatingIfNeeded: value)
            for shift in 0 ..< 4 { wanted.append(UInt8(truncatingIfNeeded: word >> (shift * 8))) }
        }
        return (width, height, width * 4, { [self] in
            telegram_subject_cutout_cut(id, wanted, wanted.count).bytes.map { Data($0) }
        })
    }
}
