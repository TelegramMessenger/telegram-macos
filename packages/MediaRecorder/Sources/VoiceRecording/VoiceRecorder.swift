import Foundation
import PlatformServices
import TelegramRust

public enum AudioRecordingState: Equatable {
    case paused(duration: Double)
    case recording(duration: Double)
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
    private let codec: OggOpusVoiceCodec
    private let devices: PlatformCaptureDevices
    private let reportLevel: (Float) -> Void
    private let reportState: (AudioRecordingState) -> Void
    private var upload: VoiceUpload?

    private var file: VoiceFile
    private var encoder: OggOpusVoiceEncoder?
    private let capture: UInt64
    private var microphone: PlatformMicrophone?
    private var paused = true
    private var pcmTap: (id: UUID, consume: (Data) -> Void)?

    public init(path: String, queue: DispatchQueue, codec: OggOpusVoiceCodec, devices: PlatformCaptureDevices, upload: VoiceUpload? = nil,
                reportLevel: @escaping (Float) -> Void, reportState: @escaping (AudioRecordingState) -> Void) {
        (self.queue, self.codec, self.devices, self.upload) = (queue, codec, devices, upload)
        (self.reportLevel, self.reportState) = (reportLevel, reportState)
        self.file = VoiceFile(path: path)
        self.encoder = codec.encoder(into: self.file)
        self.capture = telegram_sound_levels_open(0, [], 0).object ?? 0
    }

    deinit {
        self.stop()
        _ = loom_bridge_free(self.capture)
    }

    private func captureStep(_ op: UInt8, _ fill: (inout [UInt8]) -> Void = { _ in }) -> [UInt8]? {
        var input = [op]
        fill(&input)
        return telegram_sound_levels_peaks(self.capture, input, input.count).bytes
    }

    private func captureStep(_ op: UInt8, prefix: UInt8? = nil, values: [Double]) -> [UInt8]? {
        self.captureStep(op) { input in
            if let prefix { input.append(prefix) }
            for value in values { input.append(littleEndian: value.bitPattern) }
        }
    }

