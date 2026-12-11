import IdentifiedEquatable
import Cocoa
import Foundation
import SwiftSignalKit
import CoreMedia
import AVFoundation
import TelegramCore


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


public func temporaryMediaPath(_ name: String, _ ext: String) -> String {
    return NSTemporaryDirectory() + name + "_" + UUID().uuidString + "." + ext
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


public enum AudioRecordingState: ValueEquatable {
    case paused(duration: Double)
    case recording(duration: Double, durationMediaTimestamp: Double)
    
    public func isValueEqual(to rhs: AudioRecordingState) -> Bool {
    
        let lhs = self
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

