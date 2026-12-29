import Foundation
import SwiftSignalKit
import OnDeviceSpeech
import PlatformServices
import VoiceRecording

extension PreUploadManager: VoiceUpload {}

private extension RecordedAudioData {
    init(_ voice: RecordedVoice) {
        let wave = { (waveform: VoiceWaveform) in AudioWaveform(samples: waveform.samples, peak: waveform.peak) }
        self.init(duration: voice.duration, waveform: voice.waveform.map { wave($0).makeBitstream() }, displayWaveform: voice.displayWaveform.map(wave), id: voice.uploadId, path: voice.path)
    }
}

final class ManagedAudioRecorder {
    private let queue = Queue()
    private var context: VoiceRecorder?
    private let micLevelValue = ValuePromise<Float>(0.0)
    private let recordingStateValue = ValuePromise<AudioRecordingState>(.paused(duration: 0.0))
    var micLevel: Signal<Float, NoError> {
        return self.micLevelValue.get()
    }
    
    var recordingState: Signal<AudioRecordingState, NoError> {
        return self.recordingStateValue.get()
    }
    
    init(liveUploading: PreUploadManager?, path: String) {
        let level = self.micLevelValue
        let state = self.recordingStateValue
        self.queue.async {
            self.context = VoiceRecorder(path: path, queue: self.queue.queue, codec: OpusVoiceCodec(), devices: Platform.current.captureDevices, upload: liveUploading,
                                         reportLevel: { level.set($0) }, reportState: { state.set($0) })
        }
    }
    
    func perform(_ f: @escaping (VoiceRecorder) -> Void) {
        self.queue.async {
            _ = self.context.map(f)
        }
    }

    func query<T>(_ fallback: T, _ f: @escaping (VoiceRecorder) -> T) -> Signal<T, NoError> {
        return Signal { subscriber in
            self.queue.async {
                subscriber.putNext(self.context.map(f) ?? fallback)
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
    }

    func previewData() -> Signal<RecordedAudioData?, NoError> {
        return self.query(nil) { $0.takePreviewData().map(RecordedAudioData.init) }
    }
    
    func takenRecordedData(notStored: @escaping (_ duration: Double, _ kept: Double) -> Void) -> Signal<RecordedAudioData?, NoError> {
        return self.query(nil) { context in
            let voice = context.takeData()
            if let duration = context.unstoredDuration { notStored(duration, voice?.duration ?? 0) }
            return voice.map(RecordedAudioData.init)
        }
    }
    
    deinit {
        let context = Atomic(value: self.context)
        self.context = nil
        self.queue.async {
            _ = context.swap(nil)
        }
    }
}
