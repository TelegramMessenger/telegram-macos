import AppKit
import AudioToolbox
import AVFoundation
import PlatformServices

public extension PlatformCursorShape {
    var nativeCursor: NSCursor { MacFeedback.native(self) }
}

final class MacFeedback: PlatformCursor, PlatformHaptics, PlatformSounds {
    static func native(_ shape: PlatformCursorShape) -> NSCursor {
        switch shape {
        case let .frameResize(edge):
            if #available(macOS 15.0, *) {
                let position: NSCursor.FrameResizePosition
                switch edge {
                case .topLeft: position = .topLeft
                case .topRight: position = .topRight
                case .bottomLeft: position = .bottomLeft
                case .bottomRight: position = .bottomRight
                case .left: position = .left
                case .right: position = .right
                case .top: position = .top
                case .bottom: position = .bottom
                }
                return .frameResize(position: position, directions: .all)
            }
            switch edge {
            case .left, .right: return .resizeLeftRight
            case .top, .bottom: return .resizeUpDown
            default: return .crosshair
            }
        case .arrow: return .arrow
        case .pointingHand: return .pointingHand
        case .iBeam: return .iBeam
        case .openHand: return .openHand
        case .closedHand: return .closedHand
        case .crosshair: return .crosshair
        case .resizeLeftRight: return .resizeLeftRight
        case .resizeUpDown: return .resizeUpDown
        case .operationNotAllowed: return .operationNotAllowed
        case .dragCopy: return .dragCopy
        case .contextualMenu: return .contextualMenu
        }
    }

    func set(_ shape: PlatformCursorShape) { MacFeedback.native(shape).set() }
    func push(_ shape: PlatformCursorShape) { MacFeedback.native(shape).push() }
    func pop() { NSCursor.pop() }
    func hide() { NSCursor.hide() }
    func unhide() { NSCursor.unhide() }
    func perform(_ pattern: PlatformHapticPattern, performanceTime: PlatformHapticTime) {
        let nativePattern: NSHapticFeedbackManager.FeedbackPattern
        switch pattern {
        case .generic:
            nativePattern = .generic
        case .alignment:
            nativePattern = .alignment
        case .levelChange:
            nativePattern = .levelChange
        }
        let nativeTime: NSHapticFeedbackManager.PerformanceTime
        switch performanceTime {
        case .default:
            nativeTime = .default
        case .now:
            nativeTime = .now
        case .drawCompleted:
            nativeTime = .drawCompleted
        }
        NSHapticFeedbackManager.defaultPerformer.perform(nativePattern, performanceTime: nativeTime)
    }

    var outputLatency: TimeInterval {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout.size(ofValue: device))
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != kAudioObjectUnknown else { return 0 }

        address.mSelector = kAudioDevicePropertyNominalSampleRate
        var rate: Float64 = 0
        size = UInt32(MemoryLayout.size(ofValue: rate))
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &rate) == noErr else { return 0 }

        func frames(_ selector: AudioObjectPropertySelector) -> UInt32 {
            var property = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeOutput,
                                                      mElement: kAudioObjectPropertyElementMain)
            var value: UInt32 = 0
            var size = UInt32(MemoryLayout.size(ofValue: value))
            return AudioObjectGetPropertyData(device, &property, 0, nil, &size, &value) == noErr ? value : 0
        }

        return Self.outputLatency(sampleRate: rate, latency: frames(kAudioDevicePropertyLatency),
                                  safetyOffset: frames(kAudioDevicePropertySafetyOffset))
    }

    static func outputLatency(sampleRate: Double, latency: UInt32, safetyOffset: UInt32) -> TimeInterval {
        guard sampleRate.isFinite, sampleRate > 0 else { return 0 }
        return (Double(latency) + Double(safetyOffset)) / sampleRate
    }

    func isAudible(_ output: PlatformSoundOutput) -> Bool {
        let outputSelector = output == .system ? kAudioHardwarePropertyDefaultSystemOutputDevice : kAudioHardwarePropertyDefaultOutputDevice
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
        if status == noErr, size == MemoryLayout<UInt32>.size * channels.count, channels.allSatisfy({ $0 != main }), channels.allSatisfy({ channel in
            property(device, kAudioDevicePropertyMute, scope, channel, UInt32(0)) == 1 || property(device, kAudioDevicePropertyVolumeScalar, scope, channel, Float32(1)) == 0
        }) { return false }

        return true
    }

    func beep() {
        NSSound.beep()
    }

    func playSystemSound(contentsOf url: URL) -> Bool {
        var sound = SystemSoundID(0)
        guard AudioServicesCreateSystemSoundID(url as CFURL, &sound) == noErr else { return false }
        var followsInterfaceSoundSetting = UInt32(0)
        AudioServicesSetProperty(kAudioServicesPropertyIsUISound, UInt32(MemoryLayout<SystemSoundID>.size), &sound,
                                 UInt32(MemoryLayout<UInt32>.size), &followsInterfaceSoundSetting)
        AudioServicesPlaySystemSoundWithCompletion(sound) { [sound] in AudioServicesDisposeSystemSoundID(sound) }
        return true
    }

    func sound(named name: String) -> PlatformSound? {
        return (NSSound(named: NSSound.Name(name))?.copy() as? NSSound).map(MacSound.init)
    }

    func sound(contentsOf url: URL, byReference: Bool) -> PlatformSound? {
        return NSSound(contentsOf: url, byReference: byReference).map(MacSound.init)
    }

    func sound(data: Data) -> PlatformSound? {
        return NSSound(data: data).map(MacSound.init)
    }

    func repeatingSound(contentsOf url: URL, repeats: Int) -> PlatformSound? {
        return (try? AVAudioPlayer(contentsOf: url)).map { MacRepeatingSound($0, repeats: repeats) }
    }
}

final class MacSound: PlatformSound {
    let sound: NSSound

    init(_ sound: NSSound) {
        self.sound = sound
    }

    var volume: Float {
        get { return sound.volume }
        set { sound.volume = newValue }
    }

    func play() -> Bool {
        return sound.play()
    }

    func stop() -> Bool {
        return sound.stop()
    }
}

final class MacRepeatingSound: PlatformSound {
    let player: AVAudioPlayer

    init(_ player: AVAudioPlayer, repeats: Int) {
        self.player = player
        player.numberOfLoops = repeats
    }

    deinit { player.stop() }

    var volume: Float {
        get { return player.volume }
        set { player.volume = newValue }
    }

    func play() -> Bool {
        return player.play()
    }

    func stop() -> Bool {
        player.stop()
        return true
    }
}
