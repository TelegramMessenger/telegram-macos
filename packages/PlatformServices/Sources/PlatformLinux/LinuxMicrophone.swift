import Foundation
import PlatformServices

public protocol LinuxMicrophoneBus: AnyObject {
    var sampleRate: Int { get }
    func record(device: UInt32?, _ handler: @escaping (PlatformMicrophoneEvent) -> Void) throws -> PlatformObservation
}

public extension LinuxMicrophoneBus {
    var sampleRate: Int { 48_000 }
}

final class LinuxMicrophone: PlatformMicrophone {
    let sampleRate: Int
    private let queue: DispatchQueue
    private let lock = NSLock()
    private var handler: ((PlatformMicrophoneEvent) -> Void)?
    private var recording: PlatformObservation?

    init(bus: LinuxMicrophoneBus, device: UInt32?, queue: DispatchQueue, handler: @escaping (PlatformMicrophoneEvent) -> Void) throws {
        (self.queue, self.handler, self.sampleRate) = (queue, handler, bus.sampleRate)
        let recording = try bus.record(device: device) { [weak self] event in
            queue.async { [weak self] in self?.deliver(event) }
        }
        let lost = lock.withLock {
            guard self.handler != nil else { return true }
            self.recording = recording
            return false
        }
        if lost { recording.cancel() }
    }

    deinit { stop() }

    func stop() {
        let stopped = lock.withLock {
            defer { (recording, handler) = (nil, nil) }
            return (recording: recording, handler: handler)
        }
        withExtendedLifetime(stopped.handler) { stopped.recording?.cancel() }
    }

    private func deliver(_ event: PlatformMicrophoneEvent) {
        let handler = lock.withLock { self.handler }
        if event == .lost { stop() }
        handler?(event)
    }
}
