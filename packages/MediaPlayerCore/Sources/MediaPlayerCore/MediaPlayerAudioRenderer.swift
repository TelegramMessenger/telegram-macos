import Foundation
import SwiftSignalKit
import CoreMedia
import AVFoundation
import TelegramCore
import TelegramMediaPlayer
import ObjcUtils

public func perceptualAudioGain(for volume: Float) -> Float {
    guard volume.isFinite else { return 0 }
    let level = min(max(volume, 0), 1)
    return level * level * level
}

private enum AudioPlayerRendererState {
    case paused
    case playing(rate: Double, didSetRate: Bool)
}

private final class AudioPlayerRendererBufferContext {
    var state: AudioPlayerRendererState = .paused
    let timebase: CMTimebase
    let buffer: RingByteBuffer
    var bufferMaxChannelSampleIndex: Int64 = 0
    var reachedAudioEnd = false
    var lowWaterSize: Int
    var notifyLowWater: () -> Void
    var updatedRate: () -> Void
    var notifiedLowWater = false
    var overflowData = Data()
    var overflowDataMaxChannelSampleIndex: Int64 = 0
    var renderTimestampTick: Int64 = 0
    
    init(timebase: CMTimebase, buffer: RingByteBuffer, lowWaterSize: Int, notifyLowWater: @escaping () -> Void, updatedRate: @escaping () -> Void) {
        self.timebase = timebase
        self.buffer = buffer
        self.lowWaterSize = lowWaterSize
        self.notifyLowWater = notifyLowWater
        self.updatedRate = updatedRate
    }

    func waitForSamples(rate: Double) {
        state = .playing(rate: rate, didSetRate: false)
        guard !reachedAudioEnd, let master = CMTimebaseGetMaster(timebase) else { return }
        let end = CMTime(value: bufferMaxChannelSampleIndex, timescale: 44100)
        CMTimebaseSetRateAndAnchorTime(timebase, rate: 0, anchorTime: end, immediateMasterTime: CMSyncGetTime(master))
    }
}

private let audioPlayerRendererBufferContextMap = Atomic<[Int32: Atomic<AudioPlayerRendererBufferContext>]>(value: [:])
private let audioPlayerRendererQueue = Queue()

private var _nextPlayerRendererBufferContextId: Int32 = 1
private func registerPlayerRendererBufferContext(_ context: Atomic<AudioPlayerRendererBufferContext>) -> Int32 {
    var id: Int32 = 0
    
    let _ = audioPlayerRendererBufferContextMap.modify { contextMap in
        id = _nextPlayerRendererBufferContextId
        _nextPlayerRendererBufferContextId += 1
        
        var contextMap = contextMap
        contextMap[id] = context
        return contextMap
    }
    return id
}

private func unregisterPlayerRendererBufferContext(_ id: Int32) {
    let _ = audioPlayerRendererBufferContextMap.modify { contextMap in
        var contextMap = contextMap
        let _ = contextMap.removeValue(forKey: id)
        return contextMap
    }
}

private func withPlayerRendererBuffer(_ id: Int32, _ f: (Atomic<AudioPlayerRendererBufferContext>) -> Void) {
    audioPlayerRendererBufferContextMap.with { contextMap in
        if let context = contextMap[id] {
            f(context)
        }
    }
}

private let kOutputBus: UInt32 = 0

#if DEBUG
enum MediaPlayerAudioDebug {
    static var renderedBytes: Int64 = 0
}
#endif

