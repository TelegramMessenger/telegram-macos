import Foundation

public struct ByteOperations<Buffer> {
    @usableFromInline let capacity: (Buffer) -> Int
    @usableFromInline let zero: (Buffer, Int, Int) -> Bool
    @usableFromInline let write: (Buffer, Int, Data, Int, Int) -> Bool
    @usableFromInline let writeRows: (Buffer, Int, Int, Data, Int, Int, Int, Int) -> Bool
    @usableFromInline let copy: (Buffer, Int, Int) -> Data?
}

public protocol ByteStorage {
    associatedtype Buffer
    static var operations: ByteOperations<Buffer> { get }
}

public extension ByteStorage {
    @inlinable static func contains(_ buffer: Buffer, offset: Int, count: Int) -> Bool {
        offset >= 0 && count >= 0 && count <= operations.capacity(buffer) - offset
    }

    @discardableResult
    @inlinable static func zero(_ buffer: Buffer, offset: Int = 0, count: Int? = nil) -> Bool {
        guard offset >= 0 else { return false }
        let remaining = operations.capacity(buffer) - offset
        let count = count ?? remaining
        return count >= 0 && count <= remaining && operations.zero(buffer, offset, count)
    }

    @discardableResult
    @inlinable static func write(_ data: Data, range: Range<Int>? = nil, to buffer: Buffer, at offset: Int) -> Bool {
        let range = range ?? 0 ..< data.count
        guard range.lowerBound >= 0, range.upperBound <= data.count,
              contains(buffer, offset: offset, count: range.count) else { return false }
        return operations.write(buffer, offset, data, range.lowerBound, range.count)
    }

    @discardableResult
    @inlinable static func writeRows(_ data: Data, from sourceOffset: Int, sourceRow: Int, rowBytes: Int, rows: Int, to buffer: Buffer, at offset: Int, targetRow: Int) -> Bool {
        guard sourceOffset >= 0, offset >= 0, rowBytes > 0, rows > 0, sourceRow >= rowBytes, targetRow >= rowBytes,
              rowBytes <= data.count - sourceOffset, rows - 1 <= (data.count - sourceOffset - rowBytes) / sourceRow,
              rows <= (operations.capacity(buffer) - offset) / targetRow else { return false }
        return operations.writeRows(buffer, offset, targetRow, data, sourceOffset, sourceRow, rowBytes, rows)
    }

    @inlinable static func copy(_ buffer: Buffer, offset: Int, count: Int) -> Data? {
        guard contains(buffer, offset: offset, count: count) else { return nil }
        return count == 0 ? Data() : operations.copy(buffer, offset, count)
    }
}

public final class DataBytes: ByteStorage {
    public private(set) var data: Data

    public init(_ data: Data) { self.data = data }

    public static let operations = ByteOperations<DataBytes>(
        capacity: { $0.data.count },
        zero: { buffer, offset, count in
            guard count > 0 else { return true }
            let start = buffer.data.startIndex + offset
            buffer.data.resetBytes(in: start ..< start + count)
            return true
        },
        write: { buffer, offset, data, sourceOffset, count in
            guard count > 0 else { return true }
            let start = data.startIndex + sourceOffset, target = buffer.data.startIndex + offset
            buffer.data.replaceSubrange(target ..< target + count, with: data[start ..< start + count])
            return true
        },
        writeRows: { buffer, offset, targetRow, data, sourceOffset, sourceRow, rowBytes, rows in
            for index in 0 ..< rows {
                let start = data.startIndex + sourceOffset + index * sourceRow
                let target = buffer.data.startIndex + offset + index * targetRow
                buffer.data.replaceSubrange(target ..< target + rowBytes, with: data[start ..< start + rowBytes])
                if targetRow > rowBytes { buffer.data.resetBytes(in: target + rowBytes ..< target + targetRow) }
            }
            return true
        },
        copy: { buffer, offset, count in
            let start = buffer.data.startIndex + offset
            return buffer.data.subdata(in: start ..< start + count)
        })
}

#if BOUNDED_MEMORY_NATIVE
@_exported import BoundedMemoryNative

public enum SurfaceBytes: ByteStorage {
    public static let operations = ByteOperations(
        capacity: BMSurfaceCapacity,
        zero: { BMSurfaceZero($0, $1, $2) },
        write: { BMSurfaceWrite($0, $1, $2 as CFData, $3, $4) },
        writeRows: { surface, offset, targetRow, data, sourceOffset, sourceRow, rowBytes, rows in
            BMSurfaceWriteRows(surface, offset, targetRow, data as CFData, sourceOffset, sourceRow, rowBytes, rows)
        },
        copy: { BMSurfaceCopyBytes($0, $1, $2) as Data? })

