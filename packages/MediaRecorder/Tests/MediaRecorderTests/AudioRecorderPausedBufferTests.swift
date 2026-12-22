import AVFoundation
import SwiftSignalKit
@testable import MediaRecorder
import OnDeviceSpeech
import XCTest

final class AudioRecorderPausedBufferTests: XCTestCase {
    func testPCMBytesAreCopiedOnlyForAValidBuffer() {
        XCTAssertEqual(recorderPCMBytes(in: AudioBuffer(mNumberChannels: 1, mDataByteSize: 64, mData: nil)), [])
        let memory = malloc(4)!
        defer { free(memory) }
        memcpy(memory, [UInt8]([1, 2, 3, 4]), 4)
        XCTAssertEqual(recorderPCMBytes(in: AudioBuffer(mNumberChannels: 1, mDataByteSize: 0, mData: memory)), [])
        XCTAssertEqual(recorderPCMBytes(in: AudioBuffer(mNumberChannels: 1, mDataByteSize: 3, mData: memory)), [1, 2, 3])
        XCTAssertEqual(recorderPCMBytes(in: AudioBuffer(mNumberChannels: 1, mDataByteSize: 4, mData: memory)), [1, 2, 3, 4])
    }

    func testBufferArrivingWhilePausedIsDroppedAndDoesNotReportRecording() {
        XCTAssertTrue(Thread.isMainThread)
        let micLevel = ValuePromise<Float>(0.0)
        let recordingState = ValuePromise<AudioRecordingState>(.paused(duration: 0.0), ignoreRepeated: false)
        var states: [AudioRecordingState] = []
        let disposable = recordingState.get().start(next: { states.append($0) })
        defer { disposable.dispose() }
        let path = NSTemporaryDirectory() + "paused-buffer-\(UUID().uuidString).ogg"
        defer { try? FileManager.default.removeItem(atPath: path) }

        let context = ManagedAudioRecorderContext(queue: Queue.mainQueue(), micLevel: micLevel, recordingState: recordingState, liveUploading: nil, dataItem: DataItem(path: path))
        let size: UInt32 = 1920
        let bytes = malloc(Int(size))!
        memset(bytes, 0, Int(size))
        context.processAndDisposeAudioBuffer(AudioBuffer(mNumberChannels: 1, mDataByteSize: size, mData: bytes))

        XCTAssertFalse(states.contains { state in
            if case .recording = state {
                return true
            }
            return false
        })
    }
}
