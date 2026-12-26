import CallDeviceRouting
import Foundation
import InAppSettings
import LoomCore
import LoomTelegramAPI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore

public final class LoomAppDataCallDevices: LoomAppDataBackend {
    public struct Chosen: Equatable {
        public var input = "", output = ""
        public var camera: String?
        public init() {}
    }

    public let hub = LoomAppDataHub()
    private let manager: AccountManager<TelegramAccountManagerTypes>
    private let source: PlatformCaptureDevices
    private let cameras: PlatformCaptureDevices?
    private let changes: Signal<Void, NoError>
    private let queue = Queue(name: "call-devices", qos: .userInitiated)

    public static var system: PlatformCaptureDevices {
        #if os(Linux) || os(Android)
        return Platform.current.captureDevices as? HeadlessCaptureDevices ?? HeadlessCaptureDevices()
        #else
        return Platform.current.captureDevices
        #endif
    }

    public init(_ manager: AccountManager<TelegramAccountManagerTypes>, source: PlatformCaptureDevices = system, cameras: PlatformCaptureDevices? = Platform.current.captureDevices) {
        (self.manager, self.source, self.cameras) = (manager, source, cameras)
        changes = Signal { subscriber in
            subscriber.putNext(())
            let watches = [source, cameras].compactMap { $0?.observeChanges(on: .main) { subscriber.putNext(()) } }
            return ActionDisposable { watches.forEach { $0.cancel() } }
        }
    }

    public var chosen: Signal<Chosen, NoError> {
        combineLatest(queue: queue, voiceCallSettings(manager), changes) |> map { [source, cameras] settings, _ in
            func resolve(_ id: String?, _ devices: [PlatformCaptureInput]?, _ first: PlatformCaptureInput?) -> String? {
                let candidates = (devices ?? []).map { CaptureDeviceCandidate(uniqueID: $0.uniqueID, isAvailable: $0.isConnected && !$0.isSuspended) }
                return CallDeviceSelection.resolveCaptureDeviceId(selectedId: id, candidates: candidates, defaultId: first?.uniqueID)
            }
            var chosen = Chosen()
            chosen.input = resolve(settings.audioInputDeviceId, source.microphones, source.defaultMicrophone) ?? ""
            chosen.camera = resolve(settings.cameraInputDeviceId, cameras?.cameras(includingMuxed: true), cameras?.defaultCamera)
            chosen.output = CallDeviceSelection.resolveOutputDeviceId(selectedId: settings.audioOutputDeviceId, available: source.audioOutputs.map(\.uniqueID), defaultId: source.defaultAudioOutputID) ?? ""
            return chosen
        } |> distinctUntilChanged |> deliverOnMainQueue
    }

    public func start(_ request: LoomReadRequest, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        switch request.fields {
        case .callDevices:
            let records = combineLatest(queue: queue, voiceCallSettings(manager), changes) |> map { [self] settings, _ in devices(settings) } |> deliverOnMainQueue
            let watching = records.start(next: { emit(LoomAppDataUpdate($0)) })
            return { watching.dispose() }
        case let .callInputLevel(id):
            emit(LoomAppDataUpdate(.double(0)))
            guard !id.isEmpty else { return {} }
            let level = CallInputLevel(id, source: source) { emit(LoomAppDataUpdate(.double(Double($0)))) }
            let watching = changes.start(next: { level.listen() })
            return {
                watching.dispose()
                level.stop()
            }
        default: return {}
        }
    }

    private func devices(_ settings: VoiceCallSettings) -> Value {
        func record(_ device: PlatformCaptureInput) -> Value {
            ["id": .string(device.uniqueID), "title": .string(device.localizedName), "isConnected": .bool(device.isConnected), "isSuspended": .bool(device.isSuspended)]
        }
        func list(_ devices: [PlatformCaptureInput], _ first: PlatformCaptureInput?) -> [Value] {
            CallDeviceSelection.defaultFirst(devices, defaultDevice: first, id: { $0.uniqueID }).map(record)
        }
        let camera = cameras?.defaultCamera, input = source.defaultMicrophone
        return LoomAppData.callDevices(camera: list(cameras?.cameras(includingMuxed: true) ?? [], camera), input: list(source.microphones, input),
            output: source.audioOutputs.map { ["id": .string($0.uniqueID), "title": .string($0.localizedName)] }, defaultCamera: camera?.uniqueID, defaultInput: input?.uniqueID,
            selected: LoomAppData.selectedCallDevices(camera: settings.cameraInputDeviceId, input: settings.audioInputDeviceId, output: settings.audioOutputDeviceId))
    }

    public func perform(_ request: LoomActionRequest, _ call: LoomCall) {
        switch request.fields {
        case .requestCallAccess:
            for device in cameras == nil ? [PlatformCaptureDevice.audio] : [.video, .audio] { Platform.current.capturePermissions.request(device) { _ in } }
        case let .setCallDevice(kind, id):
            let id = id.isEmpty ? nil : id
            _ = updateVoiceCallSettingsSettingsInteractively(accountManager: manager) { settings in
                switch kind {
                case "camera": settings.withUpdatedCameraInputDeviceId(id)
                case "input": settings.withUpdatedAudioInputDeviceId(id)
                case "output": settings.withUpdatedAudioOutputDeviceId(id)
                default: settings
                }
            }.start()
        default: break
        }
    }

    public func setting(_ key: String) -> LoomAppSetting? { nil }
    public func present(_ native: Any, for call: LoomCall) {}
}

private final class CallInputLevel {
    private let id: String
    private let source: PlatformCaptureDevices
    private let emit: (Float) -> Void
    private let queue = DispatchQueue(label: "call-input-level", qos: .utility)
    private var active: (microphone: PlatformMicrophone, meter: PlatformMicrophoneMeter)?
    private var isStopped = false

    init(_ id: String, source: PlatformCaptureDevices, emit: @escaping (Float) -> Void) {
        (self.id, self.source) = (id, source)
        self.emit = { level in DispatchQueue.main.async { emit(level) } }
    }

    func listen() {
        guard Platform.current.capturePermissions.status(of: .audio) == .undetermined else { return open() }
        Platform.current.capturePermissions.request(.audio) { [weak self] in if $0 { self?.open() } }
    }

    private func open() {
        queue.async { [self] in
            guard !isStopped, active == nil, source.microphones.contains(where: { $0.uniqueID == id && $0.isConnected }),
                  let microphone = try? source.startMicrophone(uniqueID: id, on: queue, { [weak self] in self?.receive($0) }) else { return }
            active = (microphone, PlatformMicrophoneMeter(sampleRate: microphone.sampleRate))
        }
    }

    func stop() {
        queue.async { [self] in
            isStopped = true
            active?.microphone.stop()
            active = nil
        }
    }

    private func receive(_ event: PlatformMicrophoneEvent) {
        switch event {
        case let .sound(bytes): active?.meter.add(bytes, report: emit)
        case .lost:
            active?.microphone.stop()
            active = nil
            emit(0)
        case .routeChanged: break
        }
    }
}