    private var duration: Double { self.encoder?.duration ?? 0 }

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
        _ = self.captureStep(0) { $0.append(littleEndian: Int64(microphone.sampleRate)) }
        self.paused = false
        self.reportState(.recording(duration: self.duration))
    }

    private func interrupt(_ problem: VoiceRecordingProblem) {
        self.paused = true
        _ = self.captureStep(15)
        self.reportState(.interrupted(problem, duration: self.duration))
    }

    private func reportPaused() {
        _ = self.captureStep(15)
        self.reportState(.paused(duration: self.duration))
    }

    public func stop() {
        self.paused = true
        self.microphone?.stop()
        self.microphone = nil
    }

    public func discard() {
        self.stop()
        _ = self.captureStep(7)
        self.upload = nil
        try? FileManager.default.removeItem(atPath: self.file.path)
    }

    public func pause() {
        guard !self.paused else { return }
        self.stop()
        self.encodePackets(self.captureStep(3) ?? [])
        _ = self.encoder?.pause()
        self.upload?.fileDidChangedSize(false)
        self.reportPaused()
    }

    public func resume() {
        guard self.paused, self.encoder?.resume() != false else { return }
        _ = self.captureStep(15)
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
        guard self.replaceStore(with: kept), let decoder = self.codec.decoder(path: self.file.path) else {
            self.interrupt(.failure)
            return false
        }
        _ = self.captureStep(8)
        while let samples = decoder.next() {
            _ = self.captureStep(9) { $0.append(contentsOf: recorderPCM16Data(samples)) }
        }
        self.reportPaused()
        return true
    }

    public func applyTrim(_ range: Range<Double>) -> Bool {
        let duration = self.duration
        guard let encoder = self.encoder,
              let plan = self.captureStep(11, prefix: self.paused ? 1 : 0, values: [range.lowerBound, range.upperBound, duration])?.first,
              plan > 0 else { return false }
        if plan == 1 { return true }
        let trimmedPath = temporaryVoicePath("voice_trim"), sourcePath = temporaryVoicePath("voice_trim_source")
        defer {
            try? FileManager.default.removeItem(atPath: trimmedPath)
            try? FileManager.default.removeItem(atPath: sourcePath)
        }
        guard encoder.pause(), encoder.finishedCopy(at: sourcePath),
              trimVoice(sourcePath, to: trimmedPath, start: range.lowerBound, end: range.upperBound, codec: self.codec),
              let trimmed = try? Data(contentsOf: URL(fileURLWithPath: trimmedPath)),
              self.replaceStore(with: trimmed) else { return false }
        _ = self.captureStep(12, values: [range.lowerBound, range.upperBound, duration])
        self.reportPaused()
        return true
    }

    private func replaceStore(with trimmed: Data) -> Bool {
        let file = VoiceFile(path: self.file.path, data: trimmed)
        guard !trimmed.isEmpty, let encoder = self.codec.encoder(continuing: file), file.replace(with: trimmed) else { return false }
        (self.file, self.encoder, self.upload) = (file, encoder, nil)
        _ = self.captureStep(6)
        return true
    }

    func receive(_ event: PlatformMicrophoneEvent) {
        guard !self.paused else { return }
        if event == .lost {
            self.pause()
            return self.interrupt(.microphone)
        }
        guard case let .sound(received) = event else { return }
        self.encodePackets(self.captureStep(1) { $0.append(contentsOf: received) } ?? [])
    }

    func consumePCM(_ pcm: [UInt8]) {
        guard !pcm.isEmpty else { return }
        self.encodePackets(self.captureStep(2) { $0.append(contentsOf: pcm) } ?? [])
    }

    private func encodePackets(_ bytes: [UInt8]) {
        for start in stride(from: 0, to: bytes.count, by: 1920) {
            _ = self.encode(Array(bytes[start ..< start + 1920]))
        }
    }

    private func encode(_ packet: [UInt8]) -> Bool {
        guard self.encoder?.write(packet) == true else { return false }
        var shouldReport = false
        if let reply = self.captureStep(10, {
            $0.append(self.paused ? 1 : 0)
            $0.append(littleEndian: ProcessInfo.processInfo.systemUptime.bitPattern)
            $0.append(contentsOf: packet)
        }) {
            var reader = TelegramRustReader(reply)
            shouldReport = reader.u8() == 1
            while let raw = reader.u32() { self.reportLevel(Float(bitPattern: raw)) }
        }
        self.pcmTap?.consume(Data(packet))
        self.upload?.fileDidChangedSize(false)
        if shouldReport { self.reportState(.recording(duration: self.duration)) }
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
        return Data(self.captureStep(4) ?? [])
    }

    public func takeData() -> RecordedVoice? {
        self.stop()
        self.encodePackets(self.captureStep(3) ?? [])
        if let tail = self.captureStep(5), !tail.isEmpty {
            guard self.encode(tail) else { return nil }
            _ = self.captureStep(6)
        }
        guard self.encoder?.finish() == true, self.file.store() || self.keepStoredPart() else { return nil }
        let voice = self.recorded(displays: false)
        self.upload?.fileDidChangedSize(true)
        return voice
    }

    private func keepStoredPart() -> Bool {
        self.captureStep(13, values: [self.file.storedDuration, self.duration])?.first == 1
    }

    public var unstoredDuration: Double? { self.file.isStored ? nil : self.duration }

    public func takePreviewData() -> RecordedVoice? {
        self.duration > 0 ? self.recorded(displays: true) : nil
    }

    private func recorded(displays: Bool) -> RecordedVoice {
        let encoded = self.duration
        let effective = self.captureStep(16, values: [encoded]).flatMap {
            var reader = TelegramRustReader($0)
            return reader.f64()
        } ?? encoded
        return RecordedVoice(duration: effective, waveform: self.waveform(buckets: 100),
                             displayWaveform: displays ? self.waveform(buckets: 400) : nil, uploadId: self.upload?.id, path: self.file.path)
    }

    private func waveform(buckets: Int) -> VoiceWaveform? {
        guard buckets > 0, let raw = self.captureStep(14, { $0.append(littleEndian: UInt64(buckets)) }), raw.count >= 4 else { return nil }
        var reader = TelegramRustReader(raw)
        return reader.word(UInt32.self).map { VoiceWaveform(samples: Data(raw.dropFirst(4)), peak: Int32(bitPattern: $0)) }
    }
}
