import AudioToolbox
import Foundation
import PlatformServices

public final class MacPCMOutput: PlatformPCMOutput {
    private static let maximumFramesPerSlice: UInt32 = 4096

    private let format: PlatformPCMFormat
    private let offline: Bool
    private var graph: AUGraph?
    private var timePitchUnit: AudioUnit?
    private var outputUnit: AudioUnit?
    private var renderState: Unmanaged<MacAudioRenderState>?
    private var renderedFrames: Float64 = 0

    init?(_ format: PlatformPCMFormat, speed: Double, gain: Float, source: PlatformPCMSource, offline: Bool) {
        guard format.sampleRate > 0, (1 ... 2).contains(format.channels) else { return nil }
        self.format = format
        self.offline = offline
        let capacity = Int(Self.maximumFramesPerSlice) * format.bytesPerFrame
        let renderState = Unmanaged.passRetained(MacAudioRenderState(source: source, capacity: capacity))
        self.renderState = renderState
        guard build(speed: speed, gain: gain, refCon: renderState.toOpaque()) else {
            close()
            return nil
        }
    }

    deinit {
        close()
    }

    public var isRunning: Bool {
        guard let outputUnit else { return false }
        var running: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        AudioUnitGetProperty(outputUnit, kAudioOutputUnitProperty_IsRunning, kAudioUnitScope_Global, 0, &running, &size)
        return running != 0
    }

    public func start() -> Bool {
        guard let graph else { return false }
        return offline || AUGraphStart(graph) == noErr
    }

    public func stop() {
        if let graph, !offline {
            check(AUGraphStop(graph), "AUGraphStop")
        }
    }

    public func close() {
        if let graph {
            stop()
            check(AUGraphUninitialize(graph), "AUGraphUninitialize")
            check(AUGraphClose(graph), "AUGraphClose")
            check(DisposeAUGraph(graph), "DisposeAUGraph")
        }
        graph = nil
        timePitchUnit = nil
        outputUnit = nil
        renderState?.release()
        renderState = nil
    }

    public func setSpeed(_ speed: Double) {
        if let timePitchUnit {
            AudioUnitSetParameter(timePitchUnit, kTimePitchParam_Rate, kAudioUnitScope_Global, 0, Float32(speed), 0)
        }
    }

    public func setVolume(_ gain: Float) {
        if let outputUnit, !offline {
            AudioUnitSetParameter(outputUnit, kHALOutputParam_Volume, kAudioUnitScope_Output, 0, gain, 0)
        }
    }

    public func render(frames: Int) -> [Float] {
        guard offline, let outputUnit, frames > 0, frames <= Int(Self.maximumFramesPerSlice) else { return [] }
        let buffers = AudioBufferList.allocate(maximumBuffers: 2)
        var channels = [[Float]](repeating: [Float](repeating: 0, count: frames), count: 2)
        defer { free(buffers.unsafeMutablePointer) }
        var flags = AudioUnitRenderActionFlags()
        var time = AudioTimeStamp()
        time.mSampleTime = renderedFrames
        time.mFlags = .sampleTimeValid
        let status = channels[0].withUnsafeMutableBufferPointer { left in
            channels[1].withUnsafeMutableBufferPointer { right in
                buffers[0] = AudioBuffer(left, numberOfChannels: 1)
                buffers[1] = AudioBuffer(right, numberOfChannels: 1)
                return AudioUnitRender(outputUnit, &flags, &time, 0, UInt32(frames), buffers.unsafeMutablePointer)
            }
        }
        guard status == noErr else { return [] }
        renderedFrames += Float64(frames)
        return (0 ..< frames).flatMap { [channels[0][$0], channels[1][$0]] }
    }

