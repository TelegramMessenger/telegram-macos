import Cocoa
import OpusBinding
import Foundation
import SwiftSignalKit
import CoreMedia
import AVFoundation
import TelegramCore

private final class CustomAudioConverter {
    struct Format: Equatable {
        let numChannels: Int
        let sampleRate: Int
    }

    let format: Format

    var asbd: AudioStreamBasicDescription
    var currentBuffer: AudioBuffer?
    var currentBufferOffset: UInt32 = 0

    init(asbd: AudioStreamBasicDescription) {
        self.asbd = asbd
        self.format = Format(
            numChannels: Int(asbd.mChannelsPerFrame),
            sampleRate: Int(asbd.mSampleRate)
        )
    }

    func convert(buffer: AudioBuffer) -> Data? {
                
        let bufferList = AudioBufferList(mNumberBuffers: 1, mBuffers: buffer)

        

        let size = bufferList.mBuffers.mDataByteSize
        guard size != 0, let mData = bufferList.mBuffers.mData else {
            return nil
        }

        var outputDescription = AudioStreamBasicDescription(
            mSampleRate: 48000.0,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagsNativeEndian | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 2,
            mFramesPerPacket: 1,
            mBytesPerFrame: 2,
            mChannelsPerFrame: 1,
            mBitsPerChannel: 16,
            mReserved: 0
        )
        var maybeAudioConverter: AudioConverterRef?
        let _ = AudioConverterNew(&asbd, &outputDescription, &maybeAudioConverter)
        guard let audioConverter = maybeAudioConverter else {
            return nil
        }
        
        self.currentBuffer = AudioBuffer(
            mNumberChannels: asbd.mChannelsPerFrame,
            mDataByteSize: UInt32(size),
            mData: mData
        )
        self.currentBufferOffset = 0

        var numPackets: UInt32?
        let outputSize = 32768 * 2
        var outputBuffer = Data(count: outputSize)
        outputBuffer.withUnsafeMutableBytes { (outputBytes: UnsafeMutableRawBufferPointer) -> Void in
            var outputBufferList = AudioBufferList()
            outputBufferList.mNumberBuffers = 1
            outputBufferList.mBuffers.mNumberChannels = outputDescription.mChannelsPerFrame
            outputBufferList.mBuffers.mDataByteSize = UInt32(outputSize)
            outputBufferList.mBuffers.mData = outputBytes.baseAddress!

            var outputDataPacketSize = UInt32(outputSize) / outputDescription.mBytesPerPacket

            let result = AudioConverterFillComplexBuffer(
                audioConverter,
                converterComplexInputDataProc,
                Unmanaged.passUnretained(self).toOpaque(),
                &outputDataPacketSize,
                &outputBufferList,
                nil
            )
            if result == noErr {
                numPackets = outputDataPacketSize
            }
        }

        AudioConverterDispose(audioConverter)

        if let numPackets = numPackets {
            outputBuffer.count = Int(numPackets * outputDescription.mBytesPerPacket)
            return outputBuffer
        } else {
            return nil
        }
    }
}



private func converterComplexInputDataProc(inAudioConverter: AudioConverterRef, ioNumberDataPackets: UnsafeMutablePointer<UInt32>, ioData: UnsafeMutablePointer<AudioBufferList>, ioDataPacketDescription: UnsafeMutablePointer<UnsafeMutablePointer<AudioStreamPacketDescription>?>?, inUserData: UnsafeMutableRawPointer?) -> Int32 {
    guard let inUserData = inUserData else {
        ioNumberDataPackets.pointee = 0
        return 0
    }
    let instance = Unmanaged<CustomAudioConverter>.fromOpaque(inUserData).takeUnretainedValue()
    guard let currentBuffer = instance.currentBuffer else {
        ioNumberDataPackets.pointee = 0
        return 0
    }
    let currentInputDescription = instance.asbd

    let numPacketsInBuffer = currentBuffer.mDataByteSize / currentInputDescription.mBytesPerPacket
    let numPacketsAvailable = numPacketsInBuffer - instance.currentBufferOffset / currentInputDescription.mBytesPerPacket

    let numPacketsToRead = min(ioNumberDataPackets.pointee, numPacketsAvailable)
    ioNumberDataPackets.pointee = numPacketsToRead

    ioData.pointee.mNumberBuffers = 1
    ioData.pointee.mBuffers.mData = currentBuffer.mData?.advanced(by: Int(instance.currentBufferOffset))
    ioData.pointee.mBuffers.mDataByteSize = currentBuffer.mDataByteSize - instance.currentBufferOffset
    ioData.pointee.mBuffers.mNumberChannels = currentBuffer.mNumberChannels

    instance.currentBufferOffset += numPacketsToRead * currentInputDescription.mBytesPerPacket

    return 0
}


