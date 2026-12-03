import Foundation
import AudioToolbox
import CoreAudio
import SwiftSignalKit
import TelegramMedia
import TelegramMediaUtils
import SystemPermissions



private let kOutputBus: UInt32 = 0
private let kInputBus: UInt32 = 1

private let queue = Queue(name: "micro-listen", qos: .background)

private final class MicroListenerContextObject : RecoderContextRenderer {
    private let devicesDisposable = MetaDisposable()
    private let devices: DevicesContext
    private let deviceUID: String
    
    
    private var activeDevice: AudioDeviceID?
    private var sampleRate: Float64 = 0

    
    private var onSpeaking:((Float)->Void)?
    private var always: Bool = false
    
    private var paused: Bool = true
    
    private var stack:[Float] = [] {
        didSet {
            if stack.count >= 70, onSpeaking != nil {
                onSpeaking?(stack.last!)
                onSpeaking = nil
                pause()
            }
        }
    }
    private let id: Int32
    private let audioUnit = Atomic<AudioUnit?>(value: nil)

    private var audioBuffer = Data()

    private var micLevelPeak: Int16 = 0
    private var micLevelPeakCount: Int = 0

    private let queue: Queue
    
    public init(queue: Queue, devices: DevicesContext, deviceUID: String) {
        self.devices = devices
        self.queue = queue
        self.deviceUID = deviceUID
        self.id = getNextRecorderContextId()
        
        addAudioRecorderContext(self.id, self)
        addAudioUnitHolder(self.id, queue, self.audioUnit)
    }
    
    deinit {
        removeAudioRecorderContext(self.id)
        removeAudioUnitHolder(self.id)
        tearDownAudioUnit()
        devicesDisposable.dispose()
    }
    
    public func pause() {
        if !paused {
            self.stop()
        }
    }
    public func resume(onSpeaking: @escaping(Float)->Void, always: Bool) {
        if paused {
            paused = false
            self.always = always
            self.onSpeaking = onSpeaking
            let signal = combineLatest(queue: queue, devices.signal, requestMicrophonePermission())
            devicesDisposable.set(signal.start(next: { [weak self] _, permission in
                guard let self, !self.paused else { return }
                if permission, let device = Self.audioDeviceID(for: self.deviceUID) {
                    self.start(device)
                } else {
                    self.tearDownAudioUnit()
                }
            }))
        }
    }

