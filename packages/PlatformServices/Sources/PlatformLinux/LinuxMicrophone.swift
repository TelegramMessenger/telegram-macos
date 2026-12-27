import Foundation
import PlatformServices

/// A microphone of the sound server (PipeWire or PulseAudio): the name it opens by and the name people see.
public struct LinuxSoundSource: Equatable {
    public let name: String
    public let title: String

    public init(name: String, title: String) { (self.name, self.title) = (name, title) }
}

public protocol LinuxMicrophoneBus: AnyObject {
    var sampleRate: Int { get }
    /// The microphones of the sound server that have no sound card, such as a Bluetooth headset, its default first, or nil when there is no server.
    var sources: [LinuxSoundSource]? { get }
    func record(device: UInt32?, _ handler: @escaping (PlatformMicrophoneEvent) -> Void) throws -> PlatformObservation
    func record(source: String, _ handler: @escaping (PlatformMicrophoneEvent) -> Void) throws -> PlatformObservation
}

public extension LinuxMicrophoneBus {
    var sampleRate: Int { 48_000 }
    var sources: [LinuxSoundSource]? { nil }

    func record(source: String, _ handler: @escaping (PlatformMicrophoneEvent) -> Void) throws -> PlatformObservation {
        throw PlatformMicrophoneError.unavailable
    }
}

final class LinuxMicrophone: PlatformMicrophone {
    let sampleRate = 48000
    private let queue: DispatchQueue
    private let lock = NSLock()
    private var handler: ((PlatformMicrophoneEvent) -> Void)?
    private var recording: PlatformObservation?

    init(bus: LinuxMicrophoneBus, device: UInt32?, source: String? = nil, queue: DispatchQueue, handler: @escaping (PlatformMicrophoneEvent) -> Void) throws {
        (self.queue, self.handler) = (queue, handler)
        let heard: (PlatformMicrophoneEvent) -> Void = { [weak self] event in
            queue.async { [weak self] in self?.deliver(event) }
        }
        let recording = try source.map { try bus.record(source: $0, heard) } ?? bus.record(device: device, heard)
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
