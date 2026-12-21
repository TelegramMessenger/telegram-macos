import OpusBinding
import Foundation
import SwiftSignalKit
import TelegramCore

import OnDeviceSpeech

private let kOutputBus: UInt32 = 0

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


final class ManagedAudioRecorderContext : RecoderContextRenderer {
    private let id: Int32
    private let micLevel: ValuePromise<Float>
    private let recordingState: ValuePromise<AudioRecordingState>
    private var liveUploading:PreUploadManager?
    private var paused = true
    
    private let queue: Queue
    private var oggWriter: TGOggOpusWriter
    private var dataItem: DataItem
    private var pendingEncoderPacket: [UInt8] = []

    private let audioUnit = Atomic<AudioUnit?>(value: nil)

    private var waveformMeter = RecorderWaveformMeter()
    private var sampleRate: Int32 = 0
    private var resampler: LinearPCM16Resampler?
    
    private var encoderState: [AnyHashable : Any]?
    
    private var recordingStateUpdateTimestamp: Double?
    private var pcmTap: (id: UUID, consume: (Data) -> Void)?
    
    
    init(queue: Queue, micLevel: ValuePromise<Float>, recordingState: ValuePromise<AudioRecordingState>, liveUploading: PreUploadManager?, dataItem: DataItem) {
        assert(queue.isCurrent())
        self.liveUploading = liveUploading
        self.id = getNextRecorderContextId()
        self.micLevel = micLevel
        self.recordingState = recordingState
        
        self.queue = queue
        self.dataItem = dataItem
        self.oggWriter = TGOggOpusWriter()
        
        addAudioRecorderContext(self.id, self)
        addAudioUnitHolder(self.id, queue, self.audioUnit)
        
        self.oggWriter.begin(with: self.dataItem)
    }
    
    deinit {
        assert(self.queue.isCurrent())
        
        removeAudioRecorderContext(self.id)
        removeAudioUnitHolder(self.id)
        
        self.stop()
        
    }
    
    func start() {
        assert(self.queue.isCurrent())
        self.start(with: self.makeInputAudioUnit())
    }

    func start(with audioUnit: AudioUnit?) {
        assert(self.queue.isCurrent())
        guard let audioUnit else {
            self.failStart()
            return
        }
        _ = self.audioUnit.swap(audioUnit)
        guard AudioOutputUnitStart(audioUnit) == noErr else {
            self.tearDownAudioUnit()
            self.failStart()
            return
        }
        self.paused = false
        self.recordingState.set(.recording(duration: self.oggWriter.encodedDuration(), durationMediaTimestamp: CACurrentMediaTime()))
    }

    private func failStart() {
        self.paused = true
        self.recordingStateUpdateTimestamp = nil
        self.recordingState.set(.paused(duration: self.oggWriter.encodedDuration()))
    }

    private func makeInputAudioUnit() -> AudioUnit? {
        var desc = AudioComponentDescription()
        desc.componentType = kAudioUnitType_Output
        desc.componentSubType = kAudioUnitSubType_HALOutput
        desc.componentManufacturer = kAudioUnitManufacturer_Apple
        guard let inputComponent = AudioComponentFindNext(nil, &desc) else {
            return nil
        }
        var maybeAudioUnit: AudioUnit? = nil
        AudioComponentInstanceNew(inputComponent, &maybeAudioUnit)
        
        guard let audioUnit = maybeAudioUnit else {
            return nil
        }
        
        guard self.configureInputAudioUnit(audioUnit) else {
            AudioComponentInstanceDispose(audioUnit)
            return nil
        }
        return audioUnit
    }

