@_exported import BoundedMemoryNative
import Foundation
import IOSurface

public struct BoardWord: Equatable {
    public let surface: IOSurface
    public let offset: Int

    public init?(_ surface: IOSurface, offset: Int) {
        guard offset >= 0, BMWordValid(surface as IOSurfaceRef, offset) else { return nil }
        self.surface = surface
        self.offset = offset
    }

    public var value: UInt32 {
        get { BMWordLoad(surface as IOSurfaceRef, offset) }
        nonmutating set { _ = BMWordStore(surface as IOSurfaceRef, offset, newValue) }
    }

    public func withCrashMarker<T>(_ body: () throws -> T) rethrows -> T {
        let previous = BMCrashEnter(surface as IOSurfaceRef, offset)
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
        fileprivate let marker: UInt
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
        BMCrashSetUnattributed(word.surface as IOSurfaceRef, word.offset)
    }

    public static var installed: Bool {
        BMCrashInstalled()
    }
}

public enum SurfaceBytes {
    public static func contains(_ surface: IOSurface, offset: Int, count: Int) -> Bool {
        offset >= 0 && count >= 0 && BMSurfaceRangeValid(surface as IOSurfaceRef, offset, count)
    }

    @discardableResult
    public static func zero(_ surface: IOSurface, offset: Int = 0, count: Int? = nil) -> Bool {
        guard offset >= 0 else { return false }
        let count = count ?? surface.allocationSize - offset
        return count >= 0 && BMSurfaceZero(surface as IOSurfaceRef, offset, count)
    }

    @discardableResult
    public static func write(_ data: Data, range: Range<Int>? = nil, to surface: IOSurface, at offset: Int) -> Bool {
        let range = range ?? 0 ..< data.count
        guard offset >= 0, range.lowerBound >= 0 else { return false }
        return BMSurfaceWrite(surface as IOSurfaceRef, offset, data as CFData, range.lowerBound, range.count)
    }

    @discardableResult
    public static func writeRows(_ data: Data, from sourceOffset: Int, sourceRow: Int, rowBytes: Int, rows: Int, to surface: IOSurface, at offset: Int, targetRow: Int) -> Bool {
        guard sourceOffset >= 0, sourceRow >= 0, rowBytes >= 0, rows >= 0, offset >= 0, targetRow >= 0 else { return false }
        return BMSurfaceWriteRows(surface as IOSurfaceRef, offset, targetRow, data as CFData, sourceOffset, sourceRow, rowBytes, rows)
    }

    public static func copy(_ surface: IOSurface, offset: Int, count: Int) -> Data? {
        guard offset >= 0, count >= 0 else { return nil }
        guard count > 0 else { return contains(surface, offset: offset, count: 0) ? Data() : nil }
        return BMSurfaceCopyBytes(surface as IOSurfaceRef, offset, count) as Data?
    }

    public static func dataProvider(_ surface: IOSurface, offset: Int = 0, count: Int, useCount: Bool = false) -> CGDataProvider? {
        guard offset >= 0, count > 0 else { return nil }
        return BMSurfaceCreateDataProvider(surface as IOSurfaceRef, offset, count, useCount)
    }

    public static func context(_ surface: IOSurface, offset: Int = 0, width: Int, height: Int, bitsPerComponent: Int = 8, bytesPerRow: Int, space: CGColorSpace, bitmapInfo: UInt32) -> CGContext? {
        guard offset >= 0, width > 0, height > 0, bitsPerComponent > 0, bytesPerRow > 0 else { return nil }
        return BMSurfaceCreateBitmapContext(surface as IOSurfaceRef, offset, width, height, bitsPerComponent, bytesPerRow, space, bitmapInfo)
    }

    public static func pixelBuffer(_ surface: IOSurface, attributes: [String: Any]? = nil) -> CVPixelBuffer? {
        BMPixelBufferCreateWithSurface(surface as IOSurfaceRef, attributes as CFDictionary?)
    }
}

public enum HeapBytes {
    public static func render(prefix: Data? = nil, width: Int, height: Int, bitsPerComponent: Int = 8, bytesPerRow: Int, space: CGColorSpace, bitmapInfo: UInt32, limit: Int, draw: (CGContext) -> Bool) -> Data? {
        guard width > 0, height > 0, bitsPerComponent > 0, bytesPerRow > 0, limit > 0 else { return nil }
        return BMBytesRender(prefix as CFData?, width, height, bitsPerComponent, bytesPerRow, space, bitmapInfo, limit, draw) as Data?
    }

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

    public static func sha256(_ data: Data) -> Data? {
        BMBytesCreateSHA256(data as CFData, 0, data.count) as Data?
    }

    public static func sha256(_ data: CFData, range: Range<Int>) -> Data? {
        guard range.lowerBound >= 0 else { return nil }
        return BMBytesCreateSHA256(data, range.lowerBound, range.count) as Data?
    }
}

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
