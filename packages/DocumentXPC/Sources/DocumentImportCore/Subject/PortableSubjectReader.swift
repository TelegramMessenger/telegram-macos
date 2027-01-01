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
        for word in [UInt64(width), UInt64(height), UInt64(bytesPerRow), flags, Double(validPoint?.x ?? 0).bitPattern, Double(validPoint?.y ?? 0).bitPattern] { input.append(littleEndian: word) }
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
        var reader = TelegramRustReader(bytes)
        reader.offset = 1
        guard status == 1, let gridWidth = reader.count(), let gridHeight = reader.count(),
              gridHeight == 0 || gridWidth <= bytes.count / gridHeight else { return nil }
        let count = gridWidth * gridHeight
        guard bytes.count == 9 + count * 4 else { return nil }
        var labels = [Int](repeating: 0, count: count)
        var instances = IndexSet()
        for index in 0 ..< count {
            guard let value = reader.count() else { return nil }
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
        for value in instances { wanted.append(littleEndian: UInt32(truncatingIfNeeded: value)) }
        return (width, height, width * 4, { [self] in
            telegram_subject_cutout_cut(id, wanted, wanted.count).bytes.map { Data($0) }
        })
    }
}
