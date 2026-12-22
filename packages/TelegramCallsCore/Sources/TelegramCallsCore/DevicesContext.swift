import Foundation
import SwiftSignalKit
import TelegramCore
import Postbox
import CoreMediaIO
import InAppSettings
import MediaPlayerCore
import TelegramUtils
import AVFoundation

public struct IODevices {
    public let camera: [AVCaptureDevice]
    public let audioInput: [AVCaptureDevice]
    public let audioOutput: [AudioDeviceID]
    public let loading: Bool
    public init(camera: [AVCaptureDevice], audioInput: [AVCaptureDevice], audioOutput: [AudioDeviceID], loading: Bool) {
        self.camera = camera
        self.audioInput = audioInput
        self.audioOutput = audioOutput
        self.loading = loading
    }
}

private extension AudioListener {
    static var nominalSampler: AudioObjectPropertyListenerProc = { _, _, _, _ in
        incrementSampleIndex()
        return 0
    }
}


extension AudioDeviceID {
    public var uniqueID: String {
        return DevicesContext.Audio.getDeviceUid(deviceId: self)
    }
    public var localizedName: String {
        return DevicesContext.Audio.getDeviceName(deviceID: self)
    }
}

private func devicesList(queue: Queue) -> Signal<IODevices, NoError> {
    Signal { subscriber in
        let defAudioDevice = AVCaptureDevice.default(for: .audio)
        let defVideoDevice = AVCaptureDevice.default(for: .video)
        let videoDevices = (AVCaptureDevice.devices(for: .video) + AVCaptureDevice.devices(for: .muxed)).filter { $0.isConnected && !$0.isSuspended }
        let audioDevices = AVCaptureDevice.devices(for: .audio)

        func defaultFirst(_ devices: [AVCaptureDevice], _ device: AVCaptureDevice?) -> [AVCaptureDevice] {
            guard !devices.isEmpty, let device else { return devices }
            var ordered = devices
            ordered.removeAll { $0.uniqueID == device.uniqueID }
            ordered.insert(device, at: 0)
            return ordered
        }
        let orderedVideo = defaultFirst(videoDevices, defVideoDevice)
        let orderedAudio = defaultFirst(audioDevices, defAudioDevice)
        let output = DevicesContext.Audio.getAllDevices().filter {
            DevicesContext.Audio.isOutputDevice(deviceID: $0) && !DevicesContext.Audio.isPrivateAggregateDevice(deviceID: $0)
        }
        subscriber.putNext(.init(camera: orderedVideo, audioInput: orderedAudio, audioOutput: output, loading: false))
        subscriber.putCompletion()
        return EmptyDisposable
    } |> runOn(queue)
}


public struct CaptureDeviceCandidate: Equatable {
    public let uniqueID: String
    public let isAvailable: Bool
    public init(uniqueID: String, isAvailable: Bool) {
        self.uniqueID = uniqueID
        self.isAvailable = isAvailable
    }
}

public typealias DevicesUpdate = (camera: String?, input: String?, output: String?, sampleUpdateIndex: Int?)

struct DevicesChangeTracker {
    private var camera: String?
    private var input: String?
    private var output: String?
    private var sampleIndex: Int?
    
    init() {
    }
    
