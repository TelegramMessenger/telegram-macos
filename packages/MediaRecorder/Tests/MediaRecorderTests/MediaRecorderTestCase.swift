import Foundation
import PlatformServices
import SwiftSignalKit
import XCTest
@testable import MediaRecorder
@testable import VoiceRecording

class MediaRecorderTestCase: XCTestCase {
    private var paths: [String] = []
    var devices = HeadlessCaptureDevices()

    override func setUp() {
        super.setUp()
        devices = HeadlessCaptureDevices(microphones: [HeadlessMicrophoneInput(uniqueID: "a")])
        Platform.install(Platform.headless(captureDevices: devices))
    }

    override func tearDown() {
        Platform.install(Platform.headless())
        for path in paths { try? FileManager.default.removeItem(atPath: path) }
        paths = []
        super.tearDown()
    }

    func temporaryPath(_ name: String = "voice-message") -> String {
        let path = NSTemporaryDirectory() + "\(name)-\(UUID().uuidString).ogg"
        paths.append(path)
        return path
    }

    func stored(_ frames: [[UInt8]], by codec: OggOpusVoiceCodec = OggOpusVoiceCodec(packets: VoicePackets.codec)) -> String {
        let file = VoiceFile(path: temporaryPath("stored")), encoder = codec.encoder(into: file)
        for frame in frames { XCTAssertEqual(encoder?.write(frame), true) }
        XCTAssertEqual(encoder?.finish(), true)
        XCTAssertTrue(file.store())
        return file.path
    }

    func first<T>(_ signal: Signal<T, NoError>) -> T {
        var result: T?
        let done = expectation(description: "signal")
        let disposable = signal.start(next: { result = $0 }, completed: { done.fulfill() })
        wait(for: [done], timeout: 30)
        disposable.dispose()
        return result!
    }

    func samples(in path: String) -> [Int16] {
        guard let reader = RecordedOpusReader(path: path) else { XCTFail("Cannot open recording"); return [] }
        var buffer = [Int16](repeating: 0, count: voiceFrameSamples * 8), samples: [Int16] = []
        var count = reader.read(&buffer)
        while count > 0 { samples += buffer.prefix(count); count = reader.read(&buffer) }
        XCTAssertEqual(count, 0)
        return samples
    }

    func started(_ path: String) -> ChatRecordingAudioState {
        let recorder = ChatRecordingAudioState(path: path, upload: nil, autohold: false)
        recorder.start()
        _ = first(recorder.previewData)
        return recorder
    }
}

class FakeCapture: PlatformVideoMessageCapture {
    let side = 300
    let preview: AnyObject = NSObject()
    let notify: (PlatformVideoMessageEvent) -> Void
    var calls: [String] = [], paths: [String] = []

    required init(_ notify: @escaping (PlatformVideoMessageEvent) -> Void) { self.notify = notify }
    func start() { calls.append("start") }
    func begin(_ path: String) {
        calls.append("begin")
        paths.append(path)
        FileManager.default.createFile(atPath: path, contents: Data([1]))
    }
    func end() { calls.append("end") }
    func stop() { calls.append("stop") }
}

class VideoRecorderTestCase: XCTestCase {
    var capture: FakeCapture!, pipeline: VideoRecorderPipeline?
    var kinds: [String] = [], last: VideoCameraRecordingStatus = .idle
    private let watching = MetaDisposable()

    override func tearDown() {
        watching.dispose()
        super.tearDown()
    }

    func temporaryPath() -> String { NSTemporaryDirectory() + UUID().uuidString + ".mp4" }
    func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }

    func makePipeline(at path: String, with type: FakeCapture.Type = FakeCapture.self) -> VideoRecorderPipeline {
        let pipeline = VideoRecorderPipeline(path: path, liveUploading: nil) { _, notify in
            self.capture = type.init(notify)
            return self.capture
        }
        watching.set(pipeline.statePromise.get().start(next: { [unowned self] status in
            last = status
            kinds.append(String(describing: status).components(separatedBy: "(")[0])
        }))
        return pipeline
    }
}