private let kOutputBus: UInt32 = 0
private let kInputBus: UInt32 = 1

public func audioRecorderNativeStreamDescription(_ sampleRate:Float64) -> AudioStreamBasicDescription {
    var canonicalBasicStreamDescription = AudioStreamBasicDescription()
    canonicalBasicStreamDescription.mSampleRate = sampleRate
    canonicalBasicStreamDescription.mFormatID = kAudioFormatLinearPCM
    canonicalBasicStreamDescription.mFormatFlags = kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked
    canonicalBasicStreamDescription.mFramesPerPacket = 1
    canonicalBasicStreamDescription.mChannelsPerFrame = 1
    canonicalBasicStreamDescription.mBitsPerChannel = 16
    canonicalBasicStreamDescription.mBytesPerPacket = 2
    canonicalBasicStreamDescription.mBytesPerFrame = 2
    return canonicalBasicStreamDescription
}

private var nextRecorderContextId: Int32 = 0
public func getNextRecorderContextId() -> Int32 {
    return OSAtomicIncrement32(&nextRecorderContextId)
}

public protocol RecoderContextRenderer : AnyObject {
    func processAndDisposeAudioBuffer(_ buffer: AudioBuffer)
}

final class RecorderContextHolder {
    weak var context: RecoderContextRenderer?
    
    init(context: RecoderContextRenderer?) {
        self.context = context
    }
}

final class AudioUnitHolder {
    let queue: Queue
    let audioUnit: Atomic<AudioUnit?>
    
    init(queue: Queue, audioUnit: Atomic<AudioUnit?>) {
        self.queue = queue
        self.audioUnit = audioUnit
    }
}

private let audioRecorderContexts = Atomic<[Int32: RecorderContextHolder]>(value: [:])
private var audioUnitHolders = Atomic<[Int32: AudioUnitHolder]>(value: [:])

public func addAudioRecorderContext(_ id: Int32, _ context: RecoderContextRenderer) {
    _ = audioRecorderContexts.modify { dict in
        var dict = dict
        dict[id] = RecorderContextHolder(context: context)
        return dict
    }
}

public func removeAudioRecorderContext(_ id: Int32) {
    _ = audioRecorderContexts.modify { dict in
        var dict = dict
        dict.removeValue(forKey: id)
        return dict
    }
}

public func addAudioUnitHolder(_ id: Int32, _ queue: Queue, _ audioUnit: Atomic<AudioUnit?>) {
    _ = audioUnitHolders.modify { dict in
        var dict = dict
        dict[id] = AudioUnitHolder(queue: queue, audioUnit: audioUnit)
        return dict
    }
}

public func removeAudioUnitHolder(_ id: Int32) {
    _ = audioUnitHolders.modify { dict in
        var dict = dict
        dict.removeValue(forKey: id)
        return dict
    }
}

func withAudioRecorderContext(_ id: Int32, _ f: (RecoderContextRenderer?) -> Void) {
    let context = audioRecorderContexts.with { dict -> RecoderContextRenderer? in
        return dict[id]?.context
    }
    f(context)
}

