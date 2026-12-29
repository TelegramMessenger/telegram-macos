import Foundation
import PlatformServices

public enum AudioRecordingState: Equatable {
    case paused(duration: Double)
    case recording(duration: Double, durationMediaTimestamp: Double)
    case interrupted(VoiceRecordingProblem, duration: Double)
}

public enum VoiceRecordingProblem: String {
    case microphone, microphoneDenied, failure
}

public struct VoiceWaveform: Equatable {
    public let samples: Data
    public let peak: Int32
}

public struct RecordedVoice {
    public let duration: Double
    public let waveform: VoiceWaveform?
    public let displayWaveform: VoiceWaveform?
    public let uploadId: Int64?
    public let path: String
}

public final class VoiceRecorder {
    private let queue: DispatchQueue
    private let codec: VoiceCodec
    private let devices: PlatformCaptureDevices
    private let reportLevel: (Float) -> Void
    private let reportState: (AudioRecordingState) -> Void
    private var upload: VoiceUpload?

    private var file: VoiceFile
    private var encoder: VoiceEncoder?
    private var pendingPacket: [UInt8] = []
    private var microphone: PlatformMicrophone?
    private var paused = true
    private var keptDuration: Double?

    private var waveformMeter = RecorderWaveformMeter()
    private var upsampler: RecorderPCM16Upsampler?
    private var resampler: LinearPCM16Resampler?
    private var stateTimestamp: Double?
    private var pcmTap: (id: UUID, consume: (Data) -> Void)?

    public init(path: String, queue: DispatchQueue, codec: VoiceCodec, devices: PlatformCaptureDevices, upload: VoiceUpload? = nil,
                reportLevel: @escaping (Float) -> Void, reportState: @escaping (AudioRecordingState) -> Void) {
        self.queue = queue
        self.codec = codec
        self.devices = devices
        self.upload = upload
        self.reportLevel = reportLevel
        self.reportState = reportState
        self.file = VoiceFile(path: path)
        self.encoder = codec.encoder(into: self.file)
    }

    deinit {
        self.stop()
    }

    private var duration: Double {
        return self.encoder?.duration ?? 0
    }

    public func start() {
        guard self.encoder != nil else { return self.interrupt(.failure) }
        let microphone: PlatformMicrophone
        do {
            microphone = try self.devices.startMicrophone(uniqueID: nil, on: self.queue) { [weak self] in self?.receive($0) }
        } catch {
            if self.duration > 0 { _ = self.encoder?.pause() }
            return self.interrupt(error as? PlatformMicrophoneError == .denied ? .microphoneDenied : .microphone)
        }
        self.microphone = microphone
        self.upsampler = RecorderPCM16Upsampler(sampleRate: Int32(clamping: microphone.sampleRate))
        self.resampler = microphone.sampleRate == voiceSampleRate || self.upsampler != nil ? nil : LinearPCM16Resampler(inputRate: microphone.sampleRate, outputRate: voiceSampleRate)
        self.paused = false
        self.reportState(.recording(duration: self.duration, durationMediaTimestamp: ProcessInfo.processInfo.systemUptime))
    }

    private func interrupt(_ problem: VoiceRecordingProblem) {
        self.paused = true
        self.stateTimestamp = nil
        self.reportState(.interrupted(problem, duration: self.duration))
    }

    private func reportPaused() {
        self.stateTimestamp = nil
        self.reportState(.paused(duration: self.duration))
    }

    public func stop() {
        self.paused = true
        self.microphone?.stop()
        self.microphone = nil
    }

    private func finishPCM() {
        if let tail = self.upsampler?.finish() {
            self.consumePCM(tail)
        }
    }

    public func discard() {
        self.stop()
        self.upsampler = nil
        self.upload = nil
        try? FileManager.default.removeItem(atPath: self.file.path)
    }

    public func pause() {
        guard !self.paused else {
            return
        }
        self.stop()
        self.finishPCM()
        _ = self.encoder?.pause()
        self.upload?.fileDidChangedSize(false)
        self.reportPaused()
    }

    public func resume() {
        guard self.paused, self.encoder?.resume() != false else {
            return
        }
        self.stateTimestamp = nil
        self.start()
    }

    public func finished(_ range: Range<Double>?) -> Data? {
        self.pause()
        if let range, !self.applyTrim(range) { return nil }
        let copy = temporaryVoicePath("voice_trim")
        defer { try? FileManager.default.removeItem(atPath: copy) }
        guard self.duration > 0, let encoder = self.encoder, encoder.pause(), encoder.finishedCopy(at: copy) else { return nil }
        return FileManager.default.contents(atPath: copy)
    }

    public func restore(_ kept: Data) -> Bool {
        guard self.replaceStore(with: kept), let decoder = self.codec.decoder(path: self.file.path) else { self.interrupt(.failure); return false }
        self.waveformMeter = RecorderWaveformMeter()
        var sound = [UInt8](repeating: 0, count: voiceFrameSamples * 16)
        while case let count = decoder.read(into: &sound, samples: voiceFrameSamples * 8), count > 0 {
            self.waveformMeter.consume(Array(sound.prefix(count * 2)), reportMicLevel: { _ in })
        }
        self.reportPaused()
        return true
    }

