import OpusBinding
import Foundation
import SwiftSignalKit
import TelegramCore
import OnDeviceSpeech
import PlatformServices

private let opusDecodedSampleRate: Int = 48000
private let opusFrameSamples: Int = 960

public func trimOpusFile(_ path: String, to outputPath: String, start: Double, end: Double) -> Bool {
    guard start.isFinite, end.isFinite, start >= 0, end > start,
        let startSample = Int(exactly: (start * Double(opusDecodedSampleRate)).rounded()),
        let endSample = Int(exactly: (end * Double(opusDecodedSampleRate)).rounded()),
        endSample > startSample, let reader = OggOpusReader(path: path) else {
        return false
    }
    let outputURL = URL(fileURLWithPath: outputPath)
    do {
        try Data().write(to: outputURL, options: .withoutOverwriting)
    } catch {
        return false
    }
    var succeeded = false
    defer {
        if !succeeded {
            try? FileManager.default.removeItem(at: outputURL)
        }
    }

    let dataItem = DataItem(path: outputPath)
    let writer = TGOggOpusWriter()
    guard writer.begin(with: dataItem) else {
        return false
    }

    let readCapacity = opusFrameSamples * 8

    var readBuffer = [UInt8](repeating: 0, count: readCapacity * 2)
    var frame = [UInt8](repeating: 0, count: opusFrameSamples * 2)

    func writeFrame(samples: Int) -> Bool {
        return writer.writeFrame(&frame, frameByteCount: UInt(samples * 2))
    }

    var framePos = 0
    var cursor = 0
    var copiedSamples = 0

    decoding: while cursor < endSample {
        let decoded = Int(reader.read(&readBuffer, bufSize: Int32(readCapacity)))
        if decoded < 0 || decoded > readCapacity {
            return false
        }
        if decoded == 0 {
            break
        }
        let available = min(decoded, endSample - cursor)
        var index = max(0, startSample - cursor)
        while index < available {
            let count = min(available - index, opusFrameSamples - framePos)
            frame.replaceSubrange(2 * framePos ..< 2 * (framePos + count), with: readBuffer[2 * index ..< 2 * (index + count)])
            framePos += count
            copiedSamples += count
            index += count
            if framePos == opusFrameSamples {
                guard writeFrame(samples: opusFrameSamples) else { return false }
                framePos = 0
            }
        }
        if available < decoded {
            break decoding
        }
        cursor += decoded
    }

    if framePos > 0 {
        guard writeFrame(samples: framePos) else { return false }
    }

    guard copiedSamples == endSample - startSample, writer.writeFrame(nil, frameByteCount: 0),
        let writtenData = try? Data(contentsOf: outputURL), writtenData == dataItem.data() else {
        return false
    }

    succeeded = true
    return true
}


final class ManagedAudioRecorderContext {
    private let micLevel: ValuePromise<Float>
    private let recordingState: ValuePromise<AudioRecordingState>
    private var liveUploading:PreUploadManager?
    private var paused = true
    
    private let queue: Queue
    private var oggWriter: TGOggOpusWriter
    private var dataItem: DataItem
    private var pendingEncoderPacket: [UInt8] = []

    private let openMicrophone: (DispatchQueue, @escaping ([UInt8]) -> Void) -> PlatformMicrophone?
    private var microphone: PlatformMicrophone?

    private var waveformMeter = RecorderWaveformMeter()
    private var upsampler: RecorderPCM16Upsampler?
    private var resampler: LinearPCM16Resampler?
    
    private var encoderState: [AnyHashable : Any]?
    
    private var recordingStateUpdateTimestamp: Double?
    private var pcmTap: (id: UUID, consume: (Data) -> Void)?
    
    
    init(queue: Queue, micLevel: ValuePromise<Float>, recordingState: ValuePromise<AudioRecordingState>, liveUploading: PreUploadManager?, dataItem: DataItem,
         openMicrophone: @escaping (DispatchQueue, @escaping ([UInt8]) -> Void) -> PlatformMicrophone? = { Platform.current.captureDevices.startMicrophone(uniqueID: nil, on: $0, $1) }) {
        assert(queue.isCurrent())
        self.openMicrophone = openMicrophone
        self.liveUploading = liveUploading
        self.micLevel = micLevel
        self.recordingState = recordingState
        
        self.queue = queue
        self.dataItem = dataItem
        self.oggWriter = TGOggOpusWriter()
        
        self.oggWriter.begin(with: self.dataItem)
    }
    