func withAudioUnitHolder(_ id: Int32, _ f: (Atomic<AudioUnit?>, Queue) -> Void) {
    let audioUnitAndQueue = audioUnitHolders.with { dict -> (Atomic<AudioUnit?>, Queue)? in
        if let record = dict[id] {
            return (record.audioUnit, record.queue)
        } else {
            return nil
        }
    }
    if let (audioUnit, queue) = audioUnitAndQueue {
        f(audioUnit, queue)
    }
}

public func rendererInputProc(refCon: UnsafeMutableRawPointer, ioActionFlags: UnsafeMutablePointer<AudioUnitRenderActionFlags>, inTimeStamp: UnsafePointer<AudioTimeStamp>, inBusNumber: UInt32, inNumberFrames: UInt32, ioData: UnsafeMutablePointer<AudioBufferList>?) -> OSStatus {
    let id = Int32(intptr_t(bitPattern: refCon))
    
    withAudioUnitHolder(id, { (holder, queue) in
        var buffer = AudioBuffer()
        buffer.mNumberChannels = 1;
        buffer.mDataByteSize = inNumberFrames * 2;
        buffer.mData = malloc(Int(inNumberFrames) * 2)
        
        var bufferList = AudioBufferList(mNumberBuffers: 1, mBuffers: buffer)
        
        var status = noErr
        holder.with { audioUnit in
            if let audioUnit = audioUnit {
                status = AudioUnitRender(audioUnit, ioActionFlags, inTimeStamp, inBusNumber, inNumberFrames, &bufferList)
            } else {
                status = kAudioUnitErr_FailedInitialization
            }
        }
        
        if status == noErr {
            queue.async {
                withAudioRecorderContext(id, { context in
                    if let context = context {
                        context.processAndDisposeAudioBuffer(buffer)
                    } else {
                        free(buffer.mData)
                    }
                })
            }
        } else {
            free(buffer.mData)
            trace1("ManagedAudioRecorder", what: "AudioUnitRender returned \(status)")
        }
    })
    
    return noErr
}

private let opusDecodedSampleRate: Int = 48000
private let opusFrameSamples: Int = 960

