import Foundation
@testable import PlatformServices
import XCTest

final class StoryCameraBench {
    final class Input: PlatformCaptureInput {
        let uniqueID: String
        let isConnected: Bool
        let isSuspended: Bool
        var localizedName: String { uniqueID }
        let capturesVideo = true, capturesMuxedMedia = false

        init(_ uniqueID: String, isConnected: Bool = true, isSuspended: Bool = false) {
            (self.uniqueID, self.isConnected, self.isSuspended) = (uniqueID, isConnected, isSuspended)
        }
    }

    final class Devices: PlatformCaptureDevices {
        let sound = HeadlessCaptureDevices(microphones: [HeadlessMicrophoneInput(uniqueID: "microphone")])
        let inputs: [Input]
        var chosen: String?
        var willOpenMicrophone: () -> Void = {}

        init(_ inputs: [Input]) { self.inputs = inputs }

        func cameras(includingMuxed: Bool) -> [PlatformCaptureInput] { inputs }
        var microphones: [PlatformCaptureInput] { sound.microphones }
        var defaultCamera: PlatformCaptureInput? { inputs.first { $0.uniqueID == chosen } }
        var defaultMicrophone: PlatformCaptureInput? { sound.defaultMicrophone }
        var audioOutputs: [PlatformAudioOutput] { [] }
        var defaultAudioOutputID: String { "" }
        func observeChanges(on queue: DispatchQueue, _ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
        func observeSampleRates(of outputs: [PlatformAudioOutput], _ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
        func cameraPreview(uniqueID: String, mirrored: Bool?, fills: Bool) -> PlatformCameraPreview? { nil }
        func afterCameraPreviewChanges(_ action: @escaping () -> Void) { action() }
        func startMicrophone(uniqueID: String?, on queue: DispatchQueue, _ handler: @escaping (PlatformMicrophoneEvent) -> Void) throws -> PlatformMicrophone {
            willOpenMicrophone()
            return try sound.startMicrophone(uniqueID: uniqueID, on: queue, handler)
        }
    }

    final class Surface: PlatformVideoSurface {
        var frame: PlatformVideoFrame?
        func show(_ frame: PlatformVideoFrame) { self.frame = frame }
        func clear() { frame = nil }
    }

    final class Writer: PlatformMovieWriter {
        let url: URL
        let format: PlatformMovieFormat
        var times: [Double] = []
        var sound: [UInt8] = []
        var end: Double?
        var isCancelled = false
        var frameAnswers: [PlatformMovieAnswer] = []
        var soundAnswer = PlatformMovieAnswer.written
        var completes = true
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
    let permissions = HeadlessCapturePermissions(statuses: [.video: .granted, .audio: .granted])
    let surface = Surface()
    let layer = NSObject()
    var time: Int64 = 1_000_000_000
    var sessions: [(id: String, session: HeadlessCameraSession)] = []
    var broken: Set<String> = []
    var frameSize = (width: 8, height: 4)
    var writers: [Writer] = []
    var refusesFormats = false
    var prepareWriter: (Writer) -> Void = { _ in }
    var delayed: [(seconds: Double, work: () -> Void)] = []
    var starts = 0
    var results: [(url: URL?, seconds: Double)] = []
    var runtimeErrors = 0
    private(set) var camera: PortableStoryCamera!
    private(set) var recorder: PortableCameraRecorder!

    init(_ inputs: [Input] = [Input("front")], chosen: String? = nil) {
        devices = Devices(inputs)
        devices.chosen = chosen
        camera = PortableStoryCamera(previewLayer: layer, surface: surface, devices: devices, permissions: permissions, makeSession: { [unowned self] id in
            guard !broken.contains(id), let session = HeadlessCameraSession(width: frameSize.width, height: frameSize.height, permissions: permissions) else { return nil }
            sessions.append((id, session))
            return session
        }, makePhoto: { Data([UInt8($0.width), UInt8($0.height)]) }, now: { [weak self] in self?.time ?? 0 })
        camera.onRuntimeError = { [weak self] in self?.runtimeErrors += 1 }
        recorder = PortableCameraRecorder(queue: queue, makeWriter: { [unowned self] url, format in
            guard !refusesFormats else { return nil }
            writers.append(Writer(url, format))
            prepareWriter(writers[writers.count - 1])
            return writers[writers.count - 1]
        }, after: { [unowned self] in delayed.append(($0, $1)) })
        recorder.onStarted = { [weak self] in self?.starts += 1 }
        recorder.onFinished = { [weak self] in self?.results.append(($0, $1)) }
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
    func stop() { queue.sync { recorder.stop() } }
    func drain() { (0 ..< 2).forEach { _ in queue.sync {} } }

    func frame(after milliseconds: Int64 = 1) {
        time += milliseconds * 1_000_000
        sessions[sessions.count - 1].session.tick(timestampNanoseconds: time)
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