    private func build(speed: Double, gain: Float, refCon: UnsafeMutableRawPointer) -> Bool {
        var newGraph: AUGraph?
        guard NewAUGraph(&newGraph) == noErr, let graph = newGraph else { return false }
        self.graph = graph

        var converterDescription = Self.description(kAudioUnitType_FormatConverter, kAudioUnitSubType_AUConverter)
        var timePitchDescription = Self.description(kAudioUnitType_FormatConverter, kAudioUnitSubType_AUiPodTimeOther)
        var outputDescription = Self.description(kAudioUnitType_Output, offline ? kAudioUnitSubType_GenericOutput : kAudioUnitSubType_HALOutput)
        var converterNode: AUNode = 0
        var timePitchNode: AUNode = 0
        var outputNode: AUNode = 0
        var converterUnit: AudioUnit?
        var timePitchUnit: AudioUnit?
        var outputUnit: AudioUnit?
        guard AUGraphAddNode(graph, &converterDescription, &converterNode) == noErr,
              AUGraphAddNode(graph, &timePitchDescription, &timePitchNode) == noErr,
              AUGraphAddNode(graph, &outputDescription, &outputNode) == noErr,
              AUGraphOpen(graph) == noErr,
              AUGraphConnectNodeInput(graph, converterNode, 0, timePitchNode, 0) == noErr,
              AUGraphConnectNodeInput(graph, timePitchNode, 0, outputNode, 0) == noErr,
              AUGraphNodeInfo(graph, converterNode, nil, &converterUnit) == noErr,
              AUGraphNodeInfo(graph, timePitchNode, nil, &timePitchUnit) == noErr,
              AUGraphNodeInfo(graph, outputNode, nil, &outputUnit) == noErr,
              let converterUnit, let timePitchUnit, let outputUnit else { return false }
        self.timePitchUnit = timePitchUnit
        self.outputUnit = outputUnit
        setSpeed(speed)

        var streamDescription = AudioStreamBasicDescription(
            mSampleRate: Float64(format.sampleRate), mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagsNativeEndian | kAudioFormatFlagIsPacked,
            mBytesPerPacket: UInt32(format.bytesPerFrame), mFramesPerPacket: 1, mBytesPerFrame: UInt32(format.bytesPerFrame),
            mChannelsPerFrame: UInt32(format.channels), mBitsPerChannel: 16, mReserved: 0)
        AudioUnitSetProperty(converterUnit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &streamDescription,
                             UInt32(MemoryLayout<AudioStreamBasicDescription>.size))

        var callback = AURenderCallbackStruct(inputProc: macAudioRender, inputProcRefCon: refCon)
        guard AUGraphSetNodeInputCallback(graph, converterNode, 0, &callback) == noErr else { return false }

        if !offline {
            var one: UInt32 = 1
            guard AudioUnitSetProperty(outputUnit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &one, 4) == noErr else { return false }
        }
        setVolume(gain)

        var maximumFramesPerSlice = Self.maximumFramesPerSlice
        for unit in [converterUnit, timePitchUnit, outputUnit] {
            AudioUnitSetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maximumFramesPerSlice, 4)
        }
        return AUGraphInitialize(graph) == noErr
    }

    private static func description(_ type: OSType, _ subtype: OSType) -> AudioComponentDescription {
        AudioComponentDescription(componentType: type, componentSubType: subtype, componentManufacturer: kAudioUnitManufacturer_Apple,
                                  componentFlags: 0, componentFlagsMask: 0)
    }

    private func check(_ status: OSStatus, _ operation: String) {
        if status != noErr {
            NSLog("MacPCMOutput: %@ error %d", operation, status)
        }
    }
}

private final class MacAudioRenderState {
    let source: PlatformPCMSource
    var bytes: [UInt8]

    init(source: PlatformPCMSource, capacity: Int) {
        self.source = source
        self.bytes = [UInt8](repeating: 0, count: capacity)
    }
}

private func macAudioRender(refCon: UnsafeMutableRawPointer, ioActionFlags _: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
                            inTimeStamp _: UnsafePointer<AudioTimeStamp>, inBusNumber _: UInt32, inNumberFrames _: UInt32,
                            ioData: UnsafeMutablePointer<AudioBufferList>?) -> OSStatus {
    guard let ioData else { return noErr }
    let state = Unmanaged<MacAudioRenderState>.fromOpaque(refCon).takeUnretainedValue()
    for buffer in UnsafeMutableAudioBufferListPointer(ioData) {
        guard let data = buffer.mData else { continue }
        let size = Int(buffer.mDataByteSize)
        var offset = 0
        while offset < size {
            let count = min(size - offset, state.bytes.count)
            _ = state.source.render(into: &state.bytes, count: count)
            state.bytes.withUnsafeBytes { bytes in
                if let base = bytes.baseAddress {
                    data.advanced(by: offset).copyMemory(from: base, byteCount: count)
                }
            }
            offset += count
        }
    }
    return noErr
}
