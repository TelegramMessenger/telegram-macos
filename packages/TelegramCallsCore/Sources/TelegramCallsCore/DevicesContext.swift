import CallDeviceRouting
import Foundation
import SwiftSignalKit
import TelegramCore
import Postbox
import InAppSettings
import MediaPlayerCore
import TelegramUtils
import PlatformServices

public struct IODevices {
    public let camera: [PlatformCaptureInput]
    public let audioInput: [PlatformCaptureInput]
    public let audioOutput: [PlatformAudioOutput]
    public let loading: Bool
    public init(camera: [PlatformCaptureInput], audioInput: [PlatformCaptureInput], audioOutput: [PlatformAudioOutput], loading: Bool) {
        self.camera = camera
        self.audioInput = audioInput
        self.audioOutput = audioOutput
        self.loading = loading
    }
}

private func devicesList(queue: Queue) -> Signal<IODevices, NoError> {
    Signal { subscriber in
        let source = Platform.current.captureDevices
        let defAudioDevice = source.defaultMicrophone
        let defVideoDevice = source.defaultCamera
        let videoDevices = source.cameras(includingMuxed: true)
        let audioDevices = source.microphones

        let orderedVideo = CallDeviceSelection.defaultFirst(videoDevices, defaultDevice: defVideoDevice, id: { $0.uniqueID })
        let orderedAudio = CallDeviceSelection.defaultFirst(audioDevices, defaultDevice: defAudioDevice, id: { $0.uniqueID })
        let output = source.audioOutputs
        subscriber.putNext(.init(camera: orderedVideo, audioInput: orderedAudio, audioOutput: output, loading: false))
        subscriber.putCompletion()
        return EmptyDisposable
    } |> runOn(queue)
}


public typealias CaptureDeviceCandidate = CallDeviceRouting.CaptureDeviceCandidate
public typealias DevicesUpdate = CallDeviceRouting.DevicesUpdate

private let sampleUpdater = ValuePromise(0, ignoreRepeated: false)
private var index: Int = 0
private func incrementSampleIndex() {
    index += 1
    sampleUpdater.set(index)
}

public final class DevicesContext : NSObject {
    private var _signal: Promise<IODevices> = Promise()
    public var signal: Signal<IODevices, NoError> {
        return _signal.get()
    }
    
    
    private let subscribers = Bag<(DevicesUpdate) -> Void>()

    public func updater() -> Signal<DevicesUpdate, NoError> {
        Signal { subscriber in
            let index = self.subscribers.add(subscriber.putNext)
            return ActionDisposable {
                DispatchQueue.main.async {
                    self.subscribers.remove(index)
                }
            }
        } |> runOn(.mainQueue())
    }
    
    
    private let disposable = MetaDisposable()
    private let updateSampler = MetaDisposable()
    private let devicesQueue = Queue(name: "devicesQueue")
    private var deviceChanges: PlatformObservation?
    
    private let _currentCameraId: Atomic<String?> = Atomic(value: nil)
    private let _currentMicroId: Atomic<String?> = Atomic(value: nil)
    private let _currentOutputId: Atomic<String?> = Atomic(value: nil)
    
    public var currentCameraId: String? {
        return _currentCameraId.with { $0 }
    }
    public var currentMicroId: String? {
        return _currentMicroId.with { $0 }
    }
    public var currentOutputId: String? {
        return _currentOutputId.with { $0 }
    }
    
