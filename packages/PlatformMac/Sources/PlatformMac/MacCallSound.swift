import Foundation
import CoreAudio
import AudioToolbox
import AVFoundation
import PlatformServices

final class MacCallSound: PlatformCallSound {
    var isSupported: Bool {
        if #available(macOS 14.2, *) {
            return true
        }
        return false
    }

    func makeTap(queue: DispatchQueue, includesMicrophone: @escaping () -> Bool, handler: @escaping ([PlatformCallStream]) -> Void) throws -> PlatformCallTap {
        guard #available(macOS 14.2, *) else {
            throw PlatformCallSoundError.unsupported
        }
        return try TapSession(queue: queue) { buffers, tapIndex in
            handler(MacCallSound.streams(buffers, tapIndex: tapIndex, includesMicrophone: includesMicrophone()))
        }
    }

    static func streams(_ buffers: [AudioBuffer], tapIndex: Int, includesMicrophone: Bool) -> [PlatformCallStream] {
        return buffers.enumerated().compactMap { index, buffer in
            guard let data = buffer.mData, buffer.mNumberChannels > 0, index == tapIndex || includesMicrophone else {
                return nil
            }
            let channels = Int(buffer.mNumberChannels)
            let count = Int(buffer.mDataByteSize) / (MemoryLayout<Float>.size * channels) * channels
            var samples = [Float](repeating: 0, count: count)
            memcpy(&samples, data, count * MemoryLayout<Float>.size)
            return PlatformCallStream(samples: samples, channels: channels, isRemote: index == tapIndex)
        }
    }
}

@available(macOS 14.2, *)
private final class TapSession: PlatformCallTap {
    let sampleRate: Double
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let queue: DispatchQueue
    private let consume: ([AudioBuffer], Int) -> Void
    private var tapIndex = 0

    init(queue: DispatchQueue, consume: @escaping ([AudioBuffer], Int) -> Void) throws {
        self.queue = queue
        self.consume = consume
        let process = try TapSession.processObject(pid: getpid())
        let outputUID = try TapSession.uniqueID(kAudioHardwarePropertyDefaultSystemOutputDevice)
        let inputUID = try? TapSession.uniqueID(kAudioHardwarePropertyDefaultInputDevice)
        let description = CATapDescription(stereoMixdownOfProcesses: [process])
        description.uuid = UUID()
        description.muteBehavior = .unmuted
        description.isPrivate = true
        description.name = "Telegram AI call listener"
        var tap = AudioObjectID(kAudioObjectUnknown)
        try TapSession.check(AudioHardwareCreateProcessTap(description, &tap), "create the process tap")
        tapID = tap

        var subdevices: [[String: Any]] = [[kAudioSubDeviceUIDKey: outputUID]]
        if let inputUID, inputUID != outputUID {
            subdevices.append([kAudioSubDeviceUIDKey: inputUID])
        }
        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Telegram AI Call Listener",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: subdevices,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: description.uuid.uuidString]],
        ]
        var device = AudioObjectID(kAudioObjectUnknown)
        do {
            try TapSession.check(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &device), "create the aggregate device")
        } catch {
            AudioHardwareDestroyProcessTap(tap)
            throw error
        }
        aggregateID = device
        sampleRate = (try? TapSession.read(device, kAudioDevicePropertyNominalSampleRate, Float64(0))) ?? 48000
        tapIndex = max(0, TapSession.inputStreamCount(device) - 1)
    }

    func start() throws {
        let consume = self.consume
        let tapIndex = self.tapIndex
        var proc: AudioDeviceIOProcID?
        try TapSession.check(AudioDeviceCreateIOProcIDWithBlock(&proc, aggregateID, queue) { _, input, _, _, _ in
            consume(Array(UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))), tapIndex)
        }, "create the audio callback")
        procID = proc
        try TapSession.check(AudioDeviceStart(aggregateID, proc), "start recording")
    }

    func stop() {
        if let procID {
            AudioDeviceStop(aggregateID, procID)
            AudioDeviceDestroyIOProcID(aggregateID, procID)
            self.procID = nil
        }
        if aggregateID != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregateID)
            aggregateID = AudioObjectID(kAudioObjectUnknown)
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
    }

    deinit {
        stop()
    }

    static func check(_ status: OSStatus, _ what: String) throws {
        guard status == noErr else {
            throw PlatformCallSoundError.coreAudio(what, status)
        }
    }

    static func processObject(pid: pid_t) throws -> AudioObjectID {
        var address = MacAudioObject.address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        var pid = pid
        var object = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        try check(AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object), "find Telegram's audio process")
        guard object != kAudioObjectUnknown else {
            throw PlatformCallSoundError.coreAudio("find Telegram's audio process", -1)
        }
        return object
    }

    static func read<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ initial: T) throws -> T {
        var address = MacAudioObject.address(selector)
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        try check(AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value), "read an audio property")
        return value
    }

    static func uniqueID(_ selector: AudioObjectPropertySelector) throws -> String {
        guard let identifier = MacAudioObject.defaultDevice(selector).map(MacAudioObject.uniqueID), !identifier.isEmpty else {
            throw PlatformCallSoundError.coreAudio("find the audio device", -1)
        }
        return identifier
    }

    static func inputStreamCount(_ device: AudioObjectID) -> Int {
        var address = MacAudioObject.address(kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr else {
            return 0
        }
        return Int(size) / MemoryLayout<AudioStreamID>.size
    }
}