private func rendererInputProcPlayer(refCon: UnsafeMutableRawPointer, ioActionFlags _: UnsafeMutablePointer<AudioUnitRenderActionFlags>, inTimeStamp _: UnsafePointer<AudioTimeStamp>, inBusNumber _: UInt32, inNumberFrames _: UInt32, ioData: UnsafeMutablePointer<AudioBufferList>?) -> OSStatus {
    guard let ioData = ioData else {
        return noErr
    }
    
    let bufferList = UnsafeMutableAudioBufferListPointer(ioData)
    
    var rendererFillOffset = (0, 0)
    var notifyLowWater: (() -> Void)?
    var updatedRate: (() -> Void)?
    
    withPlayerRendererBuffer(Int32(intptr_t(bitPattern: refCon)), { context in
        context.with { context in
            switch context.state {
            case let .playing(rate, didSetRate):
                if context.buffer.availableBytes != 0 {
                    let sampleIndex = context.bufferMaxChannelSampleIndex - Int64(context.buffer.availableBytes / (2 *
                        2))
                    
                    if !didSetRate {
                        context.state = .playing(rate: rate, didSetRate: true)
                        let masterClock: CMClockOrTimebase = CMTimebaseGetMaster(context.timebase)!
                        CMTimebaseSetRateAndAnchorTime(context.timebase, rate: rate, anchorTime: CMTimeMake(value: sampleIndex, timescale: 44100), immediateMasterTime: CMSyncGetTime(masterClock))
                        updatedRate = context.updatedRate
                    } else {
                        context.renderTimestampTick += 1
                        if context.renderTimestampTick % 1000 == 0 {
                            let delta = (Double(sampleIndex) / 44100.0) - CMTimeGetSeconds(CMTimebaseGetTime(context.timebase))
                            if delta > 0.01 {
                                CMTimebaseSetTime(context.timebase, time: CMTimeMake(value: sampleIndex, timescale: 44100))
                                updatedRate = context.updatedRate
                            }
                        }
                    }
                    
                    let rendererBuffer = context.buffer
                    
                    while rendererFillOffset.0 < bufferList.count {
                        if let bufferData = bufferList[rendererFillOffset.0].mData {
                            let bufferDataSize = Int(bufferList[rendererFillOffset.0].mDataByteSize)
                            
                            let dataOffset = rendererFillOffset.1
                            if dataOffset == bufferDataSize {
                                rendererFillOffset = (rendererFillOffset.0 + 1, 0)
                                continue
                            }
                            
                            let consumeCount = bufferDataSize - dataOffset
                            
                            let actualConsumedCount = rendererBuffer.dequeue(bufferData.advanced(by: dataOffset), count: consumeCount)
                            rendererFillOffset.1 += actualConsumedCount
                            #if DEBUG
                            MediaPlayerAudioDebug.renderedBytes &+= Int64(actualConsumedCount)
                            #endif
                            
                            if actualConsumedCount == 0 {
                                context.waitForSamples(rate: rate)
                                break
                            }
                        } else {
                            break
                        }
                    }
                } else if didSetRate {
                    context.waitForSamples(rate: rate)
                }

                if !context.notifiedLowWater {
                    let availableBytes = context.buffer.availableBytes
                    if availableBytes <= context.lowWaterSize {
                        context.notifiedLowWater = true
                        notifyLowWater = context.notifyLowWater
                    }
                }
            case .paused:
                break
            }
        }
    })
    
    for i in rendererFillOffset.0 ..< bufferList.count {
        var dataOffset = 0
        if i == rendererFillOffset.0 {
            dataOffset = rendererFillOffset.1
        }
        if let data = bufferList[i].mData {
            memset(data.advanced(by: dataOffset), 0, Int(bufferList[i].mDataByteSize) - dataOffset)
        }
    }
    
    if let notifyLowWater = notifyLowWater {
        notifyLowWater()
    }
    
    if let updatedRate = updatedRate {
        updatedRate()
    }
    
    return noErr
}

private final class RequestingFramesContext {
    let queue: DispatchQueue
    let takeFrame: () -> MediaTrackFrameResult
    var isReading = false

    init(queue: DispatchQueue, takeFrame: @escaping () -> MediaTrackFrameResult) {
        self.queue = queue
        self.takeFrame = takeFrame
    }
}

private final class AudioPlayerRendererContext {
    let audioStreamDescription: AudioStreamBasicDescription
    let audioFeatureTap: (any MediaPlayerAudioTap)?
    private var primedAudioFeaturesActivation = -1
    private var restartAudioFeatures = true
    let bufferSizeInSeconds: Int = 5
    let lowWaterSizeInSeconds: Int = 2
    
    let updatedRate: () -> Void
    
    var paused = true
    var baseRate: Double
    var volume: Float
    
    var audioGraph: AUGraph?
    var timePitchAudioUnit: AudioComponentInstance?
    var outputAudioUnit: AudioComponentInstance?
    var isGraphRunning: Bool = false
    var idleStopTimer: SwiftSignalKit.Timer?
    static let idleStopDelay: Double = 3.0
    
    var bufferContextId: Int32!
    let bufferContext: Atomic<AudioPlayerRendererBufferContext>
    
    var requestingFramesContext: RequestingFramesContext?
    
    init(controlTimebase: CMTimebase, baseRate: Double, volume: Float, audioFeatureTap: (any MediaPlayerAudioTap)?, updatedRate: @escaping () -> Void) {
        assert(audioPlayerRendererQueue.isCurrent())
        
        self.baseRate = baseRate
        
        self.updatedRate = updatedRate
        self.volume = volume
        
        self.audioFeatureTap = audioFeatureTap
        self.audioStreamDescription = audioRendererNativeStreamDescription()
        
        let bufferSize = Int(self.audioStreamDescription.mSampleRate) * self.bufferSizeInSeconds * Int(self.audioStreamDescription.mBytesPerFrame)
        let lowWaterSize = Int(self.audioStreamDescription.mSampleRate) * self.lowWaterSizeInSeconds * Int(self.audioStreamDescription.mBytesPerFrame)
        
        var notifyLowWater: () -> Void = { }
        
        self.bufferContext = Atomic(value: AudioPlayerRendererBufferContext(timebase: controlTimebase, buffer: RingByteBuffer(size: bufferSize), lowWaterSize: lowWaterSize, notifyLowWater: {
            notifyLowWater()
        }, updatedRate: {
            updatedRate()
        }))
        self.bufferContextId = registerPlayerRendererBufferContext(self.bufferContext)
        
        notifyLowWater = { [weak self] in
            audioPlayerRendererQueue.async {
                if let strongSelf = self {
                    strongSelf.checkBuffer()
                }
            }
        }
    }
    