    mutating func update(camera: String?, input: String?, output: String?, sampleIndex: Int) -> DevicesUpdate {
        let sampleChanged = self.sampleIndex != sampleIndex
        let result: DevicesUpdate = (
            camera: self.camera != camera ? camera : nil,
            input: self.input != input || sampleChanged ? input : nil,
            output: self.output != output || sampleChanged ? output : nil,
            sampleUpdateIndex: sampleChanged ? sampleIndex : nil
        )
        self.camera = camera
        self.input = input
        self.output = output
        self.sampleIndex = sampleIndex
        return result
    }
}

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
        observe(NSNotification.Name.AVCaptureDeviceWasConnected)
        observe(NSNotification.Name.AVCaptureDeviceWasDisconnected)
        devicesQueue.async {
            AudioListener.retainOutputListener()
            AudioObjectAddPropertyListener(AudioObjectID(kAudioObjectSystemObject), &AudioAddress.inputDevice, AudioListener.input, nil)
            AudioObjectAddPropertyListener(AudioObjectID(kAudioObjectSystemObject), &AudioAddress.devices, AudioListener.devices, nil)
        }
        
        observe(AudioNotification.audioDevicesDidChange.notificationName)
        observe(AudioNotification.audioOutputDeviceDidChange.notificationName)
        observe(AudioNotification.audioInputDeviceDidChange.notificationName)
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
        
        let previous: Atomic<IODevices?> = Atomic(value: nil)
        
        func removeSampleRateListeners(_ devices: IODevices?) {
            for device in devices?.audioOutput ?? [] {
                AudioObjectRemovePropertyListener(device, &AudioAddress.nominalSampleRates, AudioListener.nominalSampler, nil)
            }
        }

        updateSampler.set((self.signal |> afterDisposed {
            removeSampleRateListeners(previous.swap(nil))
        }).start(next: { devices in
            removeSampleRateListeners(previous.swap(devices))
            for device in devices.audioOutput {
                AudioObjectAddPropertyListener(device, &AudioAddress.nominalSampleRates, AudioListener.nominalSampler, nil)
            }
        }))
        
        update()
    }
    
    private func update() {
        _signal.set(devicesList(queue: devicesQueue) |> filter { !$0.loading })
    }
    
    public static func resolveCaptureDeviceId(selectedId: String?, candidates: [CaptureDeviceCandidate], defaultId: String?) -> String? {
        if let selectedId, let device = candidates.first(where: { $0.uniqueID == selectedId }), device.isAvailable {
            return device.uniqueID
        }
        return defaultId
    }
    
    public static func resolveOutputDeviceId(selectedId: String?, available: [String], defaultId: String?) -> String? {
        if let selectedId, available.contains(selectedId) {
            return selectedId
        }
        return defaultId
    }
    
    private static func candidates(_ devices: [AVCaptureDevice]) -> [CaptureDeviceCandidate] {
        return devices.map { CaptureDeviceCandidate(uniqueID: $0.uniqueID, isAvailable: $0.isConnected && !$0.isSuspended) }
    }
    
    private static func captureDeviceId(_ selectedId: String?, devices: [AVCaptureDevice], mediaType: AVMediaType) -> String? {
        resolveCaptureDeviceId(selectedId: selectedId, candidates: candidates(devices), defaultId: AVCaptureDevice.default(for: mediaType)?.uniqueID)
    }

    public static func updateCameraId(_ settings: VoiceCallSettings, devices: IODevices) -> String? {
        captureDeviceId(settings.cameraInputDeviceId, devices: devices.camera, mediaType: .video)
    }
    
    public static func updateMicroId(_ settings: VoiceCallSettings, devices: IODevices) -> String? {
        captureDeviceId(settings.audioInputDeviceId, devices: devices.audioInput, mediaType: .audio)
    }
    
    public static func updateOutputId(_ settings: VoiceCallSettings, devices: IODevices) -> String? {
        let available = devices.audioOutput.map { Audio.getDeviceUid(deviceId: $0) }
        return resolveOutputDeviceId(selectedId: settings.audioOutputDeviceId, available: available, defaultId: Audio.getDeviceUid(deviceId: Audio.getDefaultOutputDevice()))
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
        AudioListener.releaseOutputListener()
        AudioObjectRemovePropertyListener(AudioObjectID(kAudioObjectSystemObject), &AudioAddress.inputDevice, AudioListener.input, nil)
        AudioObjectRemovePropertyListener(AudioObjectID(kAudioObjectSystemObject), &AudioAddress.devices, AudioListener.devices, nil)
        disposable.dispose()
        updateSampler.dispose()
    }
}

private extension DevicesContext {
    class Audio {
        private static func address(_ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
            AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMaster)
        }

        private static func stringProperty(_ selector: AudioObjectPropertySelector, of deviceID: AudioDeviceID) -> String {
            var propertySize = UInt32(MemoryLayout<CFString>.size)
            var propertyAddress = address(selector)
            var result: CFString = "" as CFString
            AudioObjectGetPropertyData(deviceID, &propertyAddress, 0, nil, &propertySize, &result)
            return result as String
        }

        public static func isOutputDevice(deviceID: AudioDeviceID) -> Bool {
            var propertySize: UInt32 = 256
            var propertyAddress = address(kAudioDevicePropertyStreams, scope: kAudioDevicePropertyScopeOutput)
            _ = AudioObjectGetPropertyDataSize(deviceID, &propertyAddress, 0, nil, &propertySize)
            return propertySize > 0
        }
        
        public static func isPrivateAggregateDevice(deviceID: AudioDeviceID) -> Bool {
            var transportAddress = address(kAudioDevicePropertyTransportType)
            var transportType: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectGetPropertyData(deviceID, &transportAddress, 0, nil, &size, &transportType) == noErr, transportType == kAudioDeviceTransportTypeAggregate else {
                return false
            }
            var compositionAddress = address(kAudioAggregateDevicePropertyComposition)
            var composition: Unmanaged<CFDictionary>?
            size = UInt32(MemoryLayout<Unmanaged<CFDictionary>?>.size)
            guard AudioObjectGetPropertyData(deviceID, &compositionAddress, 0, nil, &size, &composition) == noErr, let dictionary = composition?.takeRetainedValue() as? [String: Any] else {
                return false
            }
            return (dictionary[kAudioAggregateDeviceIsPrivateKey] as? NSNumber)?.boolValue ?? false
        }
        
        public static func getDefaultOutputDevice() -> AudioDeviceID {
            var propertySize = UInt32(MemoryLayout<AudioDeviceID>.size)
            var deviceID = kAudioDeviceUnknown
            var propertyAddress = address(kAudioHardwarePropertyDefaultOutputDevice)
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &propertyAddress, 0, nil, &propertySize, &deviceID)
            return deviceID
        }
        
        public static func getDeviceName(deviceID: AudioDeviceID) -> String {
            stringProperty(kAudioDevicePropertyDeviceNameCFString, of: deviceID)
        }
        
        public static func getDeviceUid(deviceId: AudioDeviceID) -> String {
            stringProperty(kAudioDevicePropertyDeviceUID, of: deviceId)
        }
        
        public static func getAllDevices() -> [AudioDeviceID] {
            var propertyAddress = address(kAudioHardwarePropertyDevices)
            var devicesSize: UInt32 = 0
            _ = AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &propertyAddress, 0, nil, &devicesSize)
            let devicesCount = devicesSize / UInt32(MemoryLayout<AudioDeviceID>.size)
            var devices = [AudioDeviceID](repeating: 0, count: Int(devicesCount))
            devicesSize = devicesCount * UInt32(MemoryLayout<UInt32>.size)
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &propertyAddress, 0, nil, &devicesSize, &devices)
            return devices
        }
    }
}