    deinit {
        assert(self.queue.isCurrent())
        
        self.stop()
    }
    
    func start() {
        assert(self.queue.isCurrent())
        guard let microphone = self.openMicrophone(self.queue.queue, { [weak self] in self?.receive($0) }) else {
            self.failStart()
            return
        }
        self.microphone = microphone
        self.upsampler = RecorderPCM16Upsampler(sampleRate: Int32(clamping: microphone.sampleRate))
        self.resampler = microphone.sampleRate == 48000 || self.upsampler != nil ? nil : LinearPCM16Resampler(inputRate: microphone.sampleRate, outputRate: 48000)
        self.paused = false
        self.recordingState.set(.recording(duration: self.oggWriter.encodedDuration(), durationMediaTimestamp: ProcessInfo.processInfo.systemUptime))
    }

    private func failStart() {
        self.paused = true
        self.recordingStateUpdateTimestamp = nil
        self.recordingState.set(.paused(duration: self.oggWriter.encodedDuration()))
    }

    func stop() {
        assert(self.queue.isCurrent())

        self.paused = true
        self.microphone?.stop()
        self.microphone = nil
    }

    private func finishPCM() {
        if let tail = self.upsampler?.finish() {
            self.consumePCM(tail)
        }
    }

    func discard() {
        assert(self.queue.isCurrent())

        self.stop()
        self.upsampler = nil
        self.liveUploading = nil
        try? FileManager.default.removeItem(atPath: self.dataItem.path)
    }
    
    func pause() {
        assert(self.queue.isCurrent())
        
        guard !self.paused else {
            return
        }
        
        self.stop()
        self.finishPCM()
        self.encoderState = self.oggWriter.pause()
        self.liveUploading?.fileDidChangedSize(false)
        self.recordingStateUpdateTimestamp = nil
        self.recordingState.set(.paused(duration: self.oggWriter.encodedDuration()))
    }
    
    func resume() {
        assert(self.queue.isCurrent())
        
        guard self.paused else {
            return
        }
        
        if let encoderState = self.encoderState {
            guard self.oggWriter.resume(with: self.dataItem, encoderState: encoderState) else {
                return
            }
            self.encoderState = nil
        }
        self.recordingStateUpdateTimestamp = nil
        self.start()
    }
    
    func applyTrim(_ range: Range<Double>) -> Bool {
        assert(self.queue.isCurrent())

        let duration = self.oggWriter.encodedDuration()
        guard self.paused, duration.isFinite, duration > 0, range.lowerBound.isFinite, range.upperBound.isFinite,
            range.lowerBound >= 0, range.lowerBound < range.upperBound, range.upperBound <= duration else {
            return false
        }
        guard range.lowerBound > 0 || range.upperBound < duration else {
            return true
        }
        let encoderState = self.oggWriter.pause()
        guard !encoderState.isEmpty else { return false }
        self.encoderState = encoderState
        let trimmedPath = temporaryMediaPath("voice_trim", "ogg")
        let sourcePath = temporaryMediaPath("voice_trim_source", "ogg")
        defer {
            try? FileManager.default.removeItem(atPath: trimmedPath)
            try? FileManager.default.removeItem(atPath: sourcePath)
        }
        var trimSource = self.dataItem.path
        if encoderState["finished"] as? Bool != true {
            let sourceItem = DataItem(path: sourcePath, initialData: self.dataItem.data())
            let sourceWriter = TGOggOpusWriter()
            guard sourceWriter.resume(with: sourceItem, encoderState: encoderState) else { return false }
            do {
                try sourceItem.data().write(to: URL(fileURLWithPath: sourcePath), options: .withoutOverwriting)
            } catch {
                return false
            }
            guard sourceWriter.writeFrame(nil, frameByteCount: 0) else { return false }
            trimSource = sourcePath
        }
        guard trimOpusFile(trimSource, to: trimmedPath, start: range.lowerBound, end: range.upperBound),
            let trimmed = try? Data(contentsOf: URL(fileURLWithPath: trimmedPath)),
            self.replaceStore(with: trimmed) else {
            return false
        }
        self.trimWaveformSamples(from: range.lowerBound / duration, to: range.upperBound / duration)
        self.recordingStateUpdateTimestamp = nil
        self.recordingState.set(.paused(duration: self.oggWriter.encodedDuration()))

        return true
    }

