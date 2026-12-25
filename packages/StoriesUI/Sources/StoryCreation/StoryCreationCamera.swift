import Foundation
import LoomCore
import PlatformServices
import SwiftSignalKit
import TelegramUtils

package enum StoryCameraCapture {
    case photo(StoryDraftFile)
    case video([StoryRecordedSegment])
}

package struct StoryDualCameraTake {
    package struct Input {
        package var startedAt: TimeInterval?
        package var finished = false
        package var result: StoryCameraCapture?
    }

    package var primary = Input()
    package var secondary = Input()
    package let swapped: Bool
    package var corner: StoryDualCameraCorner
    package let zoom: CGFloat
    package var switches: [TimeInterval] = []

    package init(swapped: Bool, corner: StoryDualCameraCorner, zoom: CGFloat) { (self.swapped, self.corner, self.zoom) = (swapped, corner, zoom) }

    package var isComplete: Bool { primary.finished && secondary.finished }
    package var main: Input { swapped ? secondary : primary }
    package var inset: Input { swapped ? primary : secondary }

    package mutating func finish(_ result: StoryCameraCapture?, secondary: Bool) {
        if secondary {
            guard !self.secondary.finished else { return }
            self.secondary.result = result
            self.secondary.finished = true
        } else {
            guard !primary.finished else { return }
            primary.result = result
            primary.finished = true
        }
    }
}

struct StoryCameraRecording {
    enum Phase { case capturing, switching, stopping }

    var phase = Phase.capturing
    var startedAt: TimeInterval?
    var elapsed: Double = 0
    var segments: [StoryRecordedSegment] = []
    var zoomFactor: CGFloat
    var zoom = StoryCaptureZoom()
    var maximumDuration = StoryCreationRendering.maximumVideoDuration

    var remaining: Double { max(0, maximumDuration - elapsed) }

    mutating func requestSwitch() -> Bool {
        guard phase == .capturing, remaining > 0.15 else { return false }
        phase = .switching
        return true
    }
}

