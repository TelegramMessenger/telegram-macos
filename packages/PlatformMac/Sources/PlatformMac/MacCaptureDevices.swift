import AVFoundation
import CoreAudio
import PlatformServices

extension AVCaptureDevice: @retroactive PlatformCaptureInput {
    public var capturesVideo: Bool { hasMediaType(.video) }
    public var capturesMuxedMedia: Bool { hasMediaType(.muxed) }
}

private extension Notification.Name {
    static let audioInputChanged = Notification.Name("PlatformMac.audioInputChanged")
    static let audioDevicesChanged = Notification.Name("PlatformMac.audioDevicesChanged")
    static let audioSampleRateChanged = Notification.Name("PlatformMac.audioSampleRateChanged")
}

private let audioInputListener: AudioObjectPropertyListenerProc = { _, _, _, _ in
    NotificationCenter.default.post(name: .audioInputChanged, object: nil)
    return 0
}

private let audioDevicesListener: AudioObjectPropertyListenerProc = { _, _, _, _ in
    NotificationCenter.default.post(name: .audioDevicesChanged, object: nil)
    return 0
}

private let audioSampleRateListener: AudioObjectPropertyListenerProc = { _, _, _, _ in
    NotificationCenter.default.post(name: .audioSampleRateChanged, object: nil)
    return 0
}

final class MacCaptureDevices: PlatformCaptureDevices {
    private static let system = AudioObjectID(kAudioObjectSystemObject)
    private let permission: () -> PlatformPermissionStatus

    init(permission: @escaping () -> PlatformPermissionStatus = { MacCapturePermissions.authorization(.audio) }) { self.permission = permission }

    func cameras(includingMuxed: Bool) -> [PlatformCaptureInput] {
        (AVCaptureDevice.devices(for: .video) + (includingMuxed ? AVCaptureDevice.devices(for: .muxed) : [])).filter { $0.isConnected && !$0.isSuspended }
    }

    func cameraPreview(uniqueID: String, mirrored: Bool?, fills: Bool) -> PlatformCameraPreview? {
        AVCaptureDevice(uniqueID: uniqueID).map {
            MacCameraPreview(input: try? AVCaptureDeviceInput(device: $0), mirrored: mirrored ?? MacCameraPreview.isNaturallyMirrored($0), fills: fills)
        }
    }

    func afterCameraPreviewChanges(_ action: @escaping () -> Void) { MacCameraPreview.afterQueuedChanges(action) }

    var microphones: [PlatformCaptureInput] { AVCaptureDevice.devices(for: .audio) }
    var defaultCamera: PlatformCaptureInput? { AVCaptureDevice.default(for: .video) }

    var defaultMicrophone: PlatformCaptureInput? {
        let defaultID = MacAudioObject.defaultDevice(kAudioHardwarePropertyDefaultInputDevice).map(MacAudioObject.uniqueID)
        return microphones.first { $0.uniqueID == defaultID } ?? microphones.first
    }

    func startMicrophone(uniqueID: String?, on queue: DispatchQueue, _ handler: @escaping (PlatformMicrophoneEvent) -> Void) throws -> PlatformMicrophone {
        guard permission() != .denied else { throw PlatformMicrophoneError.denied }
        guard let device = uniqueID.map(AVCaptureDevice.init(uniqueID:)) ?? defaultMicrophone as? AVCaptureDevice,
              let microphone = MacMicrophone(device: device, queue: queue, handler: handler) else { throw PlatformMicrophoneError.unavailable }
        if uniqueID == nil {
            microphone.route = NotificationCenter.default.observe([.audioInputChanged]) { [weak microphone] in microphone?.send(.routeChanged) }
        }
        return microphone
    }

    var audioOutputs: [PlatformAudioOutput] {
        MacAudioObject.allDevices().filter {
            MacAudioObject.isOutputDevice($0) && !MacAudioObject.isPrivateAggregateDevice($0)
        }.map {
            PlatformAudioOutput(id: $0, uniqueID: MacAudioObject.uniqueID($0), localizedName: MacAudioObject.name($0))
        }
    }

    var defaultAudioOutputID: String {
        MacAudioObject.uniqueID(MacAudioObject.defaultDevice(kAudioHardwarePropertyDefaultOutputDevice) ?? AudioDeviceID(kAudioObjectUnknown))
    }