    public init(_ accountManager: AccountManager<TelegramAccountManagerTypes> ) {
        super.init()
        
        

    
        func observe(_ notification: Notification.Name) {
            _ = NotificationCenter.default.addObserver(forName: notification, object: nil, queue: nil, using: { [weak self] _ in
                self?.update()
            })
        }
        devicesQueue.async {
            AudioListener.retainOutputListener()
        }
        deviceChanges = Platform.current.captureDevices.observeChanges(on: devicesQueue.queue) { [weak self] in
            self?.update()
        }
        
        observe(AudioNotification.audioOutputDeviceDidChange.notificationName)
        observe(AudioNotification.mixStereo.notificationName)

        let currentCameraId = self._currentCameraId
        let currentMicroId = self._currentMicroId
        let currentOutputId = self._currentOutputId
        
        var tracker = DevicesChangeTracker()
        
        let updated = combineLatest(queue: devicesQueue, voiceCallSettings(accountManager), signal, sampleUpdater.get()) |> map { settings, devices, index -> DevicesUpdate in
            let inputUpdated = DevicesContext.updateMicroId(settings, devices: devices)
            let cameraUpdated = DevicesContext.updateCameraId(settings, devices: devices)
            let outputUpdated = DevicesContext.updateOutputId(settings, devices: devices)
            
            _ = currentMicroId.swap(inputUpdated)
            _ = currentCameraId.swap(cameraUpdated)
            _ = currentOutputId.swap(outputUpdated)
            
            return tracker.update(camera: cameraUpdated, input: inputUpdated, output: outputUpdated, sampleIndex: index)
        } |> deliverOnMainQueue
        
        disposable.set(updated.start(next: { [weak self] result in
            self?.subscribers.copyItems().forEach { $0(result) }
        }))
        
        let sampleRates: Atomic<PlatformObservation?> = Atomic(value: nil)

        updateSampler.set((self.signal |> afterDisposed {
            sampleRates.swap(nil)?.cancel()
        }).start(next: { devices in
            sampleRates.swap(nil)?.cancel()
            _ = sampleRates.swap(Platform.current.captureDevices.observeSampleRates(of: devices.audioOutput, incrementSampleIndex))
        }))
        
        update()
    }
    
    private func update() {
        _signal.set(devicesList(queue: devicesQueue) |> filter { !$0.loading })
    }
    
    public static func resolveCaptureDeviceId(selectedId: String?, candidates: [CaptureDeviceCandidate], defaultId: String?) -> String? {
        CallDeviceSelection.resolveCaptureDeviceId(selectedId: selectedId, candidates: candidates, defaultId: defaultId)
    }

    public static func resolveOutputDeviceId(selectedId: String?, available: [String], defaultId: String?) -> String? {
        CallDeviceSelection.resolveOutputDeviceId(selectedId: selectedId, available: available, defaultId: defaultId)
    }

    private static func candidates(_ devices: [PlatformCaptureInput]) -> [CaptureDeviceCandidate] {
        return devices.map { CaptureDeviceCandidate(uniqueID: $0.uniqueID, isAvailable: $0.isConnected && !$0.isSuspended) }
    }
    
    private static func captureDeviceId(_ selectedId: String?, devices: [PlatformCaptureInput], defaultDevice: PlatformCaptureInput?) -> String? {
        resolveCaptureDeviceId(selectedId: selectedId, candidates: candidates(devices), defaultId: defaultDevice?.uniqueID)
    }

    public static func updateCameraId(_ settings: VoiceCallSettings, devices: IODevices) -> String? {
        captureDeviceId(settings.cameraInputDeviceId, devices: devices.camera, defaultDevice: Platform.current.captureDevices.defaultCamera)
    }
    
    public static func updateMicroId(_ settings: VoiceCallSettings, devices: IODevices) -> String? {
        captureDeviceId(settings.audioInputDeviceId, devices: devices.audioInput, defaultDevice: Platform.current.captureDevices.defaultMicrophone)
    }
    
    public static func updateOutputId(_ settings: VoiceCallSettings, devices: IODevices) -> String? {
        let available = devices.audioOutput.map(\.uniqueID)
        return resolveOutputDeviceId(selectedId: settings.audioOutputDeviceId, available: available, defaultId: Platform.current.captureDevices.defaultAudioOutputID)
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
        AudioListener.releaseOutputListener()
        deviceChanges?.cancel()
        disposable.dispose()
        updateSampler.dispose()
    }
}
