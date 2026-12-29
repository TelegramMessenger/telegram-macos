import Foundation
@testable import PlatformServices
import PlatformTestSupport
import XCTest

class StoryCameraBench {
    final class Input: PlatformCaptureInput {
        let uniqueID: String
        let isConnected, isSuspended: Bool
        var localizedName: String { uniqueID }
        let capturesVideo = true, capturesMuxedMedia = false

        init(_ uniqueID: String, isConnected: Bool = true, isSuspended: Bool = false) {
            (self.uniqueID, self.isConnected, self.isSuspended) = (uniqueID, isConnected, isSuspended)
        }
    }

    class Devices: PlatformCaptureDevices {
        let sound = HeadlessCaptureDevices(microphones: [HeadlessMicrophoneInput(uniqueID: "microphone")])
        let inputs: [Input]
        var chosen: String?
        var willOpenMicrophone: () -> Void = {}
        var openMicrophone: ((Int, @escaping (PlatformMicrophoneEvent) -> Void) throws -> PlatformMicrophone)?
        let starts = Locked(0)

        init(_ inputs: [Input]) { self.inputs = inputs }

        func cameras(includingMuxed: Bool) -> [PlatformCaptureInput] { inputs }
        var microphones: [PlatformCaptureInput] { sound.microphones }
        var defaultCamera: PlatformCaptureInput? { inputs.first { $0.uniqueID == chosen } }
        var audioOutputs: [PlatformAudioOutput] { [] }
        var defaultAudioOutputID: String { "" }
        func observeChanges(on queue: DispatchQueue, _ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
        func observeSampleRates(of outputs: [PlatformAudioOutput], _ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
        func startMicrophone(uniqueID: String?, on queue: DispatchQueue, _ handler: @escaping (PlatformMicrophoneEvent) -> Void) throws -> PlatformMicrophone {
            var index = 0
            starts.change { $0 += 1; index = $0 }
            willOpenMicrophone()
            return try openMicrophone?(index, handler) ?? sound.startMicrophone(uniqueID: uniqueID, on: queue, handler)
        }
    }

    final class Writer: PlatformMovieWriter {
        let url: URL
        let format: PlatformMovieFormat
        var times: [Double] = [], sound: [UInt8] = []
        var end: Double?
        var isCancelled = false, completes = true
        var frameAnswers: [PlatformMovieAnswer] = []
        var soundAnswer = PlatformMovieAnswer.written
        var completed: ((Bool) -> Void)?

        init(_ url: URL, _ format: PlatformMovieFormat) {
            (self.url, self.format) = (url, format)
            _ = FileManager.default.createFile(atPath: url.path, contents: Data([1]))
        }

        func append(_ frame: PlatformVideoFrame, at time: PlatformVideoTime) -> PlatformMovieAnswer {
            let answer = frameAnswers.isEmpty ? .written : frameAnswers.removeFirst()
            if answer == .written { times.append(time.seconds) }
            return answer
        }

        func append(sound: [UInt8]) -> PlatformMovieAnswer {
            if soundAnswer == .written { self.sound += sound }
            return soundAnswer
        }

        func finish(at end: PlatformVideoTime, completed: @escaping (Bool) -> Void) {
            self.end = end.seconds
            if completes { completed(true) } else { self.completed = completed }
        }

        func cancel() { isCancelled = true }
    }

    let queue = DispatchQueue(label: "story-camera-bench")
    let devices: Devices
    let permissions: HeadlessCapturePermissions
    let surface = StandInScreen(), layer = NSObject()
    var time: Int64 = 1_000_000_000
    var sessions: [(id: String, session: HeadlessCameraSession)] = [], broken: Set<String> = []
    var frameSize = (width: 8, height: 4), refusesFormats = false
    var writers: [Writer] = []
    var prepareWriter: (Writer) -> Void = { _ in }
    var delayed: [(seconds: Double, work: () -> Void)] = []
    var (starts, runtimeErrors) = (0, 0)
    var results: [(url: URL?, seconds: Double)] = []
    private(set) var camera: PortableStoryCamera!
    private(set) var recorder: PortableCameraRecorder!

    init(_ inputs: [Input] = [Input("front")], chosen: String? = nil, video: PlatformPermissionStatus = .granted, audio: PlatformPermissionStatus = .granted, devices: Devices? = nil) {
        self.devices = devices ?? Devices(inputs)
        self.devices.chosen = chosen
        permissions = HeadlessCapturePermissions(statuses: [.video: video, .audio: audio])
        camera = PortableStoryCamera(previewLayer: layer, surface: surface, devices: self.devices, permissions: permissions, makeSession: { [unowned self] in self.makeSession($0) },
                                     makePhoto: { Data([UInt8($0.width), UInt8($0.height)]) }, now: { [weak self] in self?.time ?? 0 })
        camera.onRuntimeError = { [weak self] in self?.runtimeErrors += 1 }
        recorder = PortableCameraRecorder(queue: queue, makeWriter: { [unowned self] in self.makeWriter($0, $1) }, after: { [unowned self] in delayed.append(($0, $1)) })
        recorder.onStarted = { [weak self] in self?.starts += 1 }
        recorder.onFinished = { [weak self] in self?.results.append(($0, $1)) }
    }

    static func running(_ inputs: [Input] = [Input("front")], chosen: String? = nil, preferred: String? = nil, allowsAudio: Bool = true, recordsVideoNote: Bool = false, started: Bool = true, audio: Bool = false) -> StoryCameraBench {
        let bench = StoryCameraBench(inputs, chosen: chosen)
        bench.configure(preferred: preferred, allowsAudio: allowsAudio, recordsVideoNote: recordsVideoNote)
        if started { bench.start() }
        if audio { bench.addAudio() }
        return bench
    }

    func makeSession(_ id: String) -> HeadlessCameraSession? {
        guard !broken.contains(id), let session = HeadlessCameraSession(width: frameSize.width, height: frameSize.height, permissions: permissions) else { return nil }
        sessions.append((id, session))
        return session
    }

    func makeWriter(_ url: URL, _ format: PlatformMovieFormat) -> PlatformMovieWriter? {
        guard !refusesFormats else { return nil }
        writers.append(Writer(url, format))
        prepareWriter(writers[writers.count - 1])
        return writers[writers.count - 1]
    }

    deinit { writers.forEach { try? FileManager.default.removeItem(at: $0.url) } }

    var writer: Writer { writers[writers.count - 1] }
    var microphone: HeadlessMicrophone? { devices.sound.opened.last }

    func configure(preferred: String? = nil, allowsAudio: Bool = true, recordsVideoNote: Bool = false) {
        queue.sync {
            camera.configure(preferredDeviceID: preferred, allowsAudio: allowsAudio, recordsVideoNote: recordsVideoNote) {
                recorder.install(in: camera.captureSession, allowsAudio: allowsAudio)
            }
        }
    }

    @discardableResult func start() -> Bool { queue.sync { camera.startRunning() } }
    func addAudio() { queue.sync { camera.ensureAudioInput(allowsAudio: true) } }
    func record(_ seconds: Double = 60) { queue.sync { recorder.record(maximumDuration: seconds) } }
    func recordFirstFrame(_ seconds: Double = 60, after milliseconds: Int64 = 1) { record(seconds); frame(after: milliseconds) }
    func stop() { queue.sync { recorder.stop() } }
    func drain() { (0 ..< 3).forEach { _ in queue.sync {} } }

    func frame(after milliseconds: Int64 = 1) {
        time += milliseconds * 1_000_000
        sessions.last?.session.tick(timestampNanoseconds: time)
        drain()
    }

    func hear(seconds: Double) {
        guard let microphone else { return }
        for _ in 0 ..< Int((seconds * 100).rounded()) {
            time += 10_000_000
            queue.sync { microphone.playTone(seconds: 0.01) }
        }
    }

    func runDelayed(_ seconds: Double) {
        let due = delayed.filter { $0.seconds == seconds }
        delayed.removeAll { $0.seconds == seconds }
        queue.sync { due.forEach { $0.work() } }
    }

    func exists(_ writer: Writer) -> Bool { FileManager.default.fileExists(atPath: writer.url.path) }
}