    deinit {
        unregisterPlayerRendererBufferContext(self.bufferContextId)
        
        self.closeAudioUnit()
    }
    
    fileprivate func setBaseRate(_ baseRate: Double) {
        if !self.baseRate.isEqual(to: baseRate) {
            self.baseRate = baseRate
            if let timePitchAudioUnit = self.timePitchAudioUnit {
                AudioUnitSetParameter(timePitchAudioUnit, kTimePitchParam_Rate, kAudioUnitScope_Global, 0, Float32(baseRate), 0)
            }
            self.bufferContext.with { context in
                if case .playing = context.state {
                    context.state = .playing(rate: baseRate, didSetRate: false)
                }
            }
            self.resumeClockAfterAudioEnd()
        }
    }

    private func resumeClockAfterAudioEnd() {
        let changed = self.bufferContext.with { context -> Bool in
            guard context.reachedAudioEnd, case let .playing(rate, _) = context.state,
                  context.buffer.availableBytes == 0, context.overflowData.isEmpty,
                  CMTimebaseGetRate(context.timebase) != rate else { return false }
            return CMTimebaseSetRate(context.timebase, rate: rate) == noErr
        }
        if changed {
            self.updatedRate()
        }
    }
    
    fileprivate func setRate(_ rate: Double) {
        assert(audioPlayerRendererQueue.isCurrent())
        
        if !rate.isZero && self.paused {
            self.start()
        }
        
        let baseRate = self.baseRate
        
        if rate.isZero {
            self.scheduleIdleStop()
        } else {
            self.idleStopTimer?.invalidate()
            self.idleStopTimer = nil
            if let audioGraph = self.audioGraph, !self.isGraphRunning {
                if AUGraphStart(audioGraph) == noErr {
                    self.isGraphRunning = true
                } else {
                    self.closeAudioUnit()
                    self.startAudioUnit()
                }
            }
        }
        
        self.bufferContext.with { context in
            if !rate.isZero {
                if case .playing = context.state {
                } else {
                    context.state = .playing(rate: baseRate, didSetRate: false)
                }
            } else {
                context.state = .paused
                CMTimebaseSetRate(context.timebase, rate: 0.0)
            }
        }
        self.resumeClockAfterAudioEnd()
    }
    


    
    private func scheduleIdleStop() {
        guard self.idleStopTimer == nil, self.audioGraph != nil, self.isGraphRunning else { return }
        let timer = SwiftSignalKit.Timer(timeout: AudioPlayerRendererContext.idleStopDelay, repeat: false, completion: { [weak self] in
            guard let self else {
                return
            }
            self.idleStopTimer = nil
            let isPaused = self.bufferContext.with { context -> Bool in
                if case .paused = context.state {
                    return true
                } else {
                    return false
                }
            }
            if isPaused, let audioGraph = self.audioGraph, self.isGraphRunning {
                AUGraphStop(audioGraph)
                self.isGraphRunning = false
            }
        }, queue: audioPlayerRendererQueue)
        self.idleStopTimer = timer
        timer.start()
    }
    
    fileprivate var isOutputRunning: Bool {
        guard let outputAudioUnit = self.outputAudioUnit else {
            return false
        }
        var running: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        AudioUnitGetProperty(outputAudioUnit, kAudioOutputUnitProperty_IsRunning, kAudioUnitScope_Global, 0, &running, &size)
        return running != 0
    }
    
    fileprivate func flushBuffers(at timestamp: CMTime, completion: () -> Void) {
        assert(audioPlayerRendererQueue.isCurrent())
        restartAudioFeatures = true
        
        self.bufferContext.with { context in
            context.reachedAudioEnd = false
            context.buffer.clear()
            context.bufferMaxChannelSampleIndex = 0
            context.notifiedLowWater = false
            context.overflowData = Data()
            context.overflowDataMaxChannelSampleIndex = 0
            if self.isGraphRunning, case .paused = context.state, CMTimebaseGetRate(context.timebase) != 0 {
                CMTimebaseSetRate(context.timebase, rate: 0)
            }
            CMTimebaseSetTime(context.timebase, time: timestamp)
            
            switch context.state {
            case let .playing(rate, _):
                context.state = .playing(rate: rate, didSetRate: false)
            case .paused:
                break
            }
        }
        
        completion()
    }
    
