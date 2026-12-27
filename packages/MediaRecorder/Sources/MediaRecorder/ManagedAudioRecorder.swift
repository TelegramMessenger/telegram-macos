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
    
    func start() {
        self.perform { $0.start() }
    }

    func stop() {
        self.perform { $0.stop() }
    }

    private func perform(_ f: @escaping (VoiceRecorder) -> Void) {
        self.queue.async {
            _ = self.context.map(f)
        }
    }

    private func query<T>(_ fallback: T, _ f: @escaping (VoiceRecorder) -> T) -> Signal<T, NoError> {
        return Signal { subscriber in
            self.queue.async {
                subscriber.putNext(self.context.map(f) ?? fallback)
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