public func temporaryMediaPath(_ name: String, _ ext: String) -> String {
    return NSTemporaryDirectory() + name + "_" + UUID().uuidString + "." + ext
}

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

    let readBuffer = UnsafeMutablePointer<Int16>.allocate(capacity: readCapacity)
    let frame = UnsafeMutablePointer<Int16>.allocate(capacity: opusFrameSamples)
    defer {
        readBuffer.deallocate()
        frame.deallocate()
    }
    frame.initialize(repeating: 0, count: opusFrameSamples)

    func writeFrame(samples: Int) -> Bool {
        return writer.writeFrame(UnsafeMutableRawPointer(frame).assumingMemoryBound(to: UInt8.self), frameByteCount: UInt(samples * 2))
    }

    var framePos = 0
    var cursor = 0
    var copiedSamples = 0

    decoding: while cursor < endSample {
        let decoded = reader.read(UnsafeMutableRawPointer(readBuffer), bufSize: Int32(readCapacity))
        if decoded < 0 || decoded > readCapacity {
            return false
        }
        if decoded == 0 {
            break
        }
        for i in 0 ..< Int(decoded) {
            let index = cursor + i
            if index < startSample {
                continue
            }
            if index >= endSample {
                break decoding
            }
            frame[framePos] = readBuffer[i]
            framePos += 1
            copiedSamples += 1
            if framePos == opusFrameSamples {
                guard writeFrame(samples: opusFrameSamples) else { return false }
                framePos = 0
            }
        }
        cursor += Int(decoded)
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

public struct RecordedAudioData {
    public let compressedData: Data
    public let duration: Double
    public let waveform: Data?
    public let displayWaveform: AudioWaveform?
    public let id:Int64?
    public let path: String
    public init(compressedData: Data, duration: Double, waveform: Data?, displayWaveform: AudioWaveform? = nil, id: Int64?, path: String) {
        self.compressedData = compressedData
        self.duration = duration
        self.waveform = waveform
        self.displayWaveform = displayWaveform
        self.id = id
        self.path = path
    }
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
    private var audioBuffer = Data()
    
    private let audioUnit = Atomic<AudioUnit?>(value: nil)
    
    private var waveformSamples = Data()
    private var waveformPeak: Int16 = 0
    private var waveformPeakCount: Int = 0
    
    private var micLevelPeak: Int16 = 0
    private var micLevelPeakCount: Int = 0
    private var sampleRate: Int32 = 0
    
    private var encoderState: [AnyHashable : Any]?
    private var convertor: CustomAudioConverter!
    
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

        
        var inputSampleRate:AudioValueRange = table[0]
        for i in 0 ..< Int(audioValueCount) {
            if table[i].mMinimum == 48000 {
                inputSampleRate = table[i]
                break
            }
        }
        deviceDataRequest.mSelector = kAudioDevicePropertyNominalSampleRate
        guard AudioObjectSetPropertyData(deviceId, &deviceDataRequest, 0, nil, UInt32(MemoryLayout<AudioValueRange>.size), &inputSampleRate) == noErr else {
            return false
        }
        
        var audioStreamDescription = audioRecorderNativeStreamDescription(inputSampleRate.mMaximum)
        sampleRate = Int32(inputSampleRate.mMaximum)
        guard AudioUnitSetProperty(audioUnit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, &audioStreamDescription, UInt32(MemoryLayout<AudioStreamBasicDescription>.size)) == noErr else {
            return false
        }
        
        self.convertor = CustomAudioConverter(asbd: audioStreamDescription)
        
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
        guard !self.waveformSamples.isEmpty else {
            return
        }
        self.waveformSamples = AudioWaveform(samples: self.waveformSamples, peak: 0).subwaveform(from: start, to: end).samples
        self.waveformPeak = 0
        self.waveformPeakCount = 0
    }
    
//                    break
//                }
//            }
//
//            if currentEncoderPacketSize < encoderPacketSizeInBytes {
//                self.audioBuffer.append(currentEncoderPacket.assumingMemoryBound(to: UInt8.self), count: currentEncoderPacketSize)
//                break
//            } else {
//
//
//                self.processWaveformPreview(samples: currentEncoderPacket.assumingMemoryBound(to: Int16.self), count: currentEncoderPacketSize / 2)
//
//                self.oggWriter.writeFrame(currentEncoderPacket.assumingMemoryBound(to: UInt8.self), frameByteCount: UInt(currentEncoderPacketSize))
//                liveUploading?.fileDidChangedSize(false)
//                let timestamp = CACurrentMediaTime()
//                if self.recordingStateUpdateTimestamp == nil || self.recordingStateUpdateTimestamp! < timestamp + 0.1 {
//                    self.recordingStateUpdateTimestamp = timestamp
//                    self.recordingState.set(.recording(duration: oggWriter.encodedDuration(), durationMediaTimestamp: timestamp))
//                }
//
//            }
//        }
//    }
    
    func processAndDisposeAudioBuffer(_ buffer: AudioBuffer) {
            assert(self.queue.isCurrent())

            if self.paused {
                free(buffer.mData)
                return
            }

            var buffer = buffer
            
            if(sampleRate == 16000 || sampleRate == 24000) {
                let ratio = UInt32(48000.0 / Float(sampleRate))
                let initialBuffer=malloc(Int(buffer.mDataByteSize+(ratio - 1)));
                memcpy(initialBuffer, buffer.mData, Int(buffer.mDataByteSize));
                buffer.mData=realloc(buffer.mData, Int(buffer.mDataByteSize*ratio))
                let values = initialBuffer!.assumingMemoryBound(to: Int16.self)
                let resampled = buffer.mData!.assumingMemoryBound(to: Int16.self)
                values[Int(buffer.mDataByteSize/2)]=values[Int(buffer.mDataByteSize/2)-1]
                for i: Int in 0 ..< Int(buffer.mDataByteSize/2) {
                    let intRatio = Int(ratio)
                    if sampleRate == 16000 {
                        resampled[i*intRatio]=values[i]
                        resampled[i*intRatio+1]=values[i]/3+values[i+1]/3*2
                        resampled[i*intRatio+2]=values[i]/3*2+values[i+1]/3
                    } else {
                        resampled[i*intRatio]=values[i]
                        resampled[i*intRatio+1]=values[i]/2+values[i+1]/2
                    }
                }
                free(initialBuffer)
                buffer.mDataByteSize*=ratio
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
                    
                    self.oggWriter.writeFrame(currentEncoderPacket.assumingMemoryBound(to: UInt8.self), frameByteCount: UInt(currentEncoderPacketSize))
                    self.pcmTap?.consume(Data(bytes: currentEncoderPacket, count: currentEncoderPacketSize))
                    liveUploading?.fileDidChangedSize(false)
                    let timestamp = CACurrentMediaTime()
                    if self.recordingStateUpdateTimestamp == nil || self.recordingStateUpdateTimestamp! + 0.1 < timestamp {
                        self.recordingStateUpdateTimestamp = timestamp
                        self.recordingState.set(.recording(duration: oggWriter.encodedDuration(), durationMediaTimestamp: timestamp))
                    }
                    
                }
            }
        }

    
    func processWaveformPreview(samples: UnsafePointer<Int16>, count: Int) {
        for i in 0 ..< count {
            var sample = samples.advanced(by: i).pointee
            if sample < 0 {
                if sample == Int16.min {
                    sample = Int16.max
                } else {
                    sample = -sample
                }
            }
            if self.waveformPeak < sample {
                self.waveformPeak = sample
            }
            self.waveformPeakCount += 1
            
            if self.waveformPeakCount >= 100 {
                var waveformPeak = self.waveformPeak
                withUnsafeBytes(of: &waveformPeak, { bytes -> Void in
                    self.waveformSamples.append(bytes.baseAddress!.assumingMemoryBound(to: UInt8.self), count: 2)
                })
                self.waveformPeak = 0
                self.waveformPeakCount = 0
            }
            
            if self.micLevelPeak < sample {
                self.micLevelPeak = sample
            }
            self.micLevelPeakCount += 1
            
            if self.micLevelPeakCount >= 1200 {
                let level = Float(self.micLevelPeak) / 4000.0
                self.micLevel.set(level)
                self.micLevelPeak = 0
                self.micLevelPeakCount = 0
            }
        }
    }
    
    private func makeWaveformBitstream() -> Data? {
        return self.makeDisplayWaveform(buckets: 100)?.makeBitstream()
    }

    private func makeDisplayWaveform(buckets: Int = 400) -> AudioWaveform? {
        let sourceCount = self.waveformSamples.count / 2
        guard sourceCount > 0 else {
            return nil
        }
        let count = min(buckets, sourceCount)
        var result = Data(count: count * 2)
        var sumSamples: Int64 = 0

        self.waveformSamples.withUnsafeBytes { (samples: UnsafePointer<Int16>) -> Void in
            result.withUnsafeMutableBytes { (destination: UnsafeMutablePointer<Int16>) -> Void in
                for i in 0 ..< count {
                    let start = i * sourceCount / count
                    let end = min(sourceCount, max(start + 1, (i + 1) * sourceCount / count))
                    var bucketPeak: Int16 = 0
                    for j in start ..< end {
                        bucketPeak = max(bucketPeak, samples[j])
                    }
                    destination[i] = bucketPeak
                    sumSamples += Int64(bucketPeak)
                }
            }
        }

        guard sumSamples > 0 else {
            return nil
        }

        var calculatedPeak = UInt16(Double(sumSamples) * 1.8 / Double(count))
        if calculatedPeak < 2500 {
            calculatedPeak = 2500
        }
        let ceiling = Int16(clamping: Int64(calculatedPeak))

        result.withUnsafeMutableBytes { (destination: UnsafeMutablePointer<Int16>) -> Void in
            for i in 0 ..< count {
                destination[i] = min(destination[i], ceiling)
            }
        }

        return AudioWaveform(samples: result, peak: Int32(ceiling))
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
        return self.audioBuffer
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

public enum AudioRecordingState: Equatable {
    case paused(duration: Double)
    case recording(duration: Double, durationMediaTimestamp: Double)
    
    public static func ==(lhs: AudioRecordingState, rhs: AudioRecordingState) -> Bool {
        switch lhs {
        case let .paused(duration):
            if case .paused(duration) = rhs {
                return true
            } else {
                return false
            }
        case let .recording(duration, durationMediaTimestamp):
            if case .recording(duration, durationMediaTimestamp) = rhs {
                return true
            } else {
                return false
            }
        }
    }
}

public final class ManagedAudioRecorder {
    private let queue = Queue()
    private var contextRef: Unmanaged<ManagedAudioRecorderContext>?
    private let micLevelValue = ValuePromise<Float>(0.0)
    private let recordingStateValue = ValuePromise<AudioRecordingState>(.paused(duration: 0.0))
    public var micLevel: Signal<Float, NoError> {
        return self.micLevelValue.get()
    }
    
    public var recordingState: Signal<AudioRecordingState, NoError> {
        return self.recordingStateValue.get()
    }
    
    public init(liveUploading: PreUploadManager?, dataItem: DataItem) {
        
        self.queue.async {
            let context = ManagedAudioRecorderContext(queue: self.queue, micLevel: self.micLevelValue, recordingState: self.recordingStateValue, liveUploading: liveUploading, dataItem: dataItem)
            self.contextRef = Unmanaged.passRetained(context)
        }
    }
    
    public func start() {
        self.queue.async {
            if let context = self.contextRef?.takeUnretainedValue() {
                context.start()
            }
        }
    }
    
    public func stop() {
        self.queue.async {
            if let context = self.contextRef?.takeUnretainedValue() {
                context.stop()
            }
        }
    }
    
    private func perform(_ f: @escaping (ManagedAudioRecorderContext) -> Void) {
        self.queue.async {
            if let context = self.contextRef?.takeUnretainedValue() {
                f(context)
            }
        }
    }

    private func query<T>(_ fallback: T, _ f: @escaping (ManagedAudioRecorderContext) -> T) -> Signal<T, NoError> {
        return Signal { subscriber in
            self.queue.async {
                if let context = self.contextRef?.takeUnretainedValue() {
                    subscriber.putNext(f(context))
                } else {
                    subscriber.putNext(fallback)
                }
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
    }

    public func pause() {
        self.perform { $0.pause() }
    }
    
    public func resume() {
        self.perform { $0.resume() }
    }
    
    public func discard() {
        self.perform { $0.discard() }
    }

    public func applyTrim(_ range: Range<Double>) -> Signal<Bool, NoError> {
        return self.query(false) { $0.applyTrim(range) }
    }
    
    public func compressedSnapshot() -> Signal<Data?, NoError> {
        return self.query(nil) { $0.compressedSnapshot() }
    }

    public func beginPCMTap(id: UUID, _ tap: @escaping (Data) -> Void) -> Signal<Data?, NoError> {
        return self.query(nil) { $0.beginPCMTap(id: id, tap) }
    }

    public func finishPCMTap(id: UUID) -> Signal<Data, NoError> {
        return self.query(Data()) { $0.endPCMTap(id: id) }
    }

    public func endPCMTap(id: UUID) {
        self.perform { _ = $0.endPCMTap(id: id) }
    }

    public func previewData() -> Signal<RecordedAudioData?, NoError> {
        return self.query(nil) { $0.takePreviewData() }
    }
    
    public func takenRecordedData() -> Signal<RecordedAudioData?, NoError> {
        return Signal { subscriber in
            self.queue.async {
                if let context = self.contextRef?.takeUnretainedValue() {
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
        let contextRef = self.contextRef
        self.queue.async {
            contextRef?.release()
        }
    }
}
