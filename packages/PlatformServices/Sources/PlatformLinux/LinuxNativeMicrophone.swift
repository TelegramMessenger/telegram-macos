import Foundation
import PlatformServices

public final class LinuxNativeMicrophone: LinuxMicrophoneBus {
    public typealias Changed = @convention(c) (UInt32) -> Void

    private static let lock = NSLock()
    private static var last: UInt32 = 0
    private static var readers: [UInt32: () -> Void] = [:]
    private let open: (UInt32, Int32, @escaping Changed) -> Int32
    private let take: (UInt32, inout [UInt8]) -> Int
    private let close: (UInt32) -> Void
    private let list: ((inout [UInt8]) -> Int)?
    private let openNamed: ((UInt32, String, @escaping Changed) -> Int32)?

    public init(open: @escaping (UInt32, Int32, @escaping Changed) -> Int32, take: @escaping (UInt32, inout [UInt8]) -> Int, close: @escaping (UInt32) -> Void,
                list: ((inout [UInt8]) -> Int)? = nil, openNamed: ((UInt32, String, @escaping Changed) -> Int32)? = nil) {
        (self.open, self.take, self.close, self.list, self.openNamed) = (open, take, close, list, openNamed)
    }

    public var sources: [LinuxSoundSource]? {
        guard let list else { return nil }
        var bytes = [UInt8](repeating: 0, count: 16_384)
        var count = list(&bytes)
        if count > bytes.count {
            bytes = [UInt8](repeating: 0, count: count)
            count = list(&bytes)
        }
        guard count >= 0, count <= bytes.count else { return nil }
        return String(decoding: bytes.prefix(count), as: UTF8.self).split(separator: "\n").compactMap { line in
            let fields = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            return fields.count == 2 && !fields[0].isEmpty ? LinuxSoundSource(name: String(fields[0]), title: String(fields[1])) : nil
        }
    }

    public func record(device: UInt32?, _ handler: @escaping (PlatformMicrophoneEvent) -> Void) throws -> PlatformObservation {
        try start(handler) { [open] in open($0, device.map(Int32.init) ?? -1, $1) }
    }

    public func record(source: String, _ handler: @escaping (PlatformMicrophoneEvent) -> Void) throws -> PlatformObservation {
        guard let openNamed else { throw PlatformMicrophoneError.unavailable }
        return try start(handler) { openNamed($0, source, $1) }
    }

    private func start(_ handler: @escaping (PlatformMicrophoneEvent) -> Void, _ opening: (UInt32, @escaping Changed) -> Int32) throws -> PlatformObservation {
        let id: UInt32 = Self.lock.withLock { [take] in
            Self.last += 1
            let id = Self.last
            Self.readers[id] = { Self.read(id, take, handler) }
            return id
        }
        let recording = PlatformBlockObservation { [close] in
            close(id)
            Self.lock.withLock { Self.readers[id] = nil }
        }
        switch opening(id, { id in LinuxNativeMicrophone.lock.withLock { LinuxNativeMicrophone.readers[id] }?() }) {
        case 0: return recording
        case 1: throw PlatformMicrophoneError.denied
        default: throw PlatformMicrophoneError.unavailable
        }
    }

    private static func read(_ id: UInt32, _ take: (UInt32, inout [UInt8]) -> Int, _ handler: (PlatformMicrophoneEvent) -> Void) {
        var samples = [UInt8](repeating: 0, count: 9600), count = 0
        repeat {
            count = take(id, &samples)
            if count != 0 { handler(count < 0 ? .lost : .sound(Array(samples.prefix(count)))) }
        } while count > 0
    }
}