    fileprivate func start() {
        assert(audioPlayerRendererQueue.isCurrent())
        
        if self.paused {
            self.paused = false
            self.startAudioUnit()
        }
    }
    
    fileprivate func stop() {
        assert(audioPlayerRendererQueue.isCurrent())
        
        if !self.paused {
            self.paused = true
            self.setRate(0.0)
            self.closeAudioUnit()
        }
    }
    
    private func startAudioUnit() {
        assert(audioPlayerRendererQueue.isCurrent())
        
        if self.audioGraph == nil {
            var maybeAudioGraph: AUGraph?
            guard NewAUGraph(&maybeAudioGraph) == noErr, let audioGraph = maybeAudioGraph else {
                return
            }
            
            var converterNode: AUNode = 0
            var converterDescription = AudioComponentDescription()
            converterDescription.componentType = kAudioUnitType_FormatConverter
            converterDescription.componentSubType = kAudioUnitSubType_AUConverter
            converterDescription.componentManufacturer = kAudioUnitManufacturer_Apple
            guard AUGraphAddNode(audioGraph, &converterDescription, &converterNode) == noErr else {
                return
            }
            
            var timePitchNode: AUNode = 0
            var timePitchDescription = AudioComponentDescription()
            timePitchDescription.componentType = kAudioUnitType_FormatConverter
            timePitchDescription.componentSubType = kAudioUnitSubType_AUiPodTimeOther
            timePitchDescription.componentManufacturer = kAudioUnitManufacturer_Apple
            guard AUGraphAddNode(audioGraph, &timePitchDescription, &timePitchNode) == noErr else {
                return
            }
            
            var outputNode: AUNode = 0
            var outputDesc = AudioComponentDescription()
            outputDesc.componentType = kAudioUnitType_Output
            outputDesc.componentSubType = kAudioUnitSubType_HALOutput
            outputDesc.componentFlags = 0
            outputDesc.componentFlagsMask = 0
            outputDesc.componentManufacturer = kAudioUnitManufacturer_Apple
            guard AUGraphAddNode(audioGraph, &outputDesc, &outputNode) == noErr else {
                return
            }
            
            guard AUGraphOpen(audioGraph) == noErr else {
                return
            }
            
            guard AUGraphConnectNodeInput(audioGraph, converterNode, 0, timePitchNode, 0) == noErr else {
                return
            }
            
            guard AUGraphConnectNodeInput(audioGraph, timePitchNode, 0, outputNode, 0) == noErr else {
                return
            }
            
            var maybeConverterAudioUnit: AudioComponentInstance?
            guard AUGraphNodeInfo(audioGraph, converterNode, &converterDescription, &maybeConverterAudioUnit) == noErr, let converterAudioUnit = maybeConverterAudioUnit else {
                return
            }
            
            var maybeTimePitchAudioUnit: AudioComponentInstance?
            guard AUGraphNodeInfo(audioGraph, timePitchNode, &timePitchDescription, &maybeTimePitchAudioUnit) == noErr, let timePitchAudioUnit = maybeTimePitchAudioUnit else {
                return
            }
            AudioUnitSetParameter(timePitchAudioUnit, kTimePitchParam_Rate, kAudioUnitScope_Global, 0, Float32(self.baseRate), 0)
            
            var maybeOutputAudioUnit: AudioComponentInstance?
            guard AUGraphNodeInfo(audioGraph, outputNode, &outputDesc, &maybeOutputAudioUnit) == noErr, let outputAudioUnit = maybeOutputAudioUnit else {
                return
            }
            
            var outputAudioFormat = audioRendererNativeStreamDescription()
            
            AudioUnitSetProperty(converterAudioUnit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &outputAudioFormat, UInt32(MemoryLayout<AudioStreamBasicDescription>.size))
            
            var streamFormat = AudioStreamBasicDescription()
            AudioUnitSetProperty(converterAudioUnit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &streamFormat, UInt32(MemoryLayout<AudioStreamBasicDescription>.size))
            AudioUnitSetProperty(timePitchAudioUnit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &streamFormat, UInt32(MemoryLayout<AudioStreamBasicDescription>.size))
            AudioUnitSetProperty(converterAudioUnit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &streamFormat, UInt32(MemoryLayout<AudioStreamBasicDescription>.size))
            
            var callbackStruct = AURenderCallbackStruct()
            callbackStruct.inputProc = rendererInputProcPlayer
            callbackStruct.inputProcRefCon = UnsafeMutableRawPointer(bitPattern: intptr_t(self.bufferContextId))
            
            guard AUGraphSetNodeInputCallback(audioGraph, converterNode, 0, &callbackStruct) == noErr else {
                return
            }
            
            var one: UInt32 = 1
            guard AudioUnitSetProperty(outputAudioUnit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, kOutputBus, &one, 4) == noErr else {
                return
            }
            
            AudioUnitSetParameter(outputAudioUnit, kHALOutputParam_Volume, kAudioUnitScope_Output, kOutputBus, perceptualAudioGain(for: volume), 0)
                        
//            guard AudioUnitSetParameter(outputAudioUnit, kHALOutputParam_Volume, kAudioUnitScope_Output, kOutputBus, 0.1, 0) == noErr else {
//                return
//            }
            
            var maximumFramesPerSlice: UInt32 = 4096
            AudioUnitSetProperty(converterAudioUnit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maximumFramesPerSlice, 4)
            AudioUnitSetProperty(timePitchAudioUnit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maximumFramesPerSlice, 4)
            AudioUnitSetProperty(outputAudioUnit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maximumFramesPerSlice, 4)
            
            guard AUGraphInitialize(audioGraph) == noErr else {
                return
            }
            
            self.audioGraph = audioGraph
            self.timePitchAudioUnit = timePitchAudioUnit
            self.outputAudioUnit = outputAudioUnit
        }
        audioSessionAcquired()
    }
    
    
    
