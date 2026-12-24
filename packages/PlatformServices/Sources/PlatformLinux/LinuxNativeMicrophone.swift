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

    public init(open: @escaping (UInt32, Int32, @escaping Changed) -> Int32, take: @escaping (UInt32, inout [UInt8]) -> Int, close: @escaping (UInt32) -> Void) {
        (self.open, self.take, self.close) = (open, take, close)
    }

    public func record(device: UInt32?, _ handler: @escaping (PlatformMicrophoneEvent) -> Void) throws -> PlatformObservation {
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
        switch open(id, device.map(Int32.init) ?? -1, { id in LinuxNativeMicrophone.lock.withLock { LinuxNativeMicrophone.readers[id] }?() }) {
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