    func observeChanges(on queue: DispatchQueue, _ handler: @escaping () -> Void) -> PlatformObservation {
        let notifications = NotificationCenter.default.observe([
            .AVCaptureDeviceWasConnected, .AVCaptureDeviceWasDisconnected, .audioDevicesChanged, .audioInputChanged,
        ], handler)
        Self.listen(+1)
        return PlatformBlockObservation {
            notifications.cancel()
            Self.listen(-1)
        }
    }

    private static let listening = DispatchQueue(label: "MacCaptureDevices.listening", qos: .utility)
    private static var observers = 0

    private static func listen(_ change: Int) {
        listening.async {
            let previous = observers
            observers += change
            guard min(previous, observers) == 0 else { return }
            for (selector, listener) in [(kAudioHardwarePropertyDefaultInputDevice, audioInputListener), (kAudioHardwarePropertyDevices, audioDevicesListener)] {
                var address = MacAudioObject.address(selector)
                if change > 0 { AudioObjectAddPropertyListener(system, &address, listener, nil) } else { AudioObjectRemovePropertyListener(system, &address, listener, nil) }
            }
        }
    }

    func observeSampleRates(of outputs: [PlatformAudioOutput], _ handler: @escaping () -> Void) -> PlatformObservation {
        let notifications = NotificationCenter.default.observe([.audioSampleRateChanged], handler)
        for output in outputs {
            var address = MacAudioObject.address(kAudioDevicePropertyStreamFormat, scope: kAudioObjectPropertyScopeOutput)
            AudioObjectAddPropertyListener(output.id, &address, audioSampleRateListener, nil)
        }
        return PlatformBlockObservation {
            notifications.cancel()
            for output in outputs {
                var address = MacAudioObject.address(kAudioDevicePropertyStreamFormat, scope: kAudioObjectPropertyScopeOutput)
                AudioObjectRemovePropertyListener(output.id, &address, audioSampleRateListener, nil)
            }
        }
    }
}

enum MacAudioObject {
    static func address(_ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func string(_ selector: AudioObjectPropertySelector, of device: AudioDeviceID) -> String {
        var size = UInt32(MemoryLayout<CFString>.size)
        var address = address(selector)
        var result: CFString = "" as CFString
        AudioObjectGetPropertyData(device, &address, 0, nil, &size, &result)
        return result as String
    }

    static func uniqueID(_ device: AudioDeviceID) -> String { string(kAudioDevicePropertyDeviceUID, of: device) }
    static func name(_ device: AudioDeviceID) -> String { string(kAudioDevicePropertyDeviceNameCFString, of: device) }

    static func defaultDevice(_ selector: AudioObjectPropertySelector) -> AudioDeviceID? {
        var address = address(selector)
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != kAudioObjectUnknown else { return nil }
        return device
    }

    static func isOutputDevice(_ device: AudioDeviceID) -> Bool {
        var size: UInt32 = 256
        var address = address(kAudioDevicePropertyStreams, scope: kAudioDevicePropertyScopeOutput)
        _ = AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size)
        return size > 0
    }

    static func isPrivateAggregateDevice(_ device: AudioDeviceID) -> Bool {
        var transportAddress = address(kAudioDevicePropertyTransportType)
        var transportType: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &transportAddress, 0, nil, &size, &transportType) == noErr, transportType == kAudioDeviceTransportTypeAggregate else {
            return false
        }
        var compositionAddress = address(kAudioAggregateDevicePropertyComposition)
        var composition: CFDictionary = [:] as CFDictionary
        size = UInt32(MemoryLayout<CFDictionary>.size)
        guard AudioObjectGetPropertyData(device, &compositionAddress, 0, nil, &size, &composition) == noErr, let dictionary = composition as? [String: Any] else {
            return false
        }
        return (dictionary[kAudioAggregateDeviceIsPrivateKey] as? NSNumber)?.boolValue ?? false
    }

    static func allDevices() -> [AudioDeviceID] {
        var address = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        _ = AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size)
        let count = size / UInt32(MemoryLayout<AudioDeviceID>.size)
        var devices = [AudioDeviceID](repeating: 0, count: Int(count))
        size = count * UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &devices)
        return devices
    }
}