    func setVolume(_ volume: Float)  {
        assert(audioPlayerRendererQueue.isCurrent())
        self.volume = volume
        if let outputAudioUnit = outputAudioUnit {
            AudioUnitSetParameter(outputAudioUnit, kHALOutputParam_Volume, kAudioUnitScope_Output, kOutputBus, perceptualAudioGain(for: self.volume), 0)
           
        }
    }
    
    private func audioSessionAcquired() {
        assert(audioPlayerRendererQueue.isCurrent())
        
        if let audioGraph = self.audioGraph {
            guard AUGraphStart(audioGraph) == noErr else {
                self.closeAudioUnit(clearBuffer: false)
                return
            }
            self.isGraphRunning = true
        }
    }
    
    func outputChanged() {
        assert(audioPlayerRendererQueue.isCurrent())
        guard !self.paused else { return }
        self.closeAudioUnit(clearBuffer: false)
        self.paused = true
        let resume = self.bufferContext.with { context -> Bool in
            guard case let .playing(rate, _) = context.state else { return false }
            if context.buffer.availableBytes > 0 {
                CMTimebaseSetRate(context.timebase, rate: 0)
            }
            context.state = .playing(rate: rate, didSetRate: false)
            return true
        }
        if resume {
            self.start()
        }
    }

    private func closeAudioUnit(clearBuffer: Bool = true) {
        assert(audioPlayerRendererQueue.isCurrent())
        
        self.idleStopTimer?.invalidate()
        self.idleStopTimer = nil
        self.isGraphRunning = false
        
        if let audioGraph = self.audioGraph {
            var status = noErr
            
            if clearBuffer {
                self.bufferContext.with { context in
                    context.buffer.clear()
                }
            }
            
            status = AUGraphStop(audioGraph)
            if status != noErr {
                Logger.shared.log("AudioPlayerRenderer", "AUGraphStop error \(status)")
            }
            
            status = AUGraphUninitialize(audioGraph)
            if status != noErr {
                Logger.shared.log("AudioPlayerRenderer", "AUGraphUninitialize error \(status)")
            }
            
            status = AUGraphClose(audioGraph)
            if status != noErr {
                Logger.shared.log("AudioPlayerRenderer", "AUGraphClose error \(status)")
            }
            
            status = DisposeAUGraph(audioGraph)
            if status != noErr {
                Logger.shared.log("AudioPlayerRenderer", "DisposeAUGraph error \(status)")
            }
            
            self.audioGraph = nil
            self.outputAudioUnit = nil
            self.timePitchAudioUnit = nil
        }
    }
    
    func primeAudioFeatures() {
        assert(audioPlayerRendererQueue.isCurrent())
        guard let tap = audioFeatureTap, tap.tapIsActive else { return }
        let activation = tap.tapActivation
        guard primedAudioFeaturesActivation != activation else { return }
        primedAudioFeaturesActivation = activation
        restartAudioFeatures = true

        let (span, end, overflow) = bufferContext.with { context in
            (context.buffer.tailSpan(), context.bufferMaxChannelSampleIndex, context.overflowData)
        }
        if let bytes = span.bytes, span.count > 0 {
            tap.feedAudioTap(Data(bytes: bytes, count: span.count), sampleIndex: end - Int64(span.count / 4), restart: true)
            restartAudioFeatures = false
        }
        if !overflow.isEmpty {
            tap.feedAudioTap(overflow, sampleIndex: end, restart: restartAudioFeatures)
            restartAudioFeatures = false
        }
    }