    private static func audioDeviceID(for deviceUID: String) -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslateUIDToDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let uid = deviceUID as CFString
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = withUnsafePointer(to: uid) { qualifier in
            AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject), &address,
                UInt32(MemoryLayout<CFString>.size), qualifier, &size, &device
            )
        }
        guard status == noErr, size == MemoryLayout<AudioDeviceID>.size, device != kAudioObjectUnknown else { return nil }
        return device
    }

    private static func nominalSampleRate(for device: AudioDeviceID) -> Float64? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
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

        var description = AudioComponentDescription()
        description.componentType = kAudioUnitType_Output
        description.componentSubType = kAudioUnitSubType_HALOutput
        description.componentManufacturer = kAudioUnitManufacturer_Apple
        guard let component = AudioComponentFindNext(nil, &description) else { return }
        var instance: AudioUnit?
        let status = AudioComponentInstanceNew(component, &instance)
        guard let unit = instance else { return }

        var installed = false
        defer {
            if !installed {
                _ = AudioComponentInstanceDispose(unit)
            }
        }

        var enabled: UInt32 = 1
        var disabled: UInt32 = 0
        let flagSize = UInt32(MemoryLayout<UInt32>.size)
        var deviceID = device
        var format = audioRecorderNativeStreamDescription(sampleRate)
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

        guard AudioOutputUnitStart(unit) == noErr else {
            tearDownAudioUnit()
            return
        }
        activeDevice = device
    }

    public func stop() {
        assert(queue.isCurrent())
        self.paused = true
        devicesDisposable.set(nil)
        tearDownAudioUnit()
    }

    private func tearDownAudioUnit() {
        let wasListening = activeDevice != nil
        activeDevice = nil
        sampleRate = 0
        audioBuffer.removeAll(keepingCapacity: true)
        micLevelPeak = 0
        micLevelPeakCount = 0
        if let audioUnit = self.audioUnit.swap(nil) {
            _ = AudioOutputUnitStop(audioUnit)
            _ = AudioUnitUninitialize(audioUnit)
            _ = AudioComponentInstanceDispose(audioUnit)
        }
        if wasListening && !paused && always { onSpeaking?(0) }
    }
    
    public func processAndDisposeAudioBuffer(_ buffer: AudioBuffer) {
        assert(queue.isCurrent())
        guard !paused, activeDevice != nil, buffer.mDataByteSize > 0 else {
            free(buffer.mData)
            return
        }
        var buffer = buffer
        
        if(sampleRate==16000){
            let initialBuffer=malloc(Int(buffer.mDataByteSize+2));
            memcpy(initialBuffer, buffer.mData, Int(buffer.mDataByteSize));
            buffer.mData=realloc(buffer.mData, Int(buffer.mDataByteSize*3))
            let values = initialBuffer!.assumingMemoryBound(to: Int16.self)
            let resampled = buffer.mData!.assumingMemoryBound(to: Int16.self)
            values[Int(buffer.mDataByteSize/2)]=values[Int(buffer.mDataByteSize/2)-1]
            for i: Int in 0 ..< Int(buffer.mDataByteSize/2) {
                resampled[i*3]=values[i]
                resampled[i*3+1]=values[i]/3+values[i+1]/3*2
                resampled[i*3+2]=values[i]/3*2+values[i+1]/3
            }
            free(initialBuffer)
            buffer.mDataByteSize*=3
        }
        
        defer {
            free(buffer.mData)
        }
        
        let millisecondsPerPacket = 60
        let encoderPacketSizeInBytes = 16000 / 1000 * millisecondsPerPacket * 2
        
        let currentEncoderPacket = malloc(encoderPacketSizeInBytes)!
        defer {
            free(currentEncoderPacket)
        }
        
        var bufferOffset = 0
        
        while true {
            var currentEncoderPacketSize = 0
            
            while currentEncoderPacketSize < encoderPacketSizeInBytes {
                if audioBuffer.count != 0 {
                    let takenBytes = min(self.audioBuffer.count, encoderPacketSizeInBytes - currentEncoderPacketSize)
                    if takenBytes != 0 {
                        self.audioBuffer.withUnsafeBytes { (bytes: UnsafePointer<Int8>) -> Void in
                            memcpy(currentEncoderPacket.advanced(by: currentEncoderPacketSize), bytes, takenBytes)
                        }
                        self.audioBuffer.replaceSubrange(0 ..< takenBytes, with: Data())
                        currentEncoderPacketSize += takenBytes
                    }
                } else if bufferOffset < Int(buffer.mDataByteSize) {
                    let takenBytes = min(Int(buffer.mDataByteSize) - bufferOffset, encoderPacketSizeInBytes - currentEncoderPacketSize)
                    if takenBytes != 0 {
                        self.audioBuffer.withUnsafeBytes { (bytes: UnsafePointer<Int8>) -> Void in
                            memcpy(currentEncoderPacket.advanced(by: currentEncoderPacketSize), buffer.mData?.advanced(by: bufferOffset), takenBytes)
                        }
                        bufferOffset += takenBytes
                        currentEncoderPacketSize += takenBytes
                    }
                } else {
                    break
                }
            }
            
            if currentEncoderPacketSize < encoderPacketSizeInBytes {
                self.audioBuffer.append(currentEncoderPacket.assumingMemoryBound(to: UInt8.self), count: currentEncoderPacketSize)
                break
            } else {
                self.processWaveformPreview(samples: currentEncoderPacket.assumingMemoryBound(to: Int16.self), count: currentEncoderPacketSize / 2)
            }
        }
    }

    private func processWaveformPreview(samples: UnsafePointer<Int16>, count: Int) {
        for i in 0 ..< count {
            var sample = samples.advanced(by: i).pointee
            if sample < 0 {
                if sample == Int16.min {
                    sample = Int16.max
                } else {
                    sample = -sample
                }
            }
            
            if self.micLevelPeak < sample {
                self.micLevelPeak = sample
            }
            self.micLevelPeakCount += 1
            
            if self.micLevelPeakCount >= 1200 {
                let level = Float(self.micLevelPeak) / 4000.0
                if always {
                    self.onSpeaking?(level)
                } else {
                    if level >= 0.4 {
                        self.stack.append(level)
                    }
                }
               
                self.micLevelPeak = 0
                self.micLevelPeakCount = 0
            }
        }
    }
    
}


public final class MicroListenerContext {
    private let contextRef: QueueLocalObject<MicroListenerContextObject>
    public init(devices: DevicesContext, deviceUID: String) {
        contextRef = .init(queue: queue, generate: {
            return MicroListenerContextObject(queue: queue, devices: devices, deviceUID: deviceUID)
        })
    }
    
    deinit {
        contextRef.syncWith({
            $0.stop()
        })
    }
    
    public func pause() {
        contextRef.syncWith {
            $0.pause()
        }
    }
    public func resume(onSpeaking: @escaping(Float)->Void, always: Bool = false) {
        contextRef.syncWith {
            $0.resume(onSpeaking: { value in
                DispatchQueue.main.async {
                    onSpeaking(value)
                }
            }, always: always)
        }
    }

}

