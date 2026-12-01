import AVFoundation
import HarnessObjC
import CoreAudio
import Foundation
import IOKit
import os

public enum DictationLevels {
    public static let windowSamples = 480
    public static let blockSamples = 160

    public static func loudestWindowDBFS(_ samples: ArraySlice<Float>) -> Float {
        var loudest: Double = 0
        var start = samples.startIndex
        while start < samples.endIndex {
            let end = min(start + windowSamples, samples.endIndex)
            let window = samples[start..<end]
            let count = Double(window.count)
            let mean = window.reduce(0) { $0 + Double($1) } / count
            let variance = window.reduce(0) { $0 + (Double($1) - mean) * (Double($1) - mean) } / count
            loudest = max(loudest, variance.squareRoot())
            start = end
        }
        return Float(20 * log10(max(loudest, 1e-6)))
    }

    public static func loudestWindowDBFS(_ samples: [Float]) -> Float {
        loudestWindowDBFS(samples[...])
    }

    public static let voicedAboveFloor: Float = 8
    public static let voicedMinimumDBFS: Float = -60

    public static func voicedSeconds(_ samples: ArraySlice<Float>) -> Double {
        var levels: [Float] = []
        var start = samples.startIndex
        while start + windowSamples <= samples.endIndex {
            let window = samples[start..<(start + windowSamples)]
            let mean = window.reduce(0) { $0 + Double($1) } / Double(windowSamples)
            let variance = window.reduce(0) { $0 + (Double($1) - mean) * (Double($1) - mean) } / Double(windowSamples)
            levels.append(Float(20 * log10(max(variance.squareRoot(), 1e-6))))
            start += windowSamples
        }
        guard !levels.isEmpty else {
            return 0
        }
        let floor = levels.sorted()[levels.count / 5]
        let threshold = max(floor + voicedAboveFloor, voicedMinimumDBFS)
        let voiced = levels.filter { $0 >= threshold }.count
        return Double(voiced * windowSamples) / DictationAudioFormat.sampleRate
    }

    public static func dbfs(_ value: Float) -> Float {
        20 * log10(max(value, 1e-6))
    }

    public static func blocks(_ samples: [Float], size: Int = blockSamples) -> [(rms: Float, peak: Float)] {
        stride(from: 0, to: samples.count, by: size).map { start in
            let block = samples[start..<min(start + size, samples.count)]
            var squares: Float = 0
            var peak: Float = 0
            for sample in block {
                squares += sample * sample
                peak = max(peak, abs(sample))
            }
            return ((squares / Float(block.count)).squareRoot(), peak)
        }
    }
}

public struct DictationMeterReading: Equatable, Sendable {
    public var rms: Float
    public var peak: Float
    public var at: UInt64

    public var rmsDBFS: Float {
        DictationLevels.dbfs(rms)
    }

    public var peakDBFS: Float {
        DictationLevels.dbfs(peak)
    }
}

public final class DictationMeter: @unchecked Sendable {
    public static let freshness = 250 * DictationClock.millisecond
    private let lock = OSAllocatedUnfairLock<DictationMeterReading?>(initialState: nil)

    public init() {
    }

    public func publish(_ reading: DictationMeterReading) {
        lock.withLock { $0 = reading }
    }

    public func reading(now: UInt64) -> DictationMeterReading? {
        lock.withLock { reading in
            guard let reading, DictationClock.saturating(now, since: reading.at) <= Self.freshness else {
                return nil
            }
            return reading
        }
    }

    public func ingest(_ samples: [Float], endingAt end: UInt64) {
        let blocks = DictationLevels.blocks(samples)
        guard let last = blocks.last else {
            return
        }
        publish(DictationMeterReading(rms: last.rms, peak: last.peak, at: end))
    }
}

public struct DictationAudioRing {
    public static let defaultCapacity = 10 * Int(DictationAudioFormat.sampleRate)
    public static let maximumGap = 2 * DictationClock.second

    public let capacity: Int
    private var storage: [Float]
    private var head = 0
    public private(set) var count = 0
    public private(set) var endTime: UInt64?
    public private(set) var lastGap: UInt64 = 0

    public init(capacity: Int = defaultCapacity) {
        self.capacity = capacity
        storage = [Float](repeating: 0, count: capacity)
    }

    public var startTime: UInt64? {
        endTime.map { DictationClock.saturating($0, since: DictationAudioFormat.nanoseconds(samples: count)) }
    }

    public mutating func reset() {
        head = 0
        count = 0
        endTime = nil
    }

