import AudioToolbox
import CoreAudio
import Foundation
import HarnessCore

final class DictationSilencer: @unchecked Sendable {
    static let shared = DictationSilencer()

    private let queue = DispatchQueue(label: "org.telegram.agent-harness.dictation.silencer", qos: .userInitiated)
    private var generation: UInt64 = 0
    private var held: DictationSilence?
    var enabled: @Sendable () -> Bool = { false }
    var log: @Sendable (String) -> Void = { _ in }

    func begin(after delay: TimeInterval = DictationSilence.startDelay) {
        queue.async { [self] in
            generation &+= 1
            let current = generation
            queue.asyncAfter(deadline: .now() + delay) { [self] in
                guard current == generation, held == nil, enabled() else { return }
                silence()
            }
        }
    }

    func end() {
        queue.async { [self] in
            generation &+= 1
            restore()
        }
    }

    func recover() {
        queue.sync {
            generation &+= 1
            if held == nil, let data = UserDefaults.standard.data(forKey: DictationSilence.defaultsKey), let saved = try? JSONDecoder().decode(DictationSilence.self, from: data) {
                held = saved
            }
            restore()
        }
    }

    private func silence() {
        guard let device = Self.defaultOutput(), let uid = Self.uid(device) else { return }
        let muted = Self.muted(device)
        let volume = Self.volume(device)
        guard let plan = DictationSilence.plan(muted: muted, volume: volume, device: uid) else { return }
        let done: Bool
        switch plan.kind {
        case .mute:
            done = Self.setMuted(device, true)
        case .volume:
            done = Self.setVolume(device, 0)
        }
        guard done else { return }
        held = plan
        if let data = try? JSONEncoder().encode(plan) {
            UserDefaults.standard.set(data, forKey: DictationSilence.defaultsKey)
        }
        log("dictation muted the other sounds on the output while you speak")
    }

    private func restore() {
        guard let plan = held else { return }
        held = nil
        guard let device = Self.device(uid: plan.device) else {
            log("dictation will turn the sound back on when its output device returns")
            return
        }
        UserDefaults.standard.removeObject(forKey: DictationSilence.defaultsKey)
        guard plan.stillOurs(muted: Self.muted(device), volume: Self.volume(device)) else {
            log("dictation left the sound as you set it while you spoke")
            return
        }
        switch plan.kind {
        case .mute:
            _ = Self.setMuted(device, false)
        case .volume:
            _ = Self.setVolume(device, plan.volume)
        }
    }

    private static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func defaultOutput() -> AudioObjectID? {
        var address = address(kAudioHardwarePropertyDefaultOutputDevice)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr, device != kAudioObjectUnknown else {
            return nil
        }
        return device
    }

    static func uid(_ device: AudioObjectID) -> String? {
        var address = address(kAudioDevicePropertyDeviceUID)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr, let value else {
            return nil
        }
        return value.takeRetainedValue() as String
    }

    static func device(uid: String) -> AudioObjectID? {
        var address = address(kAudioHardwarePropertyTranslateUIDToDevice)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var name = uid as CFString
        let status = withUnsafeMutablePointer(to: &name) { pointer in
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, UInt32(MemoryLayout<CFString>.size), pointer, &size, &device)
        }
        guard status == noErr, device != kAudioObjectUnknown else {
            return nil
        }
        return device
    }

    private static func settable(_ device: AudioObjectID, _ selector: AudioObjectPropertySelector) -> Bool {
        var address = address(selector, kAudioDevicePropertyScopeOutput)
        guard AudioObjectHasProperty(device, &address) else { return false }
        var settable: DarwinBoolean = false
        return AudioObjectIsPropertySettable(device, &address, &settable) == noErr && settable.boolValue
    }

    static func muted(_ device: AudioObjectID) -> Bool? {
        guard settable(device, kAudioDevicePropertyMute) else { return nil }
        var address = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value != 0
    }

    static func setMuted(_ device: AudioObjectID, _ muted: Bool) -> Bool {
        var address = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
        var value: UInt32 = muted ? 1 : 0
        return AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr
    }

    static func volume(_ device: AudioObjectID) -> Float? {
        guard settable(device, kAudioHardwareServiceDeviceProperty_VirtualMainVolume) else { return nil }
        var address = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput)
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    static func setVolume(_ device: AudioObjectID, _ volume: Float) -> Bool {
        var address = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput)
        var value = Float32(volume)
        return AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &value) == noErr
    }
}