package final class StoryCreationCamera {
    package let previewLayer: LoomHostLayer?
    package struct Capabilities {
        package var canSwitch = false
        package var alternateDeviceID: String?

        package init(canSwitch: Bool = false, alternateDeviceID: String? = nil) { (self.canSwitch, self.alternateDeviceID) = (canSwitch, alternateDeviceID) }
    }

    package var onReady: ((Bool, Capabilities) -> Void)?
    package var onCapture: ((StoryCameraCapture?) -> Void)?
    package var onRecordingStarted: ((TimeInterval, Double) -> Void)?
    package var onSwitchCompleted: (() -> Void)?
    private let platformCamera: PlatformStoryCamera?
    private let queue: Queue
    private let videoRecorder: StoryCameraVideoRecorder
    private let recordsVideoNote: Bool
    private var recording: StoryCameraRecording?
    private var closed = false
    private let preferredDeviceID: String?
    private let allowsAudio: Bool

    package convenience init(preferredDeviceID: String? = nil, allowsAudio: Bool = true, recordsVideoNote: Bool = false) {
        let queue = Queue(name: "StoryCreationCamera")
        self.init(platformCamera: Platform.current.makeStoryCamera(), videoRecorder: Platform.current.cameraVideoRecorder(queue: queue.queue), queue: queue, preferredDeviceID: preferredDeviceID, allowsAudio: allowsAudio, recordsVideoNote: recordsVideoNote)
    }

    package init(platformCamera: PlatformStoryCamera?, videoRecorder: PlatformCameraVideoRecorder?, queue: Queue = Queue(name: "StoryCreationCamera"), preferredDeviceID: String? = nil, allowsAudio: Bool = true, recordsVideoNote: Bool = false) {
        self.platformCamera = platformCamera
        self.queue = queue
        self.videoRecorder = StoryCameraVideoRecorder(queue: queue.queue, recorder: videoRecorder)
        self.recordsVideoNote = recordsVideoNote
        self.preferredDeviceID = preferredDeviceID
        self.allowsAudio = allowsAudio
        self.previewLayer = platformCamera?.previewLayer as? LoomHostLayer
        self.videoRecorder.onStarted = { [weak self] in self?.recordingDidStart() }
        self.videoRecorder.onFinished = { [weak self] file, duration in self?.recordingDidFinish(file, duration: duration) }
        platformCamera?.onRuntimeError = { [weak self] in
            self?.queue.async { [weak self] in
                guard let self, !self.closed, self.platformCamera?.isRunning != true else { return }
                self.reportCapabilities(ready: false)
            }
        }
    }

    package func start() {
        queue.async {
            guard let camera = self.platformCamera else { self.reportCapabilities(ready: false); return }
            camera.configure(preferredDeviceID: self.preferredDeviceID, allowsAudio: self.allowsAudio, recordsVideoNote: self.recordsVideoNote) {
                self.videoRecorder.install(in: camera.captureSession, allowsAudio: self.allowsAudio)
            }
            let ready = camera.hasVideoInput && self.videoRecorder.isReady(recordsVideoNote: self.recordsVideoNote) && camera.startRunning()
            self.reportCapabilities(ready: ready)
        }
    }

    package func setPreviewPaused(_ paused: Bool) {
        queue.async {
            guard let camera = self.platformCamera, !self.closed, camera.hasVideoInput, self.recording == nil else { return }
            if paused, camera.isRunning { camera.stopRunning() }
            else if !paused, !camera.isRunning { _ = camera.startRunning() }
        }
    }

    package func stop() {
        queue.async {
            self.closed = true
            self.recording = nil
            self.videoRecorder.cancel()
            self.platformCamera?.stopRunning()
        }
    }

    package func switchDevice() {
        queue.async {
            guard let camera = self.platformCamera, !self.closed, camera.canSwitch, camera.hasVideoInput else { self.completeSwitch(); return }
            if var recording = self.recording {
                guard recording.requestSwitch() else { self.completeSwitch(); return }
                self.recording = recording
                self.videoRecorder.stop()
            } else {
                camera.switchInput()
                self.reportCapabilities(ready: camera.hasPhotoVideoConnection)
                self.completeSwitch()
            }
        }
    }

    private func completeSwitch() { Queue.mainQueue().async { self.onSwitchCompleted?() } }

    private func reportCapabilities(ready: Bool) {
        let capabilities = Capabilities(canSwitch: platformCamera?.canSwitch == true, alternateDeviceID: platformCamera?.alternateDeviceID)
        Queue.mainQueue().async { self.onReady?(ready, capabilities) }
    }

    package func photo() {
        queue.async { [weak self] in
            guard let self, let camera = self.platformCamera, camera.isRunning, camera.hasActivePhotoConnection else { self?.emit(nil); return }
            camera.capturePhoto { [weak self] data in self?.queue.async { [weak self] in self?.finishPhoto(data) } }
        }
    }

    package func record(zoom: CGFloat = 1, maximumDuration: Double = StoryCreationRendering.maximumVideoDuration) {
        let time = ProcessInfo.processInfo.systemUptime
        queue.async {
            guard let camera = self.platformCamera, !self.closed, self.recording == nil, camera.isRunning else { self.emit(nil); return }
            camera.ensureAudioInput(allowsAudio: self.allowsAudio)
            if !self.startSegment(StoryCameraRecording(zoomFactor: zoom, maximumDuration: maximumDuration), at: time) { self.emit(nil) }
        }
    }

    private func startSegment(_ previous: StoryCameraRecording, at time: TimeInterval) -> Bool {
        guard let camera = platformCamera, !closed, camera.isRunning, previous.remaining > 0 else { return false }
        var recording = previous
        recording.phase = .capturing
        recording.startedAt = nil
        recording.zoom = StoryCaptureZoom(factor: recording.zoomFactor, at: time)
        self.recording = recording
        videoRecorder.record(maximumDuration: recording.remaining)
        return true
    }

    package func updateRecordingZoom(_ zoom: CGFloat, at time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        queue.async {
            guard var recording = self.recording, recording.phase != .stopping else { return }
            recording.zoomFactor = zoom
            if recording.phase == .capturing { recording.zoom.record(zoom, at: time) }
            self.recording = recording
        }
    }

    package func stopRecording() {
        queue.async {
            guard self.recording != nil else { return }
            self.recording?.phase = .stopping
            self.videoRecorder.stop()
        }
    }

    private func finishPhoto(_ data: Data?) {
        guard let data else { emit(nil); return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("jpg")
        do { try data.write(to: url, options: .atomic); emit(.photo(StoryDraftFile(url, owned: true))) }
        catch { emit(nil) }
    }

    private func recordingDidStart() {
        guard var recording else { return }
        let startedAt = ProcessInfo.processInfo.systemUptime
        recording.startedAt = startedAt
        self.recording = recording
        Queue.mainQueue().async { self.onRecordingStarted?(startedAt, recording.elapsed) }
    }

    private func recordingDidFinish(_ file: StoryDraftFile?, duration: Double) {
        guard var recording else { return }
        if let file, duration.isFinite, duration > 0 {
            let zoom = recording.zoom.starting(at: recording.startedAt ?? ProcessInfo.processInfo.systemUptime)
            recording.segments.append(StoryRecordedSegment(file: file, zoom: zoom))
            recording.elapsed += duration
        }
        if recording.phase == .switching, recording.remaining > 0.15 {
            platformCamera?.switchInput()
            if startSegment(recording, at: ProcessInfo.processInfo.systemUptime) { reportCapabilities(ready: true); return }
        }
        self.recording = nil
        emit(recording.segments.isEmpty ? nil : .video(recording.segments))
    }

    private func emit(_ result: StoryCameraCapture?) { Queue.mainQueue().async { self.onCapture?(result) } }
}