    func checkBuffer() {
        assert(audioPlayerRendererQueue.isCurrent())
        
        while true {
            let bytesToRequest = self.bufferContext.with { context -> Int in
                let availableBytes = context.buffer.availableBytes
                if availableBytes <= context.lowWaterSize {
                    return context.buffer.size - availableBytes
                } else {
                    return 0
                }
            }
            
            if bytesToRequest == 0 {
                self.bufferContext.with { context in
                    context.notifiedLowWater = false
                }
                break
            }
            
            let overflow = self.bufferContext.with { context -> (Data, Int64)? in
                let takeLength = min(context.overflowData.count, bytesToRequest)
                guard takeLength > 0 else { return nil }
                let start = context.overflowDataMaxChannelSampleIndex - Int64(context.overflowData.count / 4)
                if takeLength == context.overflowData.count {
                    let data = context.overflowData
                    context.overflowData = Data()
                    return (data, start)
                }
                let data = context.overflowData.subdata(in: 0 ..< takeLength)
                context.overflowData.removeSubrange(0 ..< takeLength)
                return (data, start)
            }
            if let (data, sampleIndex) = overflow {
                self.enqueueSamples(data, sampleIndex: sampleIndex)
                continue
            }
            
            if let requestingFramesContext = self.requestingFramesContext {
                guard !requestingFramesContext.isReading else { return }
                requestingFramesContext.isReading = true
                requestingFramesContext.queue.async { [weak self, weak requestingFramesContext] in
                    guard let requestingFramesContext else { return }
                    let takenFrame = requestingFramesContext.takeFrame()
                    audioPlayerRendererQueue.async {
                        guard let self, self.requestingFramesContext === requestingFramesContext else { return }
                        requestingFramesContext.isReading = false
                        switch takenFrame {
                        case let .frame(frame):
                            if let dataBuffer = CMSampleBufferGetDataBuffer(frame.sampleBuffer) {
                                let dataLength = CMBlockBufferGetDataLength(dataBuffer)
                                let takeLength = min(dataLength, bytesToRequest)
                                
                                let pts = CMSampleBufferGetPresentationTimeStamp(frame.sampleBuffer)
                                let bufferSampleIndex: Int64
                                if pts.value == Int64.min {
                                    bufferSampleIndex = self.bufferContext.with { $0.bufferMaxChannelSampleIndex }
                                } else {
                                    bufferSampleIndex = CMTimeConvertScale(pts, timescale: 44100, method: .roundAwayFromZero).value
                                }
                                
                                self.primeAudioFeatures()
                                let bytes = malloc(takeLength)!
                                CMBlockBufferCopyDataBytes(dataBuffer, atOffset: 0, dataLength: takeLength, destination: bytes)
                                let samples = Data(bytesNoCopy: bytes, count: takeLength, deallocator: .free)
                                if let tap = self.audioFeatureTap, tap.tapIsActive {
                                    tap.feedAudioTap(samples, sampleIndex: bufferSampleIndex, restart: self.restartAudioFeatures)
                                    self.restartAudioFeatures = false
                                    if takeLength < dataLength {
                                        let tail = malloc(dataLength - takeLength)!
                                        CMBlockBufferCopyDataBytes(dataBuffer, atOffset: takeLength, dataLength: dataLength - takeLength, destination: tail)
                                        tap.feedAudioTap(Data(bytesNoCopy: tail, count: dataLength - takeLength, deallocator: .free), sampleIndex: bufferSampleIndex + Int64(takeLength / 4), restart: false)
                                    }
                                }
                                self.enqueueSamples(samples, sampleIndex: bufferSampleIndex)
                                
                                if takeLength < dataLength {
                                    self.bufferContext.with { context in
                                        let copyOffset = context.overflowData.count
                                        context.overflowDataMaxChannelSampleIndex = bufferSampleIndex + Int64(dataLength / 4)
                                        context.overflowData.count += dataLength - takeLength
                                        context.overflowData.withUnsafeMutableBytes { (bytes: UnsafeMutablePointer<UInt8>) -> Void in
                                            CMBlockBufferCopyDataBytes(dataBuffer, atOffset: takeLength, dataLength: dataLength - takeLength, destination: bytes.advanced(by: copyOffset))
                                        }
                                    }
                                }
                                
                                self.checkBuffer()
                            } else {
                                assertionFailure()
                            }
                        case .restoreState:
                            assertionFailure()
                            self.checkBuffer()
                            break
                        case .skipFrame:
                            self.checkBuffer()
                            break
                        case .noFrames:
                            self.requestingFramesContext = nil
                        case .finished:
                            self.requestingFramesContext = nil
                            self.bufferContext.with { $0.reachedAudioEnd = true }
                            self.resumeClockAfterAudioEnd()
                        }
                    }
                }
            } else {
                self.bufferContext.with { context in
                    context.notifiedLowWater = false
                }
            }
            
            break
        }
    }
    