    @discardableResult
    public mutating func append(_ samples: [Float], at start: UInt64) -> Bool {
        var gapless = true
        lastGap = 0
        if let end = endTime {
            if start > end {
                let gap = start - end
                lastGap = gap
                if gap > Self.maximumGap {
                    reset()
                    gapless = false
                } else {
                    write([Float](repeating: 0, count: DictationAudioFormat.samples(nanoseconds: gap)))
                }
            } else {
                let overlap = min(DictationAudioFormat.samples(nanoseconds: end - start), samples.count)
                write(Array(samples[overlap...]))
                endTime = max(end, start + DictationAudioFormat.nanoseconds(samples: samples.count))
                return true
            }
        }
        write(samples)
        endTime = start + DictationAudioFormat.nanoseconds(samples: samples.count)
        return gapless
    }

    private mutating func write(_ samples: [Float]) {
        guard !samples.isEmpty else {
            return
        }
        let slice = samples.count > capacity ? Array(samples.suffix(capacity)) : samples
        for sample in slice {
            storage[(head + count) % capacity] = sample
            if count == capacity {
                head = (head + 1) % capacity
            } else {
                count += 1
            }
        }
    }

    public func samples(from time: UInt64) -> (start: UInt64, samples: [Float]) {
        guard let start = startTime else {
            return (time, [])
        }
        let skip = time > start ? min(DictationAudioFormat.samples(nanoseconds: time - start), count) : 0
        var result: [Float] = []
        result.reserveCapacity(count - skip)
        for index in skip..<count {
            result.append(storage[(head + index) % capacity])
        }
        return (start + DictationAudioFormat.nanoseconds(samples: skip), result)
    }
}

public struct DictationClip: Equatable, Sendable {
    public var id: UInt64
    public var start: UInt64
    public var samples: [Float]
    public var tailSamples: Int

    public var released: ArraySlice<Float> {
        samples[..<max(samples.count - tailSamples, 0)]
    }

    public var stats: DictationClipStats {
        DictationClipStats(samples: samples.count, loudestDBFS: released.isEmpty ? -120 : DictationLevels.loudestWindowDBFS(released), voicedSeconds: DictationLevels.voicedSeconds(released))
    }

    public static func wav(_ samples: [Float], sampleRate: Int = Int(DictationAudioFormat.sampleRate)) -> Data {
        var data = Data(capacity: 44 + samples.count * 2)
        func put<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        let bytes = UInt32(samples.count * 2)
        data.append(contentsOf: Array("RIFF".utf8))
        put(UInt32(36) + bytes)
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        put(UInt32(16))
        put(UInt16(1))
        put(UInt16(1))
        put(UInt32(sampleRate))
        put(UInt32(sampleRate * 2))
        put(UInt16(2))
        put(UInt16(16))
        data.append(contentsOf: Array("data".utf8))
        put(bytes)
        for sample in samples {
            put(Int16((max(-1, min(1, sample)) * 32767).rounded()))
        }
        return data
    }
}

public enum DictationClipEvent: Equatable, Sendable {
    case samples(UInt64, [Float])
    case finished(DictationClip)
    case failed(UInt64)
}

public struct DictationClipRecorder {
    public static let tailGap = 250 * DictationClock.millisecond

    struct Active {
        var start: UInt64
        var samples: [Float]
        var through: UInt64?
        var deadline: UInt64?
        var releasedAt: UInt64?
    }

    public private(set) var ring: DictationAudioRing
    private var active: [UInt64: Active] = [:]

    public init(ring: DictationAudioRing = DictationAudioRing()) {
        self.ring = ring
    }

    public var activeIDs: [UInt64] {
        active.keys.sorted()
    }

    public mutating func reset() {
        ring.reset()
    }

    public mutating func begin(_ id: UInt64, from time: UInt64) -> [Float] {
        let (start, samples) = ring.samples(from: time)
        active[id] = Active(start: start, samples: samples)
        return samples
    }

    public mutating func cancel(_ id: UInt64) {
        active[id] = nil
    }

    public func samples(_ id: UInt64) -> [Float] {
        active[id]?.samples ?? []
    }

    public mutating func finish(_ id: UInt64, releasedAt: UInt64, through: UInt64, deadline: UInt64) -> DictationClipEvent? {
        guard var clip = active[id] else {
            return nil
        }
        clip.releasedAt = releasedAt
        clip.through = through
        clip.deadline = deadline
        active[id] = clip
        return complete(id, now: ring.endTime ?? 0)
    }