    private func replaceStore(with trimmed: Data) -> Bool {
        guard !trimmed.isEmpty else { return false }
        let dataItem = DataItem(path: self.dataItem.path, initialData: trimmed)
        let oggWriter = TGOggOpusWriter()
        guard oggWriter.beginAppend(with: dataItem) else {
            return false
        }
        do {
            try trimmed.write(to: URL(fileURLWithPath: dataItem.path), options: .atomic)
        } catch {
            return false
        }
        self.dataItem = dataItem
        self.oggWriter = oggWriter
        self.pendingEncoderPacket.removeAll()
        self.encoderState = nil
        self.liveUploading = nil
        return true
    }
    
    private func trimWaveformSamples(from start: Double, to end: Double) {
        guard !self.waveformMeter.samples.isEmpty else {
            return
        }
        self.waveformMeter.samples = recorderPCM16Samples(AudioWaveform(samples: recorderPCM16Data(self.waveformMeter.samples), peak: 0).subwaveform(from: start, to: end).samples)
        self.waveformMeter.peak = 0
        self.waveformMeter.peakCount = 0
    }
    
    func receive(_ received: [UInt8]) {
        assert(self.queue.isCurrent())
        guard !self.paused else { return }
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
        var packet = self.pendingEncoderPacket
        self.pendingEncoderPacket = []
        var offset = 0
        while recorderFillEncoderPacket(&packet, from: pcm, offset: &offset) {
            self.encodePacket(&packet)
            packet.removeAll(keepingCapacity: true)
        }
        self.pendingEncoderPacket = packet
    }

    @discardableResult
    private func encodePacket(_ packet: inout [UInt8]) -> Bool {
        guard self.oggWriter.writeFrame(&packet, frameByteCount: UInt(packet.count)) else { return false }
        let micLevel = self.micLevel
        self.waveformMeter.consume(packet, reportMicLevel: { micLevel.set($0) })
        self.pcmTap?.consume(Data(packet))
        liveUploading?.fileDidChangedSize(false)
        guard !self.paused else { return true }
        let timestamp = ProcessInfo.processInfo.systemUptime
        if self.recordingStateUpdateTimestamp == nil || self.recordingStateUpdateTimestamp! + 0.1 < timestamp {
            self.recordingStateUpdateTimestamp = timestamp
            self.recordingState.set(.recording(duration: oggWriter.encodedDuration(), durationMediaTimestamp: timestamp))
        }
        return true
    }
    
    private func makeWaveformBitstream() -> Data? {
        return self.makeDisplayWaveform(buckets: 100)?.makeBitstream()
    }

    private func makeDisplayWaveform(buckets: Int = 400) -> AudioWaveform? {
        guard let waveform = recorderDisplayWaveform(self.waveformMeter.samples, buckets: buckets) else {
            return nil
        }
        return AudioWaveform(samples: waveform.samples, peak: waveform.peak)
    }

    func compressedSnapshot() -> Data {
        assert(self.queue.isCurrent())

        if !self.paused {
            _ = self.oggWriter.pause()
            self.liveUploading?.fileDidChangedSize(false)
        }
        return Data(self.dataItem.data())
    }

    func beginPCMTap(id: UUID, _ tap: @escaping (Data) -> Void) -> Data {
        self.liveUploading?.stopUpdates()
        self.liveUploading = nil
        let snapshot = self.compressedSnapshot()
        self.pcmTap = (id, tap)
        return snapshot
    }

    func endPCMTap(id: UUID) -> Data {
        assert(self.queue.isCurrent())
        guard self.pcmTap?.id == id else { return Data() }
        self.pcmTap = nil
        var tail = Data(self.pendingEncoderPacket)
        if var upsampler = self.upsampler {
            tail.append(contentsOf: upsampler.finish())
        }
        return tail
    }

    func takeData() -> RecordedAudioData? {
        self.stop()
        self.finishPCM()
        var tail = self.pendingEncoderPacket
        self.pendingEncoderPacket = []
        guard recorderFinishEncoderPacket(&tail, write: self.encodePacket, end: { self.oggWriter.writeFrame(nil, frameByteCount: 0) }) else {
            self.pendingEncoderPacket = tail
            return nil
        }
        let waveform = self.makeWaveformBitstream()
        liveUploading?.fileDidChangedSize(true)
        return self.snapshot(waveform: waveform, displayWaveform: nil)
    }