    public func applyTrim(_ range: Range<Double>) -> Bool {
        let duration = self.duration
        guard self.paused, let encoder = self.encoder, duration.isFinite, duration > 0, range.lowerBound.isFinite, range.upperBound.isFinite,
            range.lowerBound >= 0, range.lowerBound < range.upperBound, range.upperBound <= duration else {
            return false
        }
        guard range.lowerBound > 0 || range.upperBound < duration else {
            return true
        }
        guard encoder.pause() else { return false }
        let trimmedPath = temporaryVoicePath("voice_trim")
        let sourcePath = temporaryVoicePath("voice_trim_source")
        defer {
            try? FileManager.default.removeItem(atPath: trimmedPath)
            try? FileManager.default.removeItem(atPath: sourcePath)
        }
        guard encoder.finishedCopy(at: sourcePath),
            trimVoice(sourcePath, to: trimmedPath, start: range.lowerBound, end: range.upperBound, codec: self.codec),
            let trimmed = try? Data(contentsOf: URL(fileURLWithPath: trimmedPath)),
            self.replaceStore(with: trimmed) else {
            return false
        }
        self.waveformMeter.trim(from: range.lowerBound / duration, to: range.upperBound / duration)
        self.reportPaused()
        return true
    }

    private func replaceStore(with trimmed: Data) -> Bool {
        let file = VoiceFile(path: self.file.path, data: trimmed)
        guard !trimmed.isEmpty, let encoder = self.codec.encoder(continuing: file) else {
            return false
        }
        do {
            try trimmed.write(to: URL(fileURLWithPath: file.path), options: .atomic)
        } catch {
            return false
        }
        self.file = file
        self.encoder = encoder
        self.pendingPacket.removeAll()
        self.upload = nil
        return true
    }

    func receive(_ event: PlatformMicrophoneEvent) {
        guard !self.paused else { return }
        if event == .lost {
            self.pause()
            return self.interrupt(.microphone)
        }
        guard case let .sound(received) = event else { return }
        let pcm: [UInt8]
        if var resampler = self.resampler {
            pcm = resampler.resample(pcm16Bytes: received)
            self.resampler = resampler
        } else {
            pcm = self.upsampler?.resample(received) ?? received
        }
        self.consumePCM(pcm)
    }

    func consumePCM(_ pcm: [UInt8]) {
        guard !pcm.isEmpty else { return }
        var packet = self.pendingPacket
        self.pendingPacket = []
        var offset = 0
        while recorderFillEncoderPacket(&packet, from: pcm, offset: &offset) {
            _ = self.encode(packet)
            packet.removeAll(keepingCapacity: true)
        }
        self.pendingPacket = packet
    }

    private func encode(_ packet: [UInt8]) -> Bool {
        guard self.encoder?.write(packet) == true else { return false }
        self.waveformMeter.consume(packet, reportMicLevel: self.reportLevel)
        self.pcmTap?.consume(Data(packet))
        self.upload?.fileDidChangedSize(false)
        guard !self.paused else { return true }
        let timestamp = ProcessInfo.processInfo.systemUptime
        if self.stateTimestamp.map({ $0 + 0.1 < timestamp }) ?? true {
            self.stateTimestamp = timestamp
            self.reportState(.recording(duration: self.duration, durationMediaTimestamp: timestamp))
        }
        return true
    }

    public func compressedSnapshot() -> Data {
        if !self.paused {
            self.encoder?.flush()
            self.upload?.fileDidChangedSize(false)
        }
        return self.file.data
    }

    public func beginPCMTap(id: UUID, _ tap: @escaping (Data) -> Void) -> Data {
        self.upload?.stopUpdates()
        self.upload = nil
        let snapshot = self.compressedSnapshot()
        self.pcmTap = (id, tap)
        return snapshot
    }

    public func endPCMTap(id: UUID) -> Data {
        guard self.pcmTap?.id == id else { return Data() }
        self.pcmTap = nil
        var tail = Data(self.pendingPacket)
        if var upsampler = self.upsampler {
            tail.append(contentsOf: upsampler.finish())
        }
        return tail
    }

    public func takeData() -> RecordedVoice? {
        self.stop()
        self.finishPCM()
        var tail = self.pendingPacket
        self.pendingPacket = []
        guard recorderFinishEncoderPacket(&tail, write: { self.encode($0) }, end: { self.encoder?.finish() == true }) else {
            self.pendingPacket = tail
            return nil
        }
        guard self.file.store() || self.keepStoredPart() else { return nil }
        let voice = self.recorded(displays: false)
        self.upload?.fileDidChangedSize(true)
        return voice
    }

    private func keepStoredPart() -> Bool {
        let whole = self.duration, stored = self.file.storedDuration
        guard stored > 0, stored <= whole else { return false }
        self.waveformMeter.trim(from: 0, to: stored / whole)
        self.keptDuration = stored
        return true
    }

    public var unstoredDuration: Double? { self.file.isStored ? nil : self.duration }

    public func takePreviewData() -> RecordedVoice? {
        return self.duration > 0 ? self.recorded(displays: true) : nil
    }

    private func recorded(displays: Bool) -> RecordedVoice {
        return RecordedVoice(duration: self.keptDuration ?? self.duration, waveform: self.waveform(buckets: 100),
                             displayWaveform: displays ? self.waveform(buckets: 400) : nil, uploadId: self.upload?.id, path: self.file.path)
    }

    private func waveform(buckets: Int) -> VoiceWaveform? {
        return self.waveformMeter.waveform(buckets: buckets).map { VoiceWaveform(samples: $0.samples, peak: $0.peak) }
    }
}