    public mutating func ingest(_ samples: [Float], at start: UInt64) -> [DictationClipEvent] {
        let end = ring.endTime
        let gapless = ring.append(samples, at: start)
        let gap = ring.lastGap
        var events: [DictationClipEvent] = []
        for id in active.keys.sorted() {
            guard var clip = active[id] else {
                continue
            }
            if !gapless {
                if clip.through != nil, let event = complete(id, now: start, force: true) {
                    events.append(event)
                } else {
                    active[id] = nil
                    events.append(.failed(id))
                }
                continue
            }
            if clip.through != nil, gap > Self.tailGap, let event = complete(id, now: start, force: true) {
                events.append(event)
                continue
            }
            if clip.samples.isEmpty && end == nil {
                clip.start = start
            }
            var fresh = samples
            if let end, start > end {
                fresh = [Float](repeating: 0, count: DictationAudioFormat.samples(nanoseconds: start - end)) + samples
            } else if let end, start < end {
                fresh = Array(samples.dropFirst(min(DictationAudioFormat.samples(nanoseconds: end - start), samples.count)))
            }
            clip.samples += fresh
            active[id] = clip
            if !fresh.isEmpty {
                events.append(.samples(id, fresh))
            }
            if let event = complete(id, now: ring.endTime ?? start) {
                events.append(event)
            }
        }
        return events
    }

    public mutating func expire(now: UInt64) -> [DictationClipEvent] {
        active.keys.sorted().compactMap { complete($0, now: now, expired: true) }
    }

    private mutating func complete(_ id: UInt64, now: UInt64, expired: Bool = false, force: Bool = false) -> DictationClipEvent? {
        guard let clip = active[id], let through = clip.through, let deadline = clip.deadline else {
            return nil
        }
        let recordedThrough = clip.start + DictationAudioFormat.nanoseconds(samples: clip.samples.count)
        guard force || recordedThrough >= through || (expired && now >= deadline) else {
            return nil
        }
        active[id] = nil
        let keep = min(DictationAudioFormat.samples(nanoseconds: DictationClock.saturating(through, since: clip.start)), clip.samples.count)
        let samples = Array(clip.samples.prefix(keep))
        let released = min(DictationAudioFormat.samples(nanoseconds: DictationClock.saturating(clip.releasedAt ?? through, since: clip.start)), samples.count)
        let tail = samples.count - released
        return .finished(DictationClip(id: id, start: clip.start, samples: samples, tailSamples: tail))
    }
}

public final class DictationResampler {
    public let inputFormat: AVAudioFormat
    public static let canonical = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: DictationAudioFormat.sampleRate, channels: 1, interleaved: false)!
    private let monoFormat: AVAudioFormat
    private let converter: AVAudioConverter?

    public init?(input: AVAudioFormat) {
        guard input.sampleRate > 0, input.channelCount > 0, let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: input.sampleRate, channels: 1, interleaved: false) else {
            return nil
        }
        inputFormat = input
        monoFormat = mono
        if input.sampleRate == DictationAudioFormat.sampleRate {
            converter = nil
        } else {
            guard let converter = AVAudioConverter(from: mono, to: Self.canonical) else {
                return nil
            }
            self.converter = converter
        }
    }

    public static func downmix(_ buffer: AVAudioPCMBuffer) -> [Float] {
        let frames = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        guard frames > 0, channels > 0 else {
            return []
        }
        var mono = [Float](repeating: 0, count: frames)
        if let data = buffer.floatChannelData {
            let interleaved = buffer.format.isInterleaved
            for channel in 0..<channels {
                for frame in 0..<frames {
                    mono[frame] += interleaved ? data[0][frame * channels + channel] : data[channel][frame]
                }
            }
        } else if let data = buffer.int16ChannelData {
            let interleaved = buffer.format.isInterleaved
            for channel in 0..<channels {
                for frame in 0..<frames {
                    mono[frame] += Float(interleaved ? data[0][frame * channels + channel] : data[channel][frame]) / 32768
                }
            }
        } else {
            return []
        }
        if channels > 1 {
            let scale = 1 / Float(channels)
            for frame in 0..<frames {
                mono[frame] *= scale
            }
        }
        return mono
    }

    public func convert(_ buffer: AVAudioPCMBuffer) -> [Float] {
        convert(mono: Self.downmix(buffer))
    }

    public func convert(mono samples: [Float]) -> [Float] {
        guard !samples.isEmpty else {
            return []
        }
        guard let converter else {
            return samples
        }
        guard let input = AVAudioPCMBuffer(pcmFormat: monoFormat, frameCapacity: AVAudioFrameCount(samples.count)), let channel = input.floatChannelData?[0] else {
            return []
        }
        input.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
        let capacity = AVAudioFrameCount((Double(samples.count) * DictationAudioFormat.sampleRate / monoFormat.sampleRate).rounded(.up)) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: Self.canonical, frameCapacity: capacity) else {
            return []
        }
        var supplied = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if supplied {
                status.pointee = .noDataNow
                return nil
            }
            supplied = true
            status.pointee = .haveData
            return input
        }
        guard error == nil, let data = output.floatChannelData?[0] else {
            return []
        }
        return Array(UnsafeBufferPointer(start: data, count: Int(output.frameLength)))
    }
}

