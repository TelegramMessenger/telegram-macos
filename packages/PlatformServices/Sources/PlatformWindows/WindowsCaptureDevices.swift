import Dispatch
import Foundation
import PlatformServices

public enum WindowsAudioFlow: UInt32, Sendable {
    case render = 0, capture = 1
}

public struct WindowsAudioEndpoint: Equatable, Sendable {
    public static let active: UInt32 = 1

    public let id: String
    public let name: String
    public let state: UInt32

    public init(id: String, name: String, state: UInt32) {
        self.id = id
        self.name = name
        self.state = state
    }
}

public struct WindowsCamera: Equatable, Sendable {
    public let link: String
    public let name: String

    public init(link: String, name: String) {
        self.link = link
        self.name = name
    }

    var id: String { link.components(separatedBy: "#{")[0].lowercased() }
}

public protocol WindowsCaptureSource: AnyObject {
    func audioEndpoints(_ flow: WindowsAudioFlow) -> [WindowsAudioEndpoint]
    func communicationsEndpoint(_ flow: WindowsAudioFlow) -> String?
    func endpointsForCalls(_ flow: WindowsAudioFlow) -> (endpoints: [WindowsAudioEndpoint], preferredID: String?)
    func cameras() -> [WindowsCamera]
    func observeDeviceChanges(_ handler: @escaping () -> Void) -> PlatformObservation
    func sampleRate(of outputID: String) -> UInt32?
}

public extension WindowsCaptureSource {
    func sampleRate(of outputID: String) -> UInt32? { nil }

    func endpointsForCalls(_ flow: WindowsAudioFlow) -> (endpoints: [WindowsAudioEndpoint], preferredID: String?) {
        let endpoints = audioEndpoints(flow)
        return (endpoints, endpoints.contains { $0.state == WindowsAudioEndpoint.active } ? communicationsEndpoint(flow) : nil)
    }
}

private struct WindowsDevices: Equatable {
    let cameras, microphones, outputs: [DesktopCaptureDevice]
    let microphone, output: String?
}

public final class WindowsCaptureDevices: PlatformCaptureDevices {
    private let source: WindowsCaptureSource
    private let microphone: WindowsMicrophoneHost?

    public init(source: WindowsCaptureSource, microphone: WindowsMicrophoneHost? = nil) { (self.source, self.microphone) = (source, microphone) }

    public convenience init(interval: TimeInterval = 3, microphone: WindowsMicrophoneHost? = nil) {
        self.init(source: WindowsRegistryCaptureSource(interval: interval), microphone: microphone)
    }

    public func cameras(includingMuxed: Bool) -> [PlatformCaptureInput] { listedCameras.map { DesktopCaptureInput($0, capturesVideo: true) } }
    public var microphones: [PlatformCaptureInput] { endpoints(.capture).map { DesktopCaptureInput($0, capturesVideo: false) } }
    public var defaultCamera: PlatformCaptureInput? { cameras(includingMuxed: false).first }
    public var defaultMicrophone: PlatformCaptureInput? { selection(.capture).chosen.map { DesktopCaptureInput($0, capturesVideo: false) } }
    public var audioOutputs: [PlatformAudioOutput] {
        endpoints(.render).map { PlatformAudioOutput(id: Self.number($0.id), uniqueID: $0.id, localizedName: $0.name) }
    }
    public var defaultAudioOutputID: String { selection(.render).chosen?.id ?? "" }

    public func startMicrophone(uniqueID: String?, on queue: DispatchQueue, _ handler: @escaping (PlatformMicrophoneEvent) -> Void) throws -> PlatformMicrophone {
        guard let microphone else { throw PlatformMicrophoneError.unavailable }
        return try WindowsMicrophone.start(microphone, uniqueID: uniqueID, on: queue, handler)
    }

    public func observeChanges(on queue: DispatchQueue, _ handler: @escaping () -> Void) -> PlatformObservation {
        let reader = DispatchQueue(label: "windows-capture-devices", qos: .utility)
        return PlatformWatch.observeChanges(on: queue, read: { [self] reply in reader.async { reply(self.devices) } },
                                            follow: source.observeDeviceChanges, handler)
    }

    public func observeSampleRates(of outputs: [PlatformAudioOutput], _ handler: @escaping () -> Void) -> PlatformObservation {
        let ids = Array(Set(outputs.map(\.uniqueID))).sorted()
        guard !ids.isEmpty else { return PlatformBlockObservation {} }
        let reader = DispatchQueue(label: "windows-capture-sample-rates-reader", qos: .utility)
        return PlatformWatch.observeChanges(on: DispatchQueue(label: "windows-capture-sample-rates", qos: .utility),
                                            read: { [self] reply in reader.async { reply(self.sampleRates(for: ids)) } },
                                            follow: source.observeDeviceChanges, handler)
    }

    private func sampleRates(for ids: [String]) -> [String: UInt32] {
        var rates: [String: UInt32] = [:]
        for id in ids {
            if let rate = source.sampleRate(of: id) { rates[id] = rate }
        }
        return rates
    }
    public func cameraPreview(uniqueID: String, mirrored: Bool?, fills: Bool) -> PlatformCameraPreview? { nil }
    public func afterCameraPreviewChanges(_ action: @escaping () -> Void) { DispatchQueue.main.async(execute: action) }

    private var devices: WindowsDevices {
        let inputs = selection(.capture), outputs = selection(.render)
        return WindowsDevices(cameras: listedCameras, microphones: inputs.devices, outputs: outputs.devices,
                              microphone: inputs.chosen?.id, output: outputs.chosen?.id)
    }

    func cameraLink(uniqueID: String) -> String? {
        guard !uniqueID.isEmpty, let link = source.cameras().first(where: { $0.id == uniqueID })?.link,
              !link.utf8.contains(0) else { return nil }
        return link
    }

    private var listedCameras: [DesktopCaptureDevice] { distinct(source.cameras().map { DesktopCaptureDevice(id: $0.id, name: $0.name) }) }

    private func endpoints(_ flow: WindowsAudioFlow) -> [DesktopCaptureDevice] {
        active(source.audioEndpoints(flow))
    }

    private func active(_ endpoints: [WindowsAudioEndpoint]) -> [DesktopCaptureDevice] {
        distinct(endpoints.filter { $0.state == WindowsAudioEndpoint.active }.map { DesktopCaptureDevice(id: $0.id, name: $0.name) })
    }

    private func distinct(_ devices: [DesktopCaptureDevice]) -> [DesktopCaptureDevice] {
        var known: Set<String> = []
        return devices.filter { !$0.id.isEmpty && known.insert($0.id).inserted }.map { DesktopCaptureDevice(id: $0.id, name: $0.name.isEmpty ? $0.id : $0.name) }
    }

    private func selection(_ flow: WindowsAudioFlow) -> (devices: [DesktopCaptureDevice], chosen: DesktopCaptureDevice?) {
        let listed = source.endpointsForCalls(flow), devices = active(listed.endpoints)
        return (devices, devices.first { $0.id == listed.preferredID } ?? devices.first)
    }

    private static func number(_ id: String) -> UInt32 { id.utf8.reduce(2_166_136_261) { ($0 ^ UInt32($1)) &* 16_777_619 } }
}
