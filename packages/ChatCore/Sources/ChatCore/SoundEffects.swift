import CoreAudio
import PlatformServices

public enum SoundEffect {
    case confetti
    case sent
    public var name: String {
        switch self {
        case .confetti:
            return "confetti"
        case .sent:
            return "sent"
        }
    }
    public var ext: String {
        switch self {
        case .confetti, .sent:
            return "mp3"
        }
    }
}


private func soundEffectOutputIsAudible(_ outputSelector: AudioObjectPropertySelector = kAudioHardwarePropertyDefaultOutputDevice) -> Bool {
    func property<Value: BitwiseCopyable>(_ device: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope, _ element: AudioObjectPropertyElement, _ initial: Value) -> Value? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
        var value = initial
        var size = UInt32(MemoryLayout<Value>.size)
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value)
        guard status == noErr, size == MemoryLayout<Value>.size else { return nil }
        return value
    }

    guard let device = property(AudioObjectID(kAudioObjectSystemObject), outputSelector, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain, AudioDeviceID(0)), device != kAudioObjectUnknown else { return false }
    let scope = kAudioDevicePropertyScopeOutput
    let main = kAudioObjectPropertyElementMain
    if property(device, kAudioDevicePropertyMute, scope, main, UInt32(0)) == 1 { return false }
    if property(device, kAudioDevicePropertyVolumeScalar, scope, main, Float32(1)) == 0 { return false }

    var channels: [UInt32] = [0, 0]
    var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyPreferredChannelsForStereo, mScope: scope, mElement: main)
    var size = UInt32(MemoryLayout<UInt32>.size * channels.count)
    let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &channels)
    if status == noErr, channels.allSatisfy({ $0 != main }), channels.allSatisfy({ channel in
        property(device, kAudioDevicePropertyMute, scope, channel, UInt32(0)) == 1 || property(device, kAudioDevicePropertyVolumeScalar, scope, channel, Float32(1)) == 0
    }) { return false }

    return true
}

public func playSoundEffect(_ sound: SoundEffect) {
    guard let url = Bundle.main.url(forResource: sound.name, withExtension: sound.ext) else { return }
    playSoundEffect(contentsOf: url, sounds: Platform.current.sounds) { soundEffectOutputIsAudible($0) }
}

func playSoundEffect(contentsOf url: URL, sounds: PlatformSounds, isAudible: (AudioObjectPropertySelector) -> Bool) {
    guard isAudible(kAudioHardwarePropertyDefaultSystemOutputDevice), !sounds.playSystemSound(contentsOf: url),
          isAudible(kAudioHardwarePropertyDefaultOutputDevice) else { return }
    sounds.sound(contentsOf: url, byReference: true)?.play()
}

public func playSoundEffectBeep() {
    guard soundEffectOutputIsAudible(kAudioHardwarePropertyDefaultSystemOutputDevice) else { return }
    Platform.current.sounds.beep()
}