public struct DictationInputDevice: Equatable, Sendable {
    public enum Transport: Equatable, Sendable {
        case builtIn
        case bluetooth
        case usb
        case virtual
        case other
    }

    public var id: AudioDeviceID
    public var uid: String
    public var name: String
    public var transport: Transport

    public init(id: AudioDeviceID, uid: String, name: String, transport: Transport) {
        self.id = id
        self.uid = uid
        self.name = name
        self.transport = transport
    }

    public static func choose(_ devices: [DictationInputDevice], defaultID: AudioDeviceID?, preferredUID: String?, avoidBluetooth: Bool, lidClosed: Bool) -> DictationInputDevice? {
        pick(devices, defaultID: defaultID, preferredUID: preferredUID, avoidBluetooth: avoidBluetooth, lidClosed: lidClosed)?.device
    }

    public static func pick(_ devices: [DictationInputDevice], defaultID: AudioDeviceID?, preferredUID: String?, avoidBluetooth: Bool, lidClosed: Bool) -> (device: DictationInputDevice, reason: String)? {
        if let preferredUID, let picked = devices.first(where: { $0.uid == preferredUID }) {
            return (picked, "picked in settings")
        }
        let isDefault = devices.contains { $0.id == defaultID }
        guard let current = devices.first(where: { $0.id == defaultID }) ?? devices.first else {
            return nil
        }
        let reason = preferredUID == nil ? (isDefault ? "system default" : "first input") : (isDefault ? "system default, the picked one is missing" : "first input, the picked one is missing")
        guard avoidBluetooth, current.transport == .bluetooth else {
            return (current, reason)
        }
        if !lidClosed, let builtIn = devices.first(where: { $0.transport == .builtIn }) {
            return (builtIn, "built-in instead of Bluetooth")
        }
        if let wired = devices.first(where: { $0.transport == .usb || $0.transport == .other }) {
            return (wired, "wired instead of Bluetooth")
        }
        return (current, reason)
    }
}

public enum DictationAudioDevices {
    static func uint32(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0) }
        guard status == noErr, let value else {
            return nil
        }
        return value.takeRetainedValue() as String
    }

    public static var defaultInput: AudioDeviceID? {
        uint32(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultInputDevice).flatMap { $0 == 0 ? nil : $0 }
    }

    public static func inputs() -> [DictationInputDevice] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else {
            return []
        }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else {
            return []
        }
        return ids.compactMap { id in
            var streams = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
            var streamSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &streamSize) == noErr, streamSize > 0, let uid = string(id, kAudioDevicePropertyDeviceUID) else {
                return nil
            }
            return DictationInputDevice(id: id, uid: uid, name: string(id, kAudioObjectPropertyName) ?? uid, transport: Self.transport(uint32(id, kAudioDevicePropertyTransportType) ?? 0))
        }
    }

    static func transport(_ value: UInt32) -> DictationInputDevice.Transport {
        switch value {
        case kAudioDeviceTransportTypeBuiltIn:
            return .builtIn
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            return .bluetooth
        case kAudioDeviceTransportTypeUSB:
            return .usb
        case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeAutoAggregate:
            return .virtual
        default:
            return .other
        }
    }

    public static var lidClosed: Bool {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else {
            return false
        }
        defer { IOObjectRelease(root) }
        let value = IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        return (value as? Bool) ?? false
    }
}


public struct DictationInputFormat: Equatable, Sendable, CustomStringConvertible {
    public var sampleRate: Double
    public var channels: UInt32

    public init(sampleRate: Double, channels: UInt32) {
        self.sampleRate = sampleRate
        self.channels = channels
    }

    public init(_ format: AVAudioFormat) {
        self.init(sampleRate: format.sampleRate, channels: format.channelCount)
    }

    public var isUsable: Bool {
        sampleRate > 0 && channels > 0
    }

    public var description: String {
        "\(Int(sampleRate)) Hz \(channels) ch"
    }
}

public enum DictationConfigurationDecision: Equatable, Sendable {
    case ignore(String)
    case restart(after: UInt64)
    case rebuild(String)
}