    func takePreviewData() -> RecordedAudioData? {
        let duration = self.oggWriter.encodedDuration()
        guard duration > 0 else {
            return nil
        }
        return self.snapshot(waveform: self.makeWaveformBitstream(), displayWaveform: self.makeDisplayWaveform())
    }

    private func snapshot(waveform: Data?, displayWaveform: AudioWaveform?) -> RecordedAudioData {
        return RecordedAudioData(compressedData: self.dataItem.data(), duration: self.oggWriter.encodedDuration(), waveform: waveform, displayWaveform: displayWaveform, id: self.liveUploading?.id, path: self.dataItem.path)
    }
}


private final class RecorderContextHandoff {
    private var context: ManagedAudioRecorderContext?

    init(_ context: ManagedAudioRecorderContext?) {
        self.context = context
    }

    func release() {
        self.context = nil
    }
}

final class ManagedAudioRecorder {
    private let queue = Queue()
    private var context: ManagedAudioRecorderContext?
    private let micLevelValue = ValuePromise<Float>(0.0)
    private let recordingStateValue = ValuePromise<AudioRecordingState>(.paused(duration: 0.0))
    var micLevel: Signal<Float, NoError> {
        return self.micLevelValue.get()
    }
    
    var recordingState: Signal<AudioRecordingState, NoError> {
        return self.recordingStateValue.get()
    }
    
    init(liveUploading: PreUploadManager?, dataItem: DataItem) {
        
        self.queue.async {
            let context = ManagedAudioRecorderContext(queue: self.queue, micLevel: self.micLevelValue, recordingState: self.recordingStateValue, liveUploading: liveUploading, dataItem: dataItem)
            self.context = context
        }
    }
    
    func start() {
        self.queue.async {
            if let context = self.context {
                context.start()
            }
        }
    }
    
    func stop() {
        self.queue.async {
            if let context = self.context {
                context.stop()
            }
        }
    }
    
    private func perform(_ f: @escaping (ManagedAudioRecorderContext) -> Void) {
        self.queue.async {
            if let context = self.context {
                f(context)
            }
        }
    }

    private func query<T>(_ fallback: T, _ f: @escaping (ManagedAudioRecorderContext) -> T) -> Signal<T, NoError> {
        return Signal { subscriber in
            self.queue.async {
                if let context = self.context {
                    subscriber.putNext(f(context))
                } else {
                    subscriber.putNext(fallback)
                }
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
    }

    func pause() {
        self.perform { $0.pause() }
    }
    
    func resume() {
        self.perform { $0.resume() }
    }
    
    func discard() {
        self.perform { $0.discard() }
    }

    func applyTrim(_ range: Range<Double>) -> Signal<Bool, NoError> {
        return self.query(false) { $0.applyTrim(range) }
    }
    
    func compressedSnapshot() -> Signal<Data?, NoError> {
        return self.query(nil) { $0.compressedSnapshot() }
    }

    func beginPCMTap(id: UUID, _ tap: @escaping (Data) -> Void) -> Signal<Data?, NoError> {
        return self.query(nil) { $0.beginPCMTap(id: id, tap) }
    }

    func finishPCMTap(id: UUID) -> Signal<Data, NoError> {
        return self.query(Data()) { $0.endPCMTap(id: id) }
    }

    func endPCMTap(id: UUID) {
        self.perform { _ = $0.endPCMTap(id: id) }
    }

    func previewData() -> Signal<RecordedAudioData?, NoError> {
        return self.query(nil) { $0.takePreviewData() }
    }
    
    func takenRecordedData() -> Signal<RecordedAudioData?, NoError> {
        return Signal { subscriber in
            self.queue.async {
                if let context = self.context {
                    subscriber.putNext(context.takeData())
                    subscriber.putCompletion()
                } else {
                    subscriber.putNext(nil)
                    subscriber.putCompletion()
                }
            }
            return EmptyDisposable
        }
    }
    
    deinit {
        let handoff = RecorderContextHandoff(self.context)
        self.context = nil
        self.queue.async {
            handoff.release()
        }
    }
}