    private func configureInputAudioUnit(_ audioUnit: AudioUnit) -> Bool {
        var o: UInt32 = 1
        guard AudioUnitSetProperty(audioUnit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &o, 4) == noErr else {
            return false
        }
        
        var z: UInt32 = 0
        guard AudioUnitSetProperty(audioUnit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &z, 4) == noErr else {
            return false
        }
        
        var deviceId:AudioDeviceID = AudioDeviceID()
        var deviceIdRequest:AudioObjectPropertyAddress  = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMaster)
        var deviceIdSize:UInt32 = UInt32(MemoryLayout<AudioDeviceID>.size)

        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &deviceIdRequest, 0, nil, &deviceIdSize, &deviceId) == noErr else {
            return false
        }

        guard AudioUnitSetProperty(audioUnit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, kOutputBus, &deviceId, UInt32(MemoryLayout<AudioDeviceID>.size)) == noErr else {
            return false
        }
//
        var deviceDataRequest:AudioObjectPropertyAddress =  AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyAvailableNominalSampleRates, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMaster)
        var deviceDataSize:UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceId, &deviceDataRequest, 0, nil, &deviceDataSize) == noErr else {
            return false
        }
        let audioValueCount = deviceDataSize / UInt32(MemoryLayout<AudioValueRange>.size)
        guard audioValueCount > 0 else {
            return false
        }
        var table:[AudioValueRange] = Array<AudioValueRange>(repeating: AudioValueRange(), count: Int(audioValueCount))

        guard AudioObjectGetPropertyData(deviceId, &deviceDataRequest, 0, nil, &deviceDataSize, &table) == noErr else {
            return false
        }

        
        var requestedSampleRate: Float64 = table[0].mMinimum
        if table.contains(where: { $0.mMinimum <= 48000 && 48000 <= $0.mMaximum }) {
            requestedSampleRate = 48000
        }
        deviceDataRequest.mSelector = kAudioDevicePropertyNominalSampleRate
        guard AudioObjectSetPropertyData(deviceId, &deviceDataRequest, 0, nil, UInt32(MemoryLayout<Float64>.size), &requestedSampleRate) == noErr else {
            return false
        }
        
        var audioStreamDescription = audioRecorderNativeStreamDescription(requestedSampleRate)
        sampleRate = Int32(requestedSampleRate.rounded())
        resampler = sampleRate == 48000 || sampleRate == 16000 || sampleRate == 24000 ? nil : LinearPCM16Resampler(inputRate: Int(sampleRate), outputRate: 48000)
        guard AudioUnitSetProperty(audioUnit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, &audioStreamDescription, UInt32(MemoryLayout<AudioStreamBasicDescription>.size)) == noErr else {
            return false
        }
        
        guard AudioUnitSetProperty(audioUnit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &audioStreamDescription, UInt32(MemoryLayout<AudioStreamBasicDescription>.size)) == noErr else {
            return false
        }
        
        var callbackStruct = AURenderCallbackStruct()
        callbackStruct.inputProc = rendererInputProc
        callbackStruct.inputProcRefCon = UnsafeMutableRawPointer(bitPattern: intptr_t(self.id))
        guard AudioUnitSetProperty(audioUnit, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0, &callbackStruct, UInt32(MemoryLayout<AURenderCallbackStruct>.size)) == noErr else {
            return false
        }
        
        var zero: UInt32 = 0
        guard AudioUnitSetProperty(audioUnit, kAudioUnitProperty_ShouldAllocateBuffer, kAudioUnitScope_Output, 0, &zero, 4) == noErr else {
            return false
        }
        
        guard AudioUnitInitialize(audioUnit) == noErr else {
            return false
        }
        return true
    }
    
    func stop() {
        assert(self.queue.isCurrent())

        self.paused = true
        self.tearDownAudioUnit()
    }

    func discard() {
        assert(self.queue.isCurrent())

        self.stop()
        self.liveUploading = nil
        try? FileManager.default.removeItem(atPath: self.dataItem.path)
    }
    
    private func tearDownAudioUnit() {
        if let audioUnit = self.audioUnit.swap(nil) {
            var status = noErr
            
            status = AudioOutputUnitStop(audioUnit)
            if status != noErr {
                trace1("ManagedAudioRecorder", what: "AudioOutputUnitStop returned \(status)")
            }
            
            status = AudioUnitUninitialize(audioUnit)
            if status != noErr {
                trace1("ManagedAudioRecorder", what: "AudioUnitUninitialize returned \(status)")
            }
            
            status = AudioComponentInstanceDispose(audioUnit)
            if status != noErr {
                trace1("ManagedAudioRecorder", what: "AudioComponentInstanceDispose returned \(status)")
            }
        }
    }
    
    func pause() {
        assert(self.queue.isCurrent())
        
        guard !self.paused else {
            return
        }
        
        self.paused = true
        self.tearDownAudioUnit()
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
    
    func processAndDisposeAudioBuffer(_ buffer: AudioBuffer) {
        assert(self.queue.isCurrent())

        if self.paused {
            free(buffer.mData)
            return
        }

        let received = recorderPCMBytes(in: buffer)
        free(buffer.mData)

        let pcm: [UInt8]
        if var resampler = self.resampler {
            pcm = resampler.resample(pcm16Bytes: received)
            self.resampler = resampler
        } else if self.sampleRate == 16000 || self.sampleRate == 24000 {
            pcm = recorderUpsampledPCM16(received, sampleRate: self.sampleRate)
        } else {
            pcm = received
        }

        var packet = self.pendingEncoderPacket
        self.pendingEncoderPacket = []
        var offset = 0
        while recorderFillEncoderPacket(&packet, from: pcm, offset: &offset) {
            self.encodePacket(&packet)
            packet.removeAll(keepingCapacity: true)
        }
        self.pendingEncoderPacket = packet
    }

    private func encodePacket(_ packet: inout [UInt8]) {
        let micLevel = self.micLevel
        self.waveformMeter.consume(packet, reportMicLevel: { micLevel.set($0) })
        self.oggWriter.writeFrame(&packet, frameByteCount: UInt(packet.count))
        self.pcmTap?.consume(Data(packet))
        liveUploading?.fileDidChangedSize(false)
        let timestamp = CACurrentMediaTime()
        if self.recordingStateUpdateTimestamp == nil || self.recordingStateUpdateTimestamp! + 0.1 < timestamp {
            self.recordingStateUpdateTimestamp = timestamp
            self.recordingState.set(.recording(duration: oggWriter.encodedDuration(), durationMediaTimestamp: timestamp))
        }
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
        return Data(self.pendingEncoderPacket)
    }

    func takeData() -> RecordedAudioData? {
        guard self.oggWriter.writeFrame(nil, frameByteCount: 0) else {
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

struct LinearPCM16Resampler {
    let step: Double
    private var position: Double = 0
    private var previous: Int16?

    init(inputRate: Int, outputRate: Int) {
        self.step = Double(inputRate) / Double(outputRate)
    }

    mutating func resample(_ input: [Int16]) -> [Int16] {
        guard !input.isEmpty, step > 0 else {
            return []
        }
        let samples = previous.map { [$0] + input } ?? input
        var output: [Int16] = []
        output.reserveCapacity(Int(Double(input.count) / step) + 2)
        while position + 1 < Double(samples.count) {
            let index = Int(position)
            let fraction = position - Double(index)
            let from = Double(samples[index])
            let to = Double(samples[index + 1])
            output.append(Int16(clamping: Int((from + (to - from) * fraction).rounded())))
            position += step
        }
        position -= Double(samples.count - 1)
        previous = samples[samples.count - 1]
        return output
    }

    mutating func resample(pcm16Bytes bytes: [UInt8]) -> [UInt8] {
        var input = [Int16](repeating: 0, count: bytes.count / 2)
        for i in 0 ..< input.count {
            input[i] = Int16(bitPattern: UInt16(bytes[2 * i]) | UInt16(bytes[2 * i + 1]) << 8)
        }
        let output = resample(input)
        var result = [UInt8]()
        result.reserveCapacity(output.count * 2)
        for sample in output {
            let value = UInt16(bitPattern: sample)
            result.append(UInt8(value & 0xff))
            result.append(UInt8(value >> 8))
        }
        return result
    }
}