public enum DictationMicrophonePolicy {
    public static func tapFormat(output: DictationInputFormat, hardware: DictationInputFormat) -> DictationInputFormat {
        guard hardware.isUsable, output.sampleRate != hardware.sampleRate || !output.isUsable else {
            return output
        }
        return hardware
    }

    public static let settle = DictationClock.second
    public static let firstRetry = 250 * DictationClock.millisecond
    public static let maximumRetry = 2 * DictationClock.second
    public static let restartWindow = 10 * DictationClock.second
    public static let failuresBeforeRebuild = 5
    public static let loggedGap = 50 * DictationClock.millisecond
    public static let gapLogInterval = 2 * DictationClock.second

    public static func backoff(recentRestarts: Int) -> UInt64 {
        guard recentRestarts > 0 else {
            return 0
        }
        return min(firstRetry << UInt64(min(recentRestarts - 1, 8)), maximumRetry)
    }

    public static func failures(previous: Int, engineRunning: Bool, sinceStart: UInt64) -> Int {
        if sinceStart >= settle {
            return 0
        }
        return engineRunning ? previous : previous + 1
    }

    public static func recentRestarts(_ times: [UInt64], now: UInt64) -> Int {
        times.filter { DictationClock.saturating(now, since: $0) < restartWindow }.count
    }

    public static func decide(engineRunning: Bool, format: DictationInputFormat?, startedFormat: DictationInputFormat?, chosenUID: String?, currentUID: String?, sinceStart: UInt64, recentRestarts: Int, failures: Int) -> DictationConfigurationDecision {
        if let chosenUID, let currentUID, chosenUID != currentUID {
            return .rebuild("the chosen input changed")
        }
        if !engineRunning {
            if failures >= failuresBeforeRebuild {
                return .rebuild("\(failures) restarts failed")
            }
            return .restart(after: backoff(recentRestarts: recentRestarts))
        }
        if sinceStart < settle {
            return .ignore("it came within 1 s of our own start")
        }
        if format == startedFormat {
            return .ignore("the engine still runs with the same format and device")
        }
        return .restart(after: backoff(recentRestarts: recentRestarts))
    }
}

public struct DictationMicrophoneStats: Equatable, Sendable {
    public var running = false
    public var device: String?
    public var format: String?
    public var starts = 0
    public var restarts = 0
    public var rebuilds = 0
    public var configChanges = 0
    public var gaps = 0

    public init() {
    }
}

public final class DictationMicrophone: @unchecked Sendable {
    public static let tapFrames: AVAudioFrameCount = 1024

    public let queue = DispatchQueue(label: "org.telegram.agent-harness.dictation.audio", qos: .userInitiated)
    public let meter = DictationMeter()
    public var onSamples: (([Float], UInt64) -> Void)?
    public var onRebuildNeeded: (() -> Void)?
    public var onGaveUp: ((String) -> Void)?
    private var gaveUp = false
    static let maxRestartFailures = 20

    static func rebuildDelay(failures: Int) -> UInt64 {
        let seconds = min(2, 0.25 * Double(max(1, failures)))
        return UInt64(seconds * 1_000_000_000)
    }
    public var onDevicesChanged: (() -> Void)?
    public var log: ((String) -> Void)?
    public var isCapturing: () -> Bool = { false }
    private let statsLock = OSAllocatedUnfairLock(initialState: DictationMicrophoneStats())
    private var engine: AVAudioEngine?
    private var resampler: DictationResampler?
    private var observer: NSObjectProtocol?
    private var tapInstalled = false
    private var wanted = false
    private var preferredUID: String?
    private var avoidBluetooth = true
    private var startedAt: UInt64 = 0
    private var startedFormat: DictationInputFormat?
    private var startedUID: String?
    private var restartTimes: [UInt64] = []
    private var failures = 0
    private var restartGeneration = 0
    private var restartPending = false
    private var muted = false
    private var expectedNext: UInt64?
    private var lastGapLog: UInt64 = 0
    private var unloggedGaps = 0
    private var deviceListeners: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []

    public init() {
    }

    deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
        for (address, block) in deviceListeners {
            var address = address
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, block)
        }
    }

    public var isRunning: Bool {
        statsLock.withLock { $0.running }
    }

    public var stats: DictationMicrophoneStats {
        statsLock.withLock { $0 }
    }

    public func start(preferredUID: String?, avoidBluetooth: Bool) throws {
        dispatchPrecondition(condition: .onQueue(queue))
        self.preferredUID = preferredUID
        self.avoidBluetooth = avoidBluetooth
        gaveUp = false
        listenForDevices()
        if wanted, engine?.isRunning == true, tapInstalled {
            return
        }
        let engine = engine ?? makeEngine()
        halt(engine)
        wanted = true
        do {
            try open(engine, restart: false)
        } catch {
            wanted = false
            throw error
        }
    }

    public func prepare() {
        dispatchPrecondition(condition: .onQueue(queue))
        let engine = engine ?? makeEngine()
        let shape = DictationInputFormat(engine.inputNode.outputFormat(forBus: 0))
        guard shape.isUsable else {
            log?("dictation microphone not prepared: the input has no usable format (\(shape))")
            return
        }
        do {
            try HarnessObjC.catching { engine.prepare() }
        } catch {
            log?("dictation microphone not prepared: \(HarnessMessage.diagnostic(error))")
            rebuild(reason: "the engine refused to prepare")
        }
    }

    public func stop(reason: String = "no session needs it") {
        dispatchPrecondition(condition: .onQueue(queue))
        let was = wanted || engine?.isRunning == true
        wanted = false
        restartGeneration += 1
        restartPending = false
        expectedNext = nil
        guard let engine else {
            return
        }
        halt(engine)
        statsLock.withLock { $0.running = false }
        if was {
            log?("dictation microphone stopped: \(reason)")
        }
    }

    public func rebuild(reason: String = "rebuild") {
        dispatchPrecondition(condition: .onQueue(queue))
        stop(reason: reason)
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
        observer = nil
        engine = nil
        resampler = nil
        startedUID = nil
        startedFormat = nil
        failures = 0
        statsLock.withLock { $0.rebuilds += 1 }
    }

    public func needsRebuild(preferredUID: String?, avoidBluetooth: Bool) -> Bool {
        dispatchPrecondition(condition: .onQueue(queue))
        self.preferredUID = preferredUID
        self.avoidBluetooth = avoidBluetooth
        guard let engine, wanted, engine.isRunning, let startedUID else {
            return true
        }
        return chosen()?.device.uid != startedUID
    }

    public func setMuted(_ value: Bool) {
        dispatchPrecondition(condition: .onQueue(queue))
        muted = value
        expectedNext = nil
    }

    public func feed(_ samples: [Float], at host: UInt64) {
        dispatchPrecondition(condition: .onQueue(queue))
        publish(samples, at: host)
    }

    private func makeEngine() -> AVAudioEngine {
        let engine = AVAudioEngine()
        self.engine = engine
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self, weak engine] _ in
            self?.queue.async {
                guard let self, let engine, self.engine === engine else {
                    return
                }
                self.configurationChanged(engine)
            }
        }
        return engine
    }

    private func halt(_ engine: AVAudioEngine) {
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        if engine.isRunning {
            engine.stop()
        }
    }

    private func chosen() -> (device: DictationInputDevice, reason: String)? {
        DictationInputDevice.pick(DictationAudioDevices.inputs(), defaultID: DictationAudioDevices.defaultInput, preferredUID: preferredUID, avoidBluetooth: avoidBluetooth, lidClosed: DictationAudioDevices.lidClosed)
    }

    private func currentDevice(_ engine: AVAudioEngine) -> AudioDeviceID? {
        guard let unit = engine.inputNode.audioUnit else {
            return nil
        }
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioUnitGetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, &size) == noErr, id != 0 else {
            return nil
        }
        return id
    }

    private func currentUID(_ engine: AVAudioEngine) -> String? {
        currentDevice(engine).flatMap { DictationAudioDevices.string($0, kAudioDevicePropertyDeviceUID) }
    }

    private func open(_ engine: AVAudioEngine, restart: Bool) throws {
        let input = engine.inputNode
        let choice = chosen()
        var selected = ""
        if let choice, let unit = input.audioUnit {
            if currentDevice(engine) != choice.device.id {
                var id = choice.device.id
                let status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, UInt32(MemoryLayout<AudioDeviceID>.size))
                selected = status == noErr ? ", selected" : ", selecting it failed (\(status))"
            }
        }
        var format = Self.tapFormat(input)
        var shape = DictationInputFormat(format)
        guard shape.isUsable, DictationResampler(input: format) != nil else {
            log?("dictation microphone has no usable format (\(shape)) on \(choice?.device.name ?? "no input")")
            throw HarnessFailure(CoreL10n.message("dictation.error.microphoneUnavailable"))//TODOLANG
        }
        do {
            try installTap(input, format: format)
        } catch {
            log?("dictation microphone refused \(shape) on \(choice?.device.name ?? "the default input") (hardware \(DictationInputFormat(input.inputFormat(forBus: 0)))): \(HarnessMessage.diagnostic(error)); resetting the engine and retrying")
            halt(engine)
            engine.reset()
            format = Self.tapFormat(input)
            shape = DictationInputFormat(format)
            do {
                try installTap(input, format: shape.isUsable ? format : nil)
            } catch {
                log?("dictation microphone refused \(shape) again on \(choice?.device.name ?? "the default input"): \(HarnessMessage.diagnostic(error))")
                throw HarnessFailure(CoreL10n.message("dictation.error.microphoneUnavailableDetail", error.localizedDescription))//TODOLANG
            }
        }
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            tapInstalled = false
            log?("dictation microphone didn't \(restart ? "restart" : "start") on \(choice?.device.name ?? "the default input"): \(HarnessMessage.diagnostic(error))")
            throw HarnessFailure(CoreL10n.message("dictation.error.microphoneStart", error.localizedDescription))//TODOLANG
        }
        let now = DictationClock.now()
        startedAt = now
        let started = DictationInputFormat(input.outputFormat(forBus: 0))
        startedFormat = started
        startedUID = currentUID(engine) ?? choice?.device.uid
        let name = choice?.device.name ?? "the default input"
        statsLock.withLock { stats in
            stats.running = true
            stats.device = name
            stats.format = started.description
            if restart {
                stats.restarts += 1
            } else {
                stats.starts += 1
            }
        }
        log?("dictation microphone \(restart ? "restarted" : "started") on \(name) (\(choice?.reason ?? "no device list")\(selected)), \(started)")
    }

    private static func tapFormat(_ input: AVAudioInputNode) -> AVAudioFormat {
        let output = input.outputFormat(forBus: 0)
        let hardware = input.inputFormat(forBus: 0)
        let shape = DictationMicrophonePolicy.tapFormat(output: DictationInputFormat(output), hardware: DictationInputFormat(hardware))
        guard shape != DictationInputFormat(output) else {
            return output
        }
        return AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: shape.sampleRate, channels: shape.channels, interleaved: false) ?? hardware
    }

    private func installTap(_ input: AVAudioInputNode, format: AVAudioFormat?) throws {
        let queue = queue
        do {
            try HarnessObjC.catching {
                input.installTap(onBus: 0, bufferSize: Self.tapFrames, format: format) { [weak self] buffer, time in
                    let mono = DictationResampler.downmix(buffer)
                    let rate = buffer.format.sampleRate
                    let host = time.isHostTimeValid ? DictationClock.nanoseconds(hostTime: time.hostTime) : DictationClock.now()
                    queue.async {
                        self?.deliver(mono, rate: rate, at: host)
                    }
                }
            }
            tapInstalled = true
            try HarnessObjC.catching { input.engine?.prepare() }
        } catch {
            if tapInstalled {
                input.removeTap(onBus: 0)
                tapInstalled = false
            }
            throw error
        }
    }

    private func configurationChanged(_ engine: AVAudioEngine) {
        let running = engine.isRunning
        let format = DictationInputFormat(engine.inputNode.outputFormat(forBus: 0))
        let current = currentUID(engine)
        let choice = chosen()
        statsLock.withLock { stats in
            stats.configChanges += 1
            stats.running = running && wanted
        }
        let now = DictationClock.now()
        let sinceStart = DictationClock.saturating(now, since: startedAt)
        failures = DictationMicrophonePolicy.failures(previous: failures, engineRunning: running, sinceStart: sinceStart)
        let decision: DictationConfigurationDecision
        if !wanted {
            decision = .ignore("the microphone isn't in use")
        } else {
            decision = DictationMicrophonePolicy.decide(engineRunning: running, format: format, startedFormat: startedFormat, chosenUID: choice?.device.uid, currentUID: startedUID ?? current, sinceStart: sinceStart, recentRestarts: DictationMicrophonePolicy.recentRestarts(restartTimes, now: now), failures: failures)
        }
        log?("dictation microphone configuration changed: running=\(running) format=\(format) device=\(current.flatMap(Self.name) ?? "none") chosen=\(choice?.device.name ?? "none") → \(Self.describe(decision))")
        act(decision)
    }

    private func act(_ decision: DictationConfigurationDecision) {
        switch decision {
        case .ignore:
            return
        case .restart(let after):
            scheduleRestart(after: after)
        case .rebuild:
            if isCapturing(), let engine, !engine.isRunning {
                if failures >= Self.maxRestartFailures {
                    if !gaveUp {
                        gaveUp = true
                        log?("dictation microphone gave up after \(failures) failed restarts")
                        onGaveUp?(CoreL10n.tr("dictation.error.microphoneFailed")) //TODOLANG
                    }
                } else {
                    scheduleRestart(after: Self.rebuildDelay(failures: failures))
                }
            }
            onRebuildNeeded?()
        }
    }

    private func scheduleRestart(after delay: UInt64) {
        guard !restartPending else {
            return
        }
        restartPending = true
        let generation = restartGeneration
        let run = { [weak self] in
            guard let self, self.restartGeneration == generation else {
                return
            }
            self.restartPending = false
            self.restart()
        }
        if delay == 0 {
            queue.async(execute: run)
        } else {
            queue.asyncAfter(deadline: .now() + .nanoseconds(Int(delay)), execute: run)
        }
    }

    private func restart() {
        guard wanted, let engine else {
            return
        }
        if engine.isRunning, tapInstalled, DictationInputFormat(engine.inputNode.outputFormat(forBus: 0)) == startedFormat {
            return
        }
        restartTimes = restartTimes.filter { DictationClock.saturating(DictationClock.now(), since: $0) < DictationMicrophonePolicy.restartWindow } + [DictationClock.now()]
        halt(engine)
        do {
            try open(engine, restart: true)
        } catch {
            failures += 1
            statsLock.withLock { $0.running = false }
            let now = DictationClock.now()
            let decision = DictationMicrophonePolicy.decide(engineRunning: false, format: nil, startedFormat: startedFormat, chosenUID: nil, currentUID: nil, sinceStart: DictationClock.saturating(now, since: startedAt), recentRestarts: DictationMicrophonePolicy.recentRestarts(restartTimes, now: now), failures: failures)
            log?("dictation microphone restart \(failures) failed → \(Self.describe(decision))")
            act(decision)
        }
    }

    private func listenForDevices() {
        guard deviceListeners.isEmpty else {
            return
        }
        for (selector, what) in [(kAudioHardwarePropertyDefaultInputDevice, "default input changed"), (kAudioHardwarePropertyDevices, "device list changed")] {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                self?.devicesChanged(what)
            }
            if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, block) == noErr {
                deviceListeners.append((address, block))
            }
        }
    }

    private func devicesChanged(_ what: String) {
        onDevicesChanged?()
        guard wanted, let engine else {
            return
        }
        let choice = chosen()
        let current = startedUID ?? currentUID(engine)
        guard let choice, choice.device.uid != current else {
            log?("dictation microphone: \(what), still on \(choice?.device.name ?? "the default input")")
            return
        }
        log?("dictation microphone: \(what), the chosen input is now \(choice.device.name) (\(choice.reason)) → rebuild")
        act(.rebuild("the chosen input changed"))
    }

    static func name(_ uid: String) -> String? {
        DictationAudioDevices.inputs().first { $0.uid == uid }?.name ?? uid
    }

    static func describe(_ decision: DictationConfigurationDecision) -> String {
        switch decision {
        case .ignore(let why):
            return "ignored, \(why)"
        case .restart(let after):
            return after == 0 ? "restart" : "restart in \(after / DictationClock.millisecond) ms"
        case .rebuild(let why):
            return "rebuild, \(why)"
        }
    }

    private func deliver(_ mono: [Float], rate: Double, at host: UInt64) {
        guard !muted else {
            return
        }
        if resampler?.inputFormat.sampleRate != rate {
            guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false), let fresh = DictationResampler(input: format) else {
                return
            }
            if resampler != nil {
                log?("dictation microphone delivers \(Int(rate)) Hz now, resampling from that")
            }
            resampler = fresh
        }
        guard let resampler else {
            return
        }
        publish(resampler.convert(mono: mono), at: host)
    }

    private func publish(_ samples: [Float], at host: UInt64) {
        guard !samples.isEmpty else {
            return
        }
        let end = host + DictationAudioFormat.nanoseconds(samples: samples.count)
        if let expected = expectedNext, host > expected, host - expected > DictationMicrophonePolicy.loggedGap {
            noteGap(host - expected, at: host)
        }
        expectedNext = end
        meter.ingest(samples, endingAt: end)
        onSamples?(samples, host)
    }

    private func noteGap(_ gap: UInt64, at host: UInt64) {
        statsLock.withLock { $0.gaps += 1 }
        guard DictationClock.saturating(host, since: lastGapLog) >= DictationMicrophonePolicy.gapLogInterval else {
            unloggedGaps += 1
            return
        }
        lastGapLog = host
        let more = unloggedGaps > 0 ? " (\(unloggedGaps) more since the last line)" : ""
        unloggedGaps = 0
        log?("dictation microphone gap \(gap / DictationClock.millisecond) ms \(isCapturing() ? "while recording" : "while idle")\(gap > DictationAudioRing.maximumGap ? ", longer than the 2 s that is filled with silence" : "")\(more)")
    }
}
