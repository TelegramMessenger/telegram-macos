import Foundation
import AudioToolbox
import CoreAudio
import SwiftSignalKit
import OnDeviceSpeech
import TelegramCallsCore

private let kOutputBus: UInt32 = 0
private let kInputBus: UInt32 = 1
private let queue = Queue(name: "micro-listen", qos: .background)

private final class MicroListenerContextObject: RecoderContextRenderer {
    private let devicesDisposable = MetaDisposable()
    private let devices: DevicesContext
    private let deviceUID: String
    private let id: Int32
    private let queue: Queue
    private let audioUnit = Atomic<AudioUnit?>(value: nil)
    private var activeDevice: AudioDeviceID?
    private var sampleRate: Float64 = 0
    private var onSpeaking: ((Float) -> Void)?
    private var always = false
    private var paused = true
    private var micLevelPeak: Int16 = 0
    private var micLevelPeakCount = 0
    private var stack: [Float] = [] {
        didSet {
            if stack.count >= 70, let last = stack.last, onSpeaking != nil {
                onSpeaking?(last)
                onSpeaking = nil
                pause()
            }
        }
    }

    init(queue: Queue, devices: DevicesContext, deviceUID: String) {
        (self.devices, self.queue, self.deviceUID) = (devices, queue, deviceUID)
        id = getNextRecorderContextId()
        addAudioRecorderContext(id, self)
        addAudioUnitHolder(id, queue, audioUnit)
    }

    deinit {
        removeAudioRecorderContext(id)
        removeAudioUnitHolder(id)
        tearDownAudioUnit()
        devicesDisposable.dispose()
    }

    func pause() { if !paused { stop() } }

    func resume(onSpeaking: @escaping (Float) -> Void, always: Bool) {
        guard paused else { return }
        (paused, self.always, self.onSpeaking) = (false, always, onSpeaking)
        devicesDisposable.set(combineLatest(queue: queue, devices.signal, requestMicrophonePermission()).start(next: { [weak self] _, permission in
            guard let self, !paused else { return }
            if permission, let device = Self.audioDeviceID(for: deviceUID) { start(device) } else { tearDownAudioUnit() }
        }))
    }

