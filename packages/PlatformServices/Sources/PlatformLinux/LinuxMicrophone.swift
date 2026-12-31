import PlatformServices

public protocol LinuxMicrophoneBus: AnyObject {
    var sampleRate: Int { get }
    func record(device: UInt32?, _ handler: @escaping (PlatformMicrophoneEvent) -> Void) throws -> PlatformObservation
}

public extension LinuxMicrophoneBus {
    var sampleRate: Int { 48_000 }
}
