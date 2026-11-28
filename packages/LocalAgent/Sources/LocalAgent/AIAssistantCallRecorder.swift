import Foundation
import CoreAudio
import AudioToolbox
import AVFoundation

public enum AIAssistantCallRecorderError: Error, Equatable {
    case unsupported
    case coreAudio(String, OSStatus)
}

public struct AIAssistantCallChunk {
    public let url: URL
    public let start: Double
    public let seconds: Double
    public let speaker: String?
}

public struct AIAssistantSpeakerSegmenter {
    public static let blockSeconds = 0.1
    public static let switchBlocks = 8
    public static let me = "me"
    public static let remote = "remote"

    public private(set) var current: String?
    private var candidate: String?
    private var candidateStart = 0
    private var candidateBlocks = 0

    public init() {}

    public static func label(mic: Float, remote: Float) -> String? {
        let threshold: Float = 0.004
        guard max(mic, remote) > threshold else {
            return nil
        }
        if mic > remote * 1.5 {
            return me
        }
        if remote > mic * 1.5 {
            return self.remote
        }
        return nil
    }

    public mutating func add(_ label: String?, at position: Int) -> (position: Int, speaker: String?)? {
        guard let label, !label.isEmpty else {
            return nil
        }
        guard let current else {
            self.current = label
            return nil
        }
        if label == current {
            candidate = nil
            candidateBlocks = 0
            return nil
        }
        if candidate != label {
            candidate = label
            candidateStart = position
            candidateBlocks = 0
        }
        candidateBlocks += 1
        guard candidateBlocks >= AIAssistantSpeakerSegmenter.switchBlocks else {
            return nil
        }
        let cut = (position: candidateStart, speaker: Optional(current))
        self.current = label
        candidate = nil
        candidateBlocks = 0
        return cut
    }

    public mutating func consumed(_ count: Int) {
        candidateStart = max(0, candidateStart - count)
    }
}

public final class AIAssistantCallRecorder {
    public static let outputSampleRate: Double = 16000

    public static var isSupported: Bool {
        if #available(macOS 14.2, *) {
            return true
        }
        return false
    }

    public let directory: URL
    public let chunkSeconds: Double
    public var onChunk: ((AIAssistantCallChunk) -> Void)?
    public var usesExternalSpeakers = false

    private let queue = DispatchQueue(label: "org.telegram.ai-assistant.call-recorder")
    private var session: AnyObject?
    private var pending: [Float] = []
    private var sampleRate: Double = 48000
    private var chunkIndex = 0
    private var micEnabledValue = true
    private var externalSpeakerValue: String?
    private let lock = NSLock()
    private var segmenter = AIAssistantSpeakerSegmenter()
    private var flushedSamples = 0
    private var blockFrames = 0
    private var blockStart = 0
    private var blockMic: Float = 0
    private var blockRemote: Float = 0

    public init(directory: URL, chunkSeconds: Double = 120) {
        self.directory = directory
        self.chunkSeconds = chunkSeconds
    }

    public var micEnabled: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return micEnabledValue
        }
        set {
            lock.lock()
            micEnabledValue = newValue
            lock.unlock()
        }
    }

    public var externalSpeaker: String? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return externalSpeakerValue
        }
        set {
            lock.lock()
            externalSpeakerValue = newValue
            lock.unlock()
        }
    }

    public func start() throws {
        guard #available(macOS 14.2, *) else {
            throw AIAssistantCallRecorderError.unsupported
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let session = try TapSession(queue: queue) { [weak self] buffers, tapIndex in
            self?.consume(buffers, tapIndex: tapIndex)
        }
        sampleRate = session.sampleRate
        self.session = session
        try session.start()
    }

    public func stop() {
        guard #available(macOS 14.2, *), let session = session as? TapSession else {
            return
        }
        session.stop()
        self.session = nil
        queue.sync {
            self.flush(final: true)
        }
    }

    private func consume(_ buffers: UnsafeMutableAudioBufferListPointer, tapIndex: Int) {
        let micEnabled = self.micEnabled
        var frames = 0
        var used: [(UnsafeMutablePointer<Float>, Int, Bool)] = []
        for (index, buffer) in buffers.enumerated() {
            guard let data = buffer.mData, buffer.mNumberChannels > 0, index == tapIndex || micEnabled else {
                continue
            }
            let channels = Int(buffer.mNumberChannels)
            let count = Int(buffer.mDataByteSize) / (MemoryLayout<Float>.size * channels)
            frames = max(frames, count)
            used.append((data.assumingMemoryBound(to: Float.self), channels, index == tapIndex))
        }
        guard frames > 0 else {
            return
        }
        var mixed = [Float](repeating: 0, count: frames)
        var micEnergy: Float = 0
        var remoteEnergy: Float = 0
        for (samples, channels, isRemote) in used {
            for frame in 0 ..< frames {
                var sum: Float = 0
                for channel in 0 ..< channels {
                    sum += samples[frame * channels + channel]
                }
                let value = sum / Float(channels)
                mixed[frame] += value
                if isRemote {
                    remoteEnergy += value * value
                } else {
                    micEnergy += value * value
                }
            }
        }
        pending.append(contentsOf: mixed)
        blockMic += micEnergy
        blockRemote += remoteEnergy
        blockFrames += frames
        let blockSize = Int(sampleRate * AIAssistantSpeakerSegmenter.blockSeconds)
        if blockFrames >= blockSize {
            let label = usesExternalSpeakers ? externalSpeaker : AIAssistantSpeakerSegmenter.label(mic: (blockMic / Float(blockFrames)).squareRoot(), remote: (blockRemote / Float(blockFrames)).squareRoot())
            if let cut = segmenter.add(label, at: blockStart) {
                flush(upTo: cut.position, speaker: cut.speaker, final: false)
            }
            blockStart = pending.count
            blockFrames = 0
            blockMic = 0
            blockRemote = 0
        }
        if Double(pending.count) >= chunkSeconds * sampleRate {
            flush(upTo: pending.count, speaker: segmenter.current, final: false)
        }
    }

    private func flush(final: Bool) {
        flush(upTo: pending.count, speaker: segmenter.current, final: final)
    }

    private func flush(upTo position: Int, speaker: String?, final: Bool) {
        let position = min(position, pending.count)
        guard position > 0 else {
            return
        }
        let samples = Array(pending[0 ..< position])
        pending.removeFirst(position)
        blockStart = max(0, blockStart - position)
        segmenter.consumed(position)
        let start = Double(flushedSamples) / sampleRate
        flushedSamples += position
        let seconds = Double(samples.count) / sampleRate
        guard seconds >= 0.6, AIAssistantCallRecorder.hasSpeech(samples), let data = AIAssistantCallRecorder.wav(samples, sampleRate: sampleRate) else {
            return
        }
        chunkIndex += 1
        let url = directory.appendingPathComponent(String(format: "chunk-%04d.wav", chunkIndex))
        guard (try? data.write(to: url, options: .atomic)) != nil else {
            return
        }
        onChunk?(AIAssistantCallChunk(url: url, start: start, seconds: seconds, speaker: speaker))
    }

    static func hasSpeech(_ samples: [Float]) -> Bool {
        guard !samples.isEmpty else {
            return false
        }
        var energy: Float = 0
        for sample in samples {
            energy += sample * sample
        }
        return (energy / Float(samples.count)).squareRoot() > 0.002
    }

    static func wav(_ samples: [Float], sampleRate: Double) -> Data? {
        let ratio = sampleRate / outputSampleRate
        let count = Int(Double(samples.count) / ratio)
        guard count > 0 else {
            return nil
        }
        var pcm = Data(capacity: count * 2)
        for index in 0 ..< count {
            let start = Int(Double(index) * ratio)
            let end = min(samples.count, max(start + 1, Int(Double(index + 1) * ratio)))
            var sum: Float = 0
            for position in start ..< end {
                sum += samples[position]
            }
            let value = max(-1, min(1, sum / Float(end - start)))
            var sample = Int16(value * Float(Int16.max)).littleEndian
            withUnsafeBytes(of: &sample) { pcm.append(contentsOf: $0) }
        }
        var header = Data()
        func append<T>(_ value: T) {
            var value = value
            withUnsafeBytes(of: &value) { header.append(contentsOf: $0) }
        }
        header.append(contentsOf: Array("RIFF".utf8))
        append(UInt32(36 + pcm.count).littleEndian)
        header.append(contentsOf: Array("WAVEfmt ".utf8))
        append(UInt32(16).littleEndian)
        append(UInt16(1).littleEndian)
        append(UInt16(1).littleEndian)
        append(UInt32(outputSampleRate).littleEndian)
        append(UInt32(outputSampleRate * 2).littleEndian)
        append(UInt16(2).littleEndian)
        append(UInt16(16).littleEndian)
        header.append(contentsOf: Array("data".utf8))
        append(UInt32(pcm.count).littleEndian)
        return header + pcm
    }
}

