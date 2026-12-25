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

private struct WindowsDevice: Equatable {
    let id: String
    let name: String
}

private struct WindowsDevices: Equatable {
    let cameras, microphones, outputs: [WindowsDevice]
    let microphone, output: String?
}

private final class WindowsCaptureInput: PlatformCaptureInput {
    let uniqueID: String
    let localizedName: String
    let isConnected = true
    let isSuspended = false
    let capturesVideo: Bool
    let capturesMuxedMedia = false

    init(_ device: WindowsDevice, capturesVideo: Bool) {
        (uniqueID, localizedName, self.capturesVideo) = (device.id, device.name, capturesVideo)
    }
}

public final class WindowsCaptureDevices: PlatformCaptureDevices {
    private let source: WindowsCaptureSource
    private let microphone: WindowsMicrophoneHost?

    public init(source: WindowsCaptureSource, microphone: WindowsMicrophoneHost? = nil) { (self.source, self.microphone) = (source, microphone) }

    public convenience init(interval: TimeInterval = 3, microphone: WindowsMicrophoneHost? = nil) {
        self.init(source: WindowsRegistryCaptureSource(interval: interval), microphone: microphone)
    }

    public func cameras(includingMuxed: Bool) -> [PlatformCaptureInput] { listedCameras.map { WindowsCaptureInput($0, capturesVideo: true) } }
    public var microphones: [PlatformCaptureInput] { endpoints(.capture).map { WindowsCaptureInput($0, capturesVideo: false) } }
    public var defaultCamera: PlatformCaptureInput? { cameras(includingMuxed: false).first }
    public var defaultMicrophone: PlatformCaptureInput? { selection(.capture).chosen.map { WindowsCaptureInput($0, capturesVideo: false) } }
    public var audioOutputs: [PlatformAudioOutput] {
        endpoints(.render).map { PlatformAudioOutput(id: Self.number($0.id), uniqueID: $0.id, localizedName: $0.name) }
    }
    public var defaultAudioOutputID: String { selection(.render).chosen?.id ?? "" }

    public func startMicrophone(uniqueID: String?, on queue: DispatchQueue, _ handler: @escaping (PlatformMicrophoneEvent) -> Void) throws -> PlatformMicrophone {
        guard let microphone else { throw PlatformMicrophoneError.unavailable }
        return try WindowsMicrophone.start(microphone, uniqueID: uniqueID, on: queue, handler)
    }

    public func observeChanges(on queue: DispatchQueue, _ handler: @escaping () -> Void) -> PlatformObservation {
        var isKnown = false
        let watch = PlatformWatch<WindowsDevices>(queue: queue) { _ in
            if isKnown { handler() }
            isKnown = true
        }
        let reader = DispatchQueue(label: "windows-capture-devices", qos: .utility)
        let read: () -> Void = { [weak watch, self] in
            reader.async { [weak watch] in watch?.refresh { $0(self.devices) } }
        }
        watch.follow(source.observeDeviceChanges(read))
        read()
        return watch
    }

    public func observeSampleRates(of outputs: [PlatformAudioOutput], _ handler: @escaping () -> Void) -> PlatformObservation {
        let ids = Array(Set(outputs.map(\.uniqueID))).sorted()
        guard !ids.isEmpty else { return PlatformBlockObservation {} }
        var isKnown = false
        let watch = PlatformWatch<[String: UInt32]>(queue: DispatchQueue(label: "windows-capture-sample-rates", qos: .utility)) { _ in
            if isKnown { handler() }
            isKnown = true
        }
        let reader = DispatchQueue(label: "windows-capture-sample-rates-reader", qos: .utility)
        let read: () -> Void = { [weak watch, self] in
            reader.async { [weak watch] in watch?.refresh { $0(self.sampleRates(for: ids)) } }
        }
        watch.follow(source.observeDeviceChanges(read))
        read()
        return watch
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

    private var listedCameras: [WindowsDevice] { distinct(source.cameras().map { WindowsDevice(id: $0.id, name: $0.name) }) }

    private func endpoints(_ flow: WindowsAudioFlow) -> [WindowsDevice] {
        active(source.audioEndpoints(flow))
    }

    private func active(_ endpoints: [WindowsAudioEndpoint]) -> [WindowsDevice] {
        distinct(endpoints.filter { $0.state == WindowsAudioEndpoint.active }.map { WindowsDevice(id: $0.id, name: $0.name) })
    }

    private func distinct(_ devices: [WindowsDevice]) -> [WindowsDevice] {
        var known: Set<String> = []
        return devices.filter { !$0.id.isEmpty && known.insert($0.id).inserted }.map { WindowsDevice(id: $0.id, name: $0.name.isEmpty ? $0.id : $0.name) }
    }

    private func selection(_ flow: WindowsAudioFlow) -> (devices: [WindowsDevice], chosen: WindowsDevice?) {
        let listed = source.endpointsForCalls(flow), devices = active(listed.endpoints)
        return (devices, devices.first { $0.id == listed.preferredID } ?? devices.first)
    }

    private static func number(_ id: String) -> UInt32 { id.utf8.reduce(2_166_136_261) { ($0 ^ UInt32($1)) &* 16_777_619 } }
}