    private static func propertyAddress(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private static func audioDeviceID(for deviceUID: String) -> AudioDeviceID? {
        var address = propertyAddress(kAudioHardwarePropertyTranslateUIDToDevice)
        let uid = deviceUID as CFString
        let qualifier = [UInt(bitPattern: ObjectIdentifier(uid))]
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = withExtendedLifetime(uid) {
            AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject), &address,
                UInt32(MemoryLayout<UInt>.size), qualifier, &size, &device
            )
        }
        guard status == noErr, size == MemoryLayout<AudioDeviceID>.size, device != kAudioObjectUnknown else { return nil }
        return device
    }

    private static func nominalSampleRate(for device: AudioDeviceID) -> Float64? {
        var address = propertyAddress(kAudioDevicePropertyNominalSampleRate)
        var sampleRate: Float64 = 0
        var size = UInt32(MemoryLayout<Float64>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &sampleRate) == noErr,
              size == MemoryLayout<Float64>.size, sampleRate.isFinite, sampleRate > 0 else { return nil }
        return sampleRate
    }

    private func start(_ device: AudioDeviceID) {
        guard activeDevice != device else { return }
        tearDownAudioUnit()
        guard let sampleRate = Self.nominalSampleRate(for: device) else { return }
        var description = AudioComponentDescription(componentType: kAudioUnitType_Output, componentSubType: kAudioUnitSubType_HALOutput, componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        guard let component = AudioComponentFindNext(nil, &description) else { return }
        var instance: AudioUnit?
        let status = AudioComponentInstanceNew(component, &instance)
        guard let unit = instance else { return }
        var installed = false
        defer { if !installed { _ = AudioComponentInstanceDispose(unit) } }
        var (enabled, disabled, deviceID, format) = (UInt32(1), UInt32(0), device, audioRecorderNativeStreamDescription(sampleRate))
        let flagSize = UInt32(MemoryLayout<UInt32>.size)
        var callback = AURenderCallbackStruct(inputProc: rendererInputProc, inputProcRefCon: UnsafeMutableRawPointer(bitPattern: Int(id)))

        guard status == noErr,
              AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, kInputBus, &enabled, flagSize) == noErr,
              AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, kOutputBus, &disabled, flagSize) == noErr,
              AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, kOutputBus, &deviceID, UInt32(MemoryLayout<AudioDeviceID>.size)) == noErr,
              AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, kInputBus, &format, UInt32(MemoryLayout<AudioStreamBasicDescription>.size)) == noErr,
              AudioUnitSetProperty(unit, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, kOutputBus, &callback, UInt32(MemoryLayout<AURenderCallbackStruct>.size)) == noErr,
              AudioUnitSetProperty(unit, kAudioUnitProperty_ShouldAllocateBuffer, kAudioUnitScope_Output, kInputBus, &disabled, flagSize) == noErr,
              AudioUnitInitialize(unit) == noErr else { return }
        self.sampleRate = sampleRate
        _ = audioUnit.swap(unit)
        installed = true
        guard AudioOutputUnitStart(unit) == noErr else { tearDownAudioUnit(); return }
        activeDevice = device
    }

    func stop() {
        assert(queue.isCurrent())
        paused = true
        devicesDisposable.set(nil)
        tearDownAudioUnit()
    }

    private func tearDownAudioUnit() {
        let wasListening = activeDevice != nil
        (activeDevice, sampleRate, micLevelPeak, micLevelPeakCount) = (nil, 0, 0, 0)
        if let audioUnit = audioUnit.swap(nil) {
            _ = AudioOutputUnitStop(audioUnit)
            _ = AudioUnitUninitialize(audioUnit)
            _ = AudioComponentInstanceDispose(audioUnit)
        }
        if wasListening && !paused && always { onSpeaking?(0) }
    }

    func processAndDisposeAudioBuffer(_ buffer: AudioBuffer) {
        assert(queue.isCurrent())
        defer { free(buffer.mData) }
        guard !paused, activeDevice != nil, buffer.mDataByteSize >= 2, let raw = buffer.mData else { return }
        let bytes = [UInt8](Data(bytes: raw, count: Int(buffer.mDataByteSize)))
        let count = bytes.count / 2
        func sampleAt(_ i: Int) -> Int16 { Int16(bitPattern: UInt16(bytes[i &* 2]) | UInt16(bytes[i &* 2 &+ 1]) &<< 8) }
        var (peak, seen) = (micLevelPeak, micLevelPeakCount)
        func feed(_ raw: Int16) {
            peak = max(peak, raw == .min ? .max : abs(raw))
            seen += 1
            guard seen >= 1200 else { return }
            let level = Float(peak) / 4000.0
            if always { onSpeaking?(level) } else if level >= 0.4 { stack.append(level) }
            (peak, seen) = (0, 0)
        }
        if sampleRate == 16000 {
            for i in 0 ..< count {
                let (curr, next) = (sampleAt(i), i + 1 < count ? sampleAt(i + 1) : sampleAt(i))
                feed(curr)
                feed(curr / 3 + next / 3 * 2)
                feed(curr / 3 * 2 + next / 3)
            }
        } else {
            for i in 0 ..< count { feed(sampleAt(i)) }
        }
        (micLevelPeak, micLevelPeakCount) = (peak, seen)
    }
}

public final class MicroListenerContext {
    private let contextRef: QueueLocalObject<MicroListenerContextObject>

    public init(devices: DevicesContext, deviceUID: String) {
        contextRef = .init(queue: queue) { MicroListenerContextObject(queue: queue, devices: devices, deviceUID: deviceUID) }
    }

    deinit { contextRef.syncWith { $0.stop() } }
    public func pause() { contextRef.syncWith { $0.pause() } }

    public func resume(onSpeaking: @escaping (Float) -> Void, always: Bool = false) {
        contextRef.syncWith { $0.resume(onSpeaking: { value in DispatchQueue.main.async { onSpeaking(value) } }, always: always) }
    }
}

