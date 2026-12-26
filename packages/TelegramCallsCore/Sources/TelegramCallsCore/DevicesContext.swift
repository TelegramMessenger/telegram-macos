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
}

private func devicesList(queue: Queue) -> Signal<IODevices, NoError> {
    Signal { subscriber in
        let source = Platform.current.captureDevices
        let cameras = CallDeviceSelection.defaultFirst(source.cameras(includingMuxed: true), defaultDevice: source.defaultCamera, id: { $0.uniqueID })
        let microphones = CallDeviceSelection.defaultFirst(source.microphones, defaultDevice: source.defaultMicrophone, id: { $0.uniqueID })
        subscriber.putNext(IODevices(camera: cameras, audioInput: microphones, audioOutput: source.audioOutputs))
        subscriber.putCompletion()
        return EmptyDisposable
    } |> runOn(queue)
}

public typealias DevicesUpdate = CallDeviceRouting.DevicesUpdate

private let sampleUpdater = ValuePromise(0, ignoreRepeated: false)
private var index: Int = 0
private func incrementSampleIndex() {
    index += 1
    sampleUpdater.set(index)
}

public final class DevicesContext {
    private var _signal: Promise<IODevices> = Promise()
    public var signal: Signal<IODevices, NoError> { _signal.get() }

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
    private var outputChanges: PlatformObservation?
    
    private let _currentCameraId: Atomic<String?> = Atomic(value: nil)
    private let _currentMicroId: Atomic<String?> = Atomic(value: nil)
    private let _currentOutputId: Atomic<String?> = Atomic(value: nil)
    
    public var currentCameraId: String? { _currentCameraId.with { $0 } }
    public var currentMicroId: String? { _currentMicroId.with { $0 } }
    public var currentOutputId: String? { _currentOutputId.with { $0 } }
    
    public init(_ accountManager: AccountManager<TelegramAccountManagerTypes> ) {
        devicesQueue.async {
            AudioListener.retainOutputListener()
        }
        deviceChanges = Platform.current.captureDevices.observeChanges(on: devicesQueue.queue) { [weak self] in
            self?.update()
        }
        
        outputChanges = NotificationCenter.default.observe([AudioNotification.audioOutputDeviceDidChange, .mixStereo].map(\.notificationName)) { [weak self] in
            self?.update()
        }

        let currentCameraId = self._currentCameraId
        let currentMicroId = self._currentMicroId
        let currentOutputId = self._currentOutputId
        
        var tracker = DevicesChangeTracker()
        
        let updated = combineLatest(queue: devicesQueue, voiceCallSettings(accountManager), signal, sampleUpdater.get()) |> map { settings, devices, index -> DevicesUpdate in
            let source = Platform.current.captureDevices
            let input = DevicesContext.captureDeviceId(settings.audioInputDeviceId, devices: devices.audioInput, defaultDevice: source.defaultMicrophone)
            let camera = DevicesContext.captureDeviceId(settings.cameraInputDeviceId, devices: devices.camera, defaultDevice: source.defaultCamera)
            let output = CallDeviceSelection.resolveOutputDeviceId(selectedId: settings.audioOutputDeviceId, available: devices.audioOutput.map(\.uniqueID),
                                                                   defaultId: source.defaultAudioOutputID)

            _ = currentMicroId.swap(input)
            _ = currentCameraId.swap(camera)
            _ = currentOutputId.swap(output)

            return tracker.update(camera: camera, input: input, output: output, sampleIndex: index)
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
        _signal.set(devicesList(queue: devicesQueue))
    }
    
    private static func captureDeviceId(_ selectedId: String?, devices: [PlatformCaptureInput], defaultDevice: PlatformCaptureInput?) -> String? {
        let candidates = devices.map { CaptureDeviceCandidate(uniqueID: $0.uniqueID, isAvailable: $0.isConnected && !$0.isSuspended) }
        return CallDeviceSelection.resolveCaptureDeviceId(selectedId: selectedId, candidates: candidates, defaultId: defaultDevice?.uniqueID)
    }

    deinit {
        outputChanges?.cancel()
        AudioListener.releaseOutputListener()
        deviceChanges?.cancel()
        disposable.dispose()
        updateSampler.dispose()
    }
}