    private func enqueueSamples(_ data: Data, sampleIndex: Int64) {
        assert(audioPlayerRendererQueue.isCurrent())
        
        self.bufferContext.with { context in
            let bytesToCopy = min(context.buffer.size - context.buffer.availableBytes, data.count)
            data.withUnsafeBytes { (bytes: UnsafePointer<UInt8>) -> Void in
                let _ = context.buffer.enqueue(UnsafeRawPointer(bytes), count: bytesToCopy)
                context.bufferMaxChannelSampleIndex = sampleIndex + Int64(data.count / (2 * 2))
            }
        }
    }
    
    fileprivate func beginRequestingFrames(queue: DispatchQueue, takeFrame: @escaping () -> MediaTrackFrameResult) {
        assert(audioPlayerRendererQueue.isCurrent())
        
        if let _ = self.requestingFramesContext {
            return
        }
        
        self.bufferContext.with { $0.reachedAudioEnd = false }
        self.requestingFramesContext = RequestingFramesContext(queue: queue, takeFrame: takeFrame)
        
        self.checkBuffer()
    }
    
    func endRequestingFrames() {
        assert(audioPlayerRendererQueue.isCurrent())
        
        self.requestingFramesContext = nil
    }
}

private func audioRendererNativeStreamDescription() -> AudioStreamBasicDescription {
    var canonicalBasicStreamDescription = AudioStreamBasicDescription()
    canonicalBasicStreamDescription.mSampleRate = 44100.00
    canonicalBasicStreamDescription.mFormatID = kAudioFormatLinearPCM
    canonicalBasicStreamDescription.mFormatFlags = kAudioFormatFlagIsSignedInteger | kAudioFormatFlagsNativeEndian | kAudioFormatFlagIsPacked
    canonicalBasicStreamDescription.mFramesPerPacket = 1
    canonicalBasicStreamDescription.mChannelsPerFrame = 2
    canonicalBasicStreamDescription.mBytesPerFrame = 2 * 2
    canonicalBasicStreamDescription.mBitsPerChannel = 8 * 2
    canonicalBasicStreamDescription.mBytesPerPacket = 2 * 2
    return canonicalBasicStreamDescription
}

public struct AudioAddress {
    public static var outputDevice = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                         mScope: kAudioObjectPropertyScopeGlobal,
                                                         mElement: kAudioObjectPropertyElementMaster)
    
    public static var nominalSampleRates = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamFormat,
                                                         mScope: kAudioObjectPropertyScopeOutput,
                                                         mElement: kAudioObjectPropertyElementMaster)

    
    public static var inputDevice = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                         mScope: kAudioObjectPropertyScopeGlobal,
                                                         mElement: kAudioObjectPropertyElementMaster)
    
    public static var devices = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                                         mScope: kAudioObjectPropertyScopeGlobal,
                                                         mElement: kAudioObjectPropertyElementMaster)

}

public enum AudioNotification: String {
    case audioDevicesDidChange
    case audioInputDeviceDidChange
    case audioOutputDeviceDidChange
    case mixStereo
    
    public var stringValue: String {
        return "Audio" + rawValue
    }
    
    public var notificationName: NSNotification.Name {
        return NSNotification.Name(stringValue)
    }
}

public struct AudioListener {
    public static var output: AudioObjectPropertyListenerProc = { _, _, _, _ in
        NotificationCenter.default.post(name: AudioNotification.audioOutputDeviceDidChange.notificationName, object: nil)
        return 0
    }
    public static var input: AudioObjectPropertyListenerProc = { _, _, _, _ in
        NotificationCenter.default.post(name: AudioNotification.audioInputDeviceDidChange.notificationName, object: nil)
        return 0
    }
    public static var devices: AudioObjectPropertyListenerProc = { _, _, _, _ in
        NotificationCenter.default.post(name: AudioNotification.audioDevicesDidChange.notificationName, object: nil)
        return 0
    }
    
    private static let registrationsLock = NSLock()
    private static var outputRegistrations: Int = 0
    private static var outputListenerRegistered: Bool = false
    
    public static func retainOutputListener() {
        registrationsLock.lock()
        outputRegistrations += 1
        if !outputListenerRegistered {
            outputListenerRegistered = AudioObjectAddPropertyListener(AudioObjectID(kAudioObjectSystemObject), &AudioAddress.outputDevice, AudioListener.output, nil) == noErr
        }
        registrationsLock.unlock()
    }
    
    public static func releaseOutputListener() {
        registrationsLock.lock()
        outputRegistrations -= 1
        if outputRegistrations == 0, outputListenerRegistered {
            AudioObjectRemovePropertyListener(AudioObjectID(kAudioObjectSystemObject), &AudioAddress.outputDevice, AudioListener.output, nil)
            outputListenerRegistered = false
        }
        registrationsLock.unlock()
    }
}