@available(macOS 14.2, *)
private final class TapSession {
    let sampleRate: Double
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let queue: DispatchQueue
    private let consume: (UnsafeMutableAudioBufferListPointer, Int) -> Void
    private var tapIndex = 0

    init(queue: DispatchQueue, consume: @escaping (UnsafeMutableAudioBufferListPointer, Int) -> Void) throws {
        self.queue = queue
        self.consume = consume
        let process = try TapSession.processObject(pid: getpid())
        let description = CATapDescription(stereoMixdownOfProcesses: [process])
        description.uuid = UUID()
        description.muteBehavior = .unmuted
        description.isPrivate = true
        description.name = "Telegram AI call listener"
        var tap = AudioObjectID(kAudioObjectUnknown)
        try TapSession.check(AudioHardwareCreateProcessTap(description, &tap), "create the process tap")
        tapID = tap

        let outputUID = try TapSession.defaultDeviceUID(kAudioHardwarePropertyDefaultSystemOutputDevice)
        let inputUID = try? TapSession.defaultDeviceUID(kAudioHardwarePropertyDefaultInputDevice)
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
            consume(UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)), tapIndex)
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
            throw AIAssistantCallRecorderError.coreAudio(what, status)
        }
    }

    static func processObject(pid: pid_t) throws -> AudioObjectID {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var pid = pid
        var object = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        try check(AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object), "find Telegram's audio process")
        guard object != kAudioObjectUnknown else {
            throw AIAssistantCallRecorderError.coreAudio("find Telegram's audio process", -1)
        }
        return object
    }

    static func read<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ initial: T) throws -> T {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        try check(AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value), "read an audio property")
        return value
    }

    static func defaultDeviceUID(_ selector: AudioObjectPropertySelector) throws -> String {
        let device = try read(AudioObjectID(kAudioObjectSystemObject), selector, AudioObjectID(kAudioObjectUnknown))
        guard device != kAudioObjectUnknown else {
            throw AIAssistantCallRecorderError.coreAudio("find the audio device", -1)
        }
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceUID, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var uid: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        try check(AudioObjectGetPropertyData(device, &address, 0, nil, &size, &uid), "read the device id")
        guard let value = uid?.takeRetainedValue() else {
            throw AIAssistantCallRecorderError.coreAudio("read the device id", -1)
        }
        return value as String
    }

    static func inputStreamCount(_ device: AudioObjectID) -> Int {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioObjectPropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr else {
            return 0
        }
        return Int(size) / MemoryLayout<AudioStreamID>.size
    }
}