    public static func dataProvider(_ surface: Buffer, offset: Int = 0, count: Int, useCount: Bool = false) -> CGDataProvider? {
        guard offset >= 0, count > 0 else { return nil }
        return BMSurfaceCreateDataProvider(surface, offset, count, useCount)
    }

    public static func pixelBuffer(_ surface: Buffer, attributes: [String: Any]? = nil) -> CVPixelBuffer? {
        BMPixelBufferCreateWithSurface(surface, attributes as CFDictionary?)
    }
}

public struct BoardWord: Equatable {
    public let surface: SurfaceBytes.Buffer
    public let offset: Int

    public init?(_ surface: SurfaceBytes.Buffer, offset: Int) {
        guard offset >= 0, BMWordValid(surface, offset) else { return nil }
        self.surface = surface
        self.offset = offset
    }

    public var value: UInt32 {
        get { BMWordLoad(surface, offset) }
        nonmutating set { _ = BMWordStore(surface, offset, newValue) }
    }

    public func withCrashMarker<T>(_ body: () throws -> T) rethrows -> T {
        let previous = BMCrashEnter(surface, offset)
        defer {
            BMCrashLeave(previous)
            withExtendedLifetime(surface) {}
        }
        return try body()
    }

    public static func withoutCrashMarker<T>(_ body: () throws -> T) rethrows -> T {
        let previous = BMCrashEnter(nil, 0)
        defer { BMCrashLeave(previous) }
        return try body()
    }
}

public enum BoardCrashMarker {
    public struct Owner {
        @usableFromInline let marker: UInt
    }

    public static var current: Owner { Owner(marker: BMCrashCurrent()) }

    public static func adopt(_ owner: Owner) { _ = BMCrashContinue(owner.marker) }

    @discardableResult
    public static func install(culprit: UInt32) -> Bool {
        BMCrashInstall(culprit)
    }

    public static func carrying(_ body: @escaping () -> Void) -> () -> Void {
        let marker = BMCrashCurrent()
        return {
            let previous = BMCrashContinue(marker)
            defer { BMCrashLeave(previous) }
            body()
        }
    }

    @discardableResult
    public static func markUnattributed(in word: BoardWord) -> Bool {
        BMCrashSetUnattributed(word.surface, word.offset)
    }

    public static var installed: Bool {
        BMCrashInstalled()
    }
}

public enum HeapBytes {
    public static func rows(of source: CFData, from sourceOffset: Int = 0, sourceRow: Int, rowBytes: Int, rows: Int, targetRow: Int? = nil, prefix: Data? = nil) -> Data? {
        guard sourceOffset >= 0, sourceRow > 0, rowBytes > 0, rows > 0 else { return nil }
        let targetRow = targetRow ?? rowBytes
        guard targetRow > 0 else { return nil }
        return BMBytesCreateRows(prefix as CFData?, source, sourceOffset, sourceRow, rowBytes, rows, targetRow) as Data?
    }

    public static func read(descriptor: Int32, count: Int, positional: Bool) -> Data? {
        guard descriptor >= 0, count > 0 else { return nil }
        return BMBytesCreateFromFile(descriptor, count, positional) as Data?
    }

    public static func dataProvider(_ data: Data, offset: Int, count: Int) -> CGDataProvider? {
        guard offset >= 0, count > 0 else { return nil }
        return BMBytesCreateDataProvider(data as CFData, offset, count)
    }

    public static func dataProvider(_ data: NSData, offset: Int, count: Int) -> CGDataProvider? {
        guard offset >= 0, count > 0 else { return nil }
        return BMBytesCreateDataProvider(data as CFData, offset, count)
    }
}
#endif

public final class CallbackContexts<Value: AnyObject> {
    private let lock = NSLock()
    private var next: UInt = 0
    private var values: [UInt: Value] = [:]

    public init() {}

    public func register(_ value: Value) -> UInt {
        lock.lock()
        defer { lock.unlock() }
        next += 1
        values[next] = value
        return next
    }

    @discardableResult
    public func remove(_ token: UInt) -> Value? {
        lock.lock()
        defer { lock.unlock() }
        return values.removeValue(forKey: token)
    }

    public func value(_ token: UInt) -> Value? {
        lock.lock()
        defer { lock.unlock() }
        return values[token]
    }

    public func with<T>(_ value: Value, _ body: (UInt) throws -> T) rethrows -> T {
        let token = register(value)
        defer { remove(token) }
        return try body(token)
    }
}