public final class MediaPlayerAudioRenderer {
    private var context: AudioPlayerRendererContext?
    
    let audioTimebase: CMTimebase
    
    public init(playAndRecord _: Bool, forceAudioToSpeaker _: Bool, baseRate: Double, volume: Float, audioFeatureTap: (any MediaPlayerAudioTap)? = nil, updatedRate: @escaping () -> Void, audioPaused _: @escaping () -> Void) {
        
        
        audioPlayerRendererQueue.sync{}
        
        var audioClock: CMClock?
        
        var deviceId:AudioDeviceID = AudioDeviceID()
        var deviceIdRequest:AudioObjectPropertyAddress  = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMaster)
        var deviceIdSize:UInt32 = UInt32(MemoryLayout<AudioDeviceID>.size)
        
         _ = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &deviceIdRequest, 0, nil, &deviceIdSize, &deviceId)
        
        CMAudioDeviceClockCreateFromAudioDeviceID(allocator: kCFAllocatorDefault, deviceID: deviceId, clockOut: &audioClock)

        if audioClock == nil {
            CMAudioDeviceClockCreate(allocator: nil, deviceUID: nil, clockOut: &audioClock)
        }
        
        
        var audioTimebase: CMTimebase?
        if let audioClock = audioClock {
            audioTimebase = createTimebaseWithClock(audioClock)?.takeRetainedValue()
        }

        if audioTimebase == nil {
            audioTimebase = createTimebase()?.takeRetainedValue()
        }
        
        let timebase = audioTimebase!
        
        
      //  AudioAddress.outputDevice
        
        self.audioTimebase = timebase
        CMTimebaseSetRate(self.audioTimebase, rate: baseRate)
        audioPlayerRendererQueue.async {
            let context = AudioPlayerRendererContext(controlTimebase: timebase, baseRate: baseRate, volume: volume, audioFeatureTap: audioFeatureTap, updatedRate: updatedRate)
            self.context = context
            context.setVolume(volume)
        }
        
        AudioListener.retainOutputListener()
        
        
        NotificationCenter.default.addObserver(self, selector: #selector(handleNotification(_:)), name: AudioNotification.audioOutputDeviceDidChange.notificationName, object: nil)
        

        NotificationCenter.default.addObserver(self, selector: #selector(handleNotification(_:)), name: AudioNotification.mixStereo.notificationName, object: nil)

    }
    
    @objc private func handleNotification(_: Notification) {
        self.withContext { $0.outputChanged() }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        AudioListener.releaseOutputListener()
        let handoff = QueueHandoff(self.context)
        self.context = nil
        audioPlayerRendererQueue.async {
            _ = handoff.take()
        }
    }
    
    private func withContext(_ action: @escaping (AudioPlayerRendererContext) -> Void) {
        audioPlayerRendererQueue.async {
            if let context = self.context {
                action(context)
            }
        }
    }

    public func start() {
        self.withContext { context in
            guard context.paused else { return }
            context.start()
            context.setRate(0)
        }
    }
    
    public func stop() {
        audioPlayerRendererQueue.async {
            if let context = self.context {
                context.stop()
            }
        }
    }
    
    func setVolume(_ volume: Float) {
        audioPlayerRendererQueue.async {
            if let context = self.context {
                context.setVolume(volume)
            }
        }
    }
    
    public func setRate(_ rate: Double) {
        audioPlayerRendererQueue.async {
            if let context = self.context {
                context.setRate(rate)
            }
        }
    }
    
    public func isOutputRunning(_ completion: @escaping (Bool) -> Void) {
        audioPlayerRendererQueue.async {
            if let context = self.context {
                completion(context.isOutputRunning)
            } else {
                completion(false)
            }
        }
    }
    
    func setBaseRate(_ baseRate: Double) {
        audioPlayerRendererQueue.async {
            if let context = self.context {
                context.setBaseRate(baseRate)
            }
        }
    }
    
    func primeAudioFeatures() {
        audioPlayerRendererQueue.async { [weak self] in
            self?.context?.primeAudioFeatures()
        }
    }

    func beginRequestingFrames(queue: DispatchQueue, takeFrame: @escaping () -> MediaTrackFrameResult) {
        audioPlayerRendererQueue.async {
            if let context = self.context {
                context.beginRequestingFrames(queue: queue, takeFrame: takeFrame)
            }
        }
    }

    func endRequestingFrames() {
        audioPlayerRendererQueue.async {
            if let context = self.context {
                context.endRequestingFrames()
            }
        }
    }


    func flushBuffers(at timestamp: CMTime, completion: @escaping () -> Void) {
        audioPlayerRendererQueue.async {
            if let context = self.context {
                context.flushBuffers(at: timestamp, completion: completion)
            }
        }
    }
}
