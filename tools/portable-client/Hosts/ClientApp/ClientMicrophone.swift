#if os(Windows)
import ClientNative
import Foundation
import PlatformWindows

final class ClientMicrophone: WindowsMicrophoneHost {
    private static let lock = NSLock()
    private static var lastID: UInt32 = 0
    private static var waiting: [UInt32: () -> Void] = [:]

    private final class Source: WindowsMicrophoneSource {
        let sampleRate: Int
        private let id: UInt32
        private var samples = [Int16](repeating: 0, count: 4_800)
        private var pending: WindowsMicrophoneReply?

        init(_ id: UInt32, sampleRate: Int) { (self.id, self.sampleRate) = (id, sampleRate) }

        func read() -> WindowsMicrophoneReply {
            if let reply = pending {
                pending = nil
                return reply
            }
            let recorded = client_microphone_copy(id, &samples, samples.count)
            if recorded.end != 0 { return .ended(WindowsMicrophoneEnd(rawValue: recorded.end) ?? .lost) }
            let sound = recorded.count == 0 ? nil : WindowsMicrophoneReply.sound(samples.prefix(Int(recorded.count)).flatMap { [UInt8(truncatingIfNeeded: $0), UInt8(truncatingIfNeeded: $0 >> 8)] })
            guard recorded.moved else { return sound ?? .nothing }
            pending = sound
            return .routeChanged
        }

        func close() {
            client_microphone_close(id)
            ClientMicrophone.forget(id)
        }
    }

    private static func forget(_ id: UInt32) { _ = lock.withLock { waiting.removeValue(forKey: id) } }

    func open(endpoint: String?, ready: @escaping () -> Void) -> Result<WindowsMicrophoneSource, WindowsMicrophoneFailure> {
        let id: UInt32 = Self.lock.withLock {
            repeat { Self.lastID &+= 1 } while Self.waiting[Self.lastID] != nil
            Self.waiting[Self.lastID] = ready
            return Self.lastID
        }
        let opened = client_microphone_open(id, endpoint ?? "") { id in ClientMicrophone.lock.withLock { ClientMicrophone.waiting[id] }?() }
        guard opened.end == 0 else {
            Self.forget(id)
            return .failure(WindowsMicrophoneFailure(WindowsMicrophoneEnd(rawValue: opened.end) ?? .unavailable))
        }
        return .success(Source(id, sampleRate: Int(opened.rate)))
    }
}
#elseif os(Linux)
import ClientNative
import Foundation
import PlatformLinux
import PlatformServices

final class ClientMicrophone: LinuxMicrophoneBus {
    private static let lock = NSLock()
    private static var last: UInt32 = 0
    private static var handlers: [UInt32: (PlatformMicrophoneEvent) -> Void] = [:]

    func record(device: UInt32?, _ handler: @escaping (PlatformMicrophoneEvent) -> Void) throws -> PlatformObservation {
        let id: UInt32 = Self.lock.withLock {
            Self.last += 1
            Self.handlers[Self.last] = handler
            return Self.last
        }
        let recording = PlatformBlockObservation {
            client_microphone_close(id)
            ClientMicrophone.lock.withLock { ClientMicrophone.handlers[id] = nil }
        }
        switch client_microphone_open(id, device.map(Int32.init) ?? -1, { ClientMicrophone.changed($0) }) {
        case 0: return recording
        case 1: throw PlatformMicrophoneError.denied
        default: throw PlatformMicrophoneError.unavailable
        }
    }

    private static func changed(_ id: UInt32) {
        guard let handler = lock.withLock({ handlers[id] }) else { return }
        var samples = [UInt8](repeating: 0, count: 9600), count = 0
        repeat {
            count = client_microphone_take(id, &samples, samples.count)
            if count != 0 { handler(count < 0 ? .lost : .sound(Array(samples.prefix(count)))) }
        } while count > 0
    }
}
#endif
