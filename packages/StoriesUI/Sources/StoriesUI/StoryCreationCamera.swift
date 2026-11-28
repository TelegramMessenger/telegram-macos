import AppKit
import AVFoundation
import SwiftSignalKit
import TGUIKit
import Localization

enum StoryCaptureShutterState: Equatable {
    case photo
    case video
    case holding
    case handsFree

    var ringDiameter: CGFloat { self == .holding ? 92 : 68 }
    var innerSize: CGFloat { self == .handsFree ? 26 : 60 }
    var innerRadius: CGFloat { self == .handsFree ? 6 : innerSize / 2 }
    var color: NSColor { self == .photo ? .white : Self.videoRed }
    static let videoRed = NSColor(srgbRed: 1, green: 59 / 255, blue: 48 / 255, alpha: 1)
}

enum StoryCaptureHoldHint: Equatable {
    case zoom
    case lock
    case releaseToLock
    case flip

    init(offset: CGPoint, canFlip: Bool = false) {
        if offset.x < -60 && -offset.x > abs(offset.y) {
            self = .releaseToLock
        } else if offset.x < -30 && -offset.x > abs(offset.y) {
            self = .lock
        } else if canFlip, offset.x > 30, offset.x > abs(offset.y) {
            self = .flip
        } else {
            self = .zoom
        }
    }

    var title: String {
        switch self {
        case .zoom: return strings().storyCreationCameraDragUpToZoom
        case .lock: return strings().storyCreationCameraDragLeftToLock
        case .releaseToLock: return strings().storyCreationCameraReleaseToLock
        case .flip: return strings().storyCreationCameraDragRightToSwitchCamera
        }
    }
}

struct StoryCaptureClock {
    let elapsed: Double

    var progress: CGFloat { min(1, max(0, elapsed / 60)) }

    var label: String {
        let seconds = Int(min(3599, max(0, elapsed)))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}

final class StoryRecordingHUD: View {
    private let timeBackground = View()
    private let timeLabel = NSTextField(labelWithString: "")
    private let holdHint = NSTextField(labelWithString: "")
    private let lock = StoryComposerButton(strings().storyCreationCameraLockRecording, symbol: "lock.open", size: 17)
    private var hint = StoryCaptureHoldHint.zoom
    private var holding = false

    required init(frame: CGRect) {
        super.init(frame: frame)
        isEventLess = true
        isHidden = true
        timeBackground.backgroundColor = StoryCaptureShutterState.videoRed
        timeBackground.layer?.cornerRadius = 4
        timeLabel.alignment = .center
        timeLabel.font = .digits(18, weight: .semibold)
        timeLabel.textColor = .white
        timeLabel.setAccessibilityLabel(strings().storyCreationCameraRecordingDuration)
        holdHint.alignment = .center
        holdHint.font = .semibold(12)
        holdHint.textColor = .white
        lock.setStoryIcon("CameraLockIcon")
        lock.isAccessibilityDecorative = true
        timeBackground.addSubview(timeLabel)
        addSubview(timeBackground)
        addSubview(lock)
        addSubview(holdHint)
    }

    required convenience init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(recording: Bool, holding: Bool) {
        let appeared = isHidden && recording
        isHidden = !recording
        let holdAppeared = !self.holding && holding
        self.holding = holding
        holdHint.isHidden = !holding
        lock.isHidden = !holding
        if appeared {
            fadeIn(timeBackground)
        }
        if holdAppeared {
            fadeIn(lock)
            fadeIn(holdHint)
        }
    }

    private func fadeIn(_ view: NSView) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = 0
        animation.toValue = 1
        animation.duration = 0.2
        view.layer?.add(animation, forKey: "recordingHUD")
    }

    func update(clock: StoryCaptureClock) {
        let label = clock.label
        if timeLabel.stringValue != label {
            timeLabel.stringValue = label
        }
    }

    func update(hint: StoryCaptureHoldHint) {
        holdHint.stringValue = hint.title
        guard self.hint != hint else { return }
        self.hint = hint
        let ready = hint == .releaseToLock
        lock.configure(strings().storyCreationCameraLockRecording, symbol: ready ? "lock.fill" : "lock.open", size: 17)
        lock.setStoryIcon(ready ? "CameraLockedIcon" : "CameraLockIcon")
        lock.glassTintColor = ready ? StoryCaptureShutterState.videoRed : NSColor.black.withAlphaComponent(0.46)
    }

    func layout(in preview: CGRect, shutter: CGRect) {
        timeBackground.frame = CGRect(x: preview.midX - 34, y: preview.minY + 14, width: 68, height: 28)
        timeLabel.frame = CGRect(x: 0, y: 3, width: 68, height: 22)
        lock.frame = CGRect(x: preview.minX + 8, y: shutter.midY - 17, width: 34, height: 34)
        lock.layer?.cornerRadius = 17
        holdHint.frame = CGRect(x: preview.minX, y: shutter.maxY + 8, width: preview.width, height: 16)
    }
}

final class StoryCaptureButton: NSButton {
    var pressed: (() -> Void)?
    var dragged: ((CGPoint) -> Void)?
    var released: ((CGPoint) -> Void)?
    private var origin: NSPoint?
    private let ring = CAShapeLayer()
    private let progress = CAShapeLayer()
    private let center = CALayer()
    private var appearanceState = StoryCaptureShutterState.photo
    private var dragOffset: CGFloat = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        title = ""
        isBordered = false
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.24).cgColor
        for shape in [ring, progress] {
            shape.fillColor = NSColor.clear.cgColor
            shape.lineWidth = 3
            shape.lineCap = .round
            layer?.addSublayer(shape)
        }
        progress.strokeColor = StoryCaptureShutterState.videoRed.cgColor
        progress.strokeEnd = 0
        layer?.addSublayer(center)
    }

    required convenience init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        updateShape(animated: false)
    }

    func updateAppearance(_ state: StoryCaptureShutterState) {
        let changed = state != appearanceState
        appearanceState = state
        if state != .holding {
            dragOffset = 0
        }
        let label: String
        switch state {
        case .photo: label = strings().storyCreationCameraTakePhoto
        case .video: label = strings().storyCreationCameraRecordVideo
        case .holding, .handsFree: label = strings().storyCreationCameraStopRecording
        }
        setAccessibilityLabel(label)
        toolTip = label
        updateShape(animated: changed)
    }

    func updateProgress(_ value: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        progress.strokeEnd = value
        CATransaction.commit()
    }

    func updateDrag(_ offset: CGFloat) {
        dragOffset = offset
        updateShape(animated: false)
    }

    private func updateShape(animated: Bool) {
        let oldBounds = center.presentation()?.bounds ?? center.bounds
        let oldPosition = center.presentation()?.position ?? center.position
        let oldRadius = center.presentation()?.cornerRadius ?? center.cornerRadius
        let oldPath = ring.presentation()?.path ?? ring.path
        let diameter = appearanceState.ringDiameter
        let radius = diameter / 2
        let size = appearanceState.innerSize
        let circle = CGRect(x: bounds.midX - radius, y: bounds.midY - radius, width: diameter, height: diameter)
        let arc = CGMutablePath()
        let clockwise = layer?.isGeometryFlipped != true
        let start: CGFloat = clockwise ? .pi / 2 : -.pi / 2
        arc.addArc(center: CGPoint(x: bounds.midX, y: bounds.midY), radius: radius, startAngle: start,
                   endAngle: start + (clockwise ? -2 : 2) * .pi, clockwise: clockwise)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.cornerRadius = bounds.width / 2
        ring.frame = bounds
        ring.path = CGPath(ellipseIn: circle, transform: nil)
        ring.strokeColor = NSColor.white.withAlphaComponent(appearanceState == .holding ? 0.24 : 1).cgColor
        progress.frame = bounds
        progress.path = arc
        progress.isHidden = appearanceState != .holding
        center.bounds = CGRect(x: 0, y: 0, width: size, height: size)
        center.position = CGPoint(x: bounds.midX + dragOffset, y: bounds.midY)
        center.cornerRadius = appearanceState.innerRadius
        center.backgroundColor = appearanceState.color.cgColor
        if animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            Self.animate(center, key: "bounds", from: oldBounds, to: center.bounds)
            Self.animate(center, key: "position", from: oldPosition, to: center.position)
            Self.animate(center, key: "cornerRadius", from: oldRadius, to: center.cornerRadius)
            if let oldPath, let newPath = ring.path {
                Self.animate(ring, key: "path", from: oldPath, to: newPath)
            }
        }
        CATransaction.commit()
    }

    private static func animate(_ layer: CALayer, key: String, from: Any, to: Any) {
        let animation = CABasicAnimation(keyPath: key)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = 0.22
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(animation, forKey: key)
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        origin = event.locationInWindow
        highlight(true)
        pressed?()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let origin else { return }
        let point = event.locationInWindow
        dragged?(CGPoint(x: point.x - origin.x, y: point.y - origin.y))
    }

    override func mouseUp(with event: NSEvent) {
        guard let origin else { return }
        self.origin = nil
        highlight(false)
        let point = event.locationInWindow
        released?(CGPoint(x: point.x - origin.x, y: point.y - origin.y))
    }
}

enum StoryCameraCapture {
    case photo(StoryDraftFile)
    case video([StoryRecordedSegment])
}

struct StoryDualCameraTake {
    struct Input {
        var startedAt: TimeInterval?
        var finished = false
        var result: StoryCameraCapture?
    }

    var primary = Input()
    var secondary = Input()
    let swapped: Bool
    var corner: StoryDualCameraCorner
    let zoom: CGFloat
    var switches: [TimeInterval] = []

    var isComplete: Bool { primary.finished && secondary.finished }
    var main: Input { swapped ? secondary : primary }
    var inset: Input { swapped ? primary : secondary }

    mutating func finish(_ result: StoryCameraCapture?, secondary: Bool) {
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

final class StoryCreationCamera: NSObject {
    let previewLayer: AVCaptureVideoPreviewLayer
    struct Capabilities {
        var canSwitch = false
        var alternateDeviceID: String?
    }

    var onReady: ((Bool, Capabilities) -> Void)?
    var onCapture: ((StoryCameraCapture?) -> Void)?
    var onRecordingStarted: ((TimeInterval, Double) -> Void)?
    var onSwitchCompleted: (() -> Void)?
    private let session: AVCaptureSession
    private let queue: Queue
    private let videoRecorder: StoryCameraVideoRecorder
    private let recordsVideoNote: Bool
    private let photos: AVCaptureOutput
    private var videoInput: AVCaptureDeviceInput?
    private var devices: [AVCaptureDevice] = []
    private var recording: StoryCameraRecording?
    private var closed = false
    private let preferredDeviceID: String?
    private let allowsAudio: Bool
    private var runtimeObserver: NSObjectProtocol?

    init(preferredDeviceID: String? = nil, allowsAudio: Bool = true, recordsVideoNote: Bool = false) {
        let session = AVCaptureSession()
        let queue = Queue(name: "StoryCreationCamera")
        self.session = session
        self.queue = queue
        self.videoRecorder = StoryCameraVideoRecorder(queue: queue.queue)
        if #available(macOS 10.15, *) {
            self.photos = AVCapturePhotoOutput()
        } else {
            let photos = AVCaptureStillImageOutput()
            photos.outputSettings = [AVVideoCodecKey: AVVideoCodecType.jpeg]
            self.photos = photos
        }
        self.recordsVideoNote = recordsVideoNote
        self.preferredDeviceID = preferredDeviceID
        self.allowsAudio = allowsAudio
        self.previewLayer = AVCaptureVideoPreviewLayer(session: session)
        super.init()
        self.previewLayer.videoGravity = .resizeAspectFill
        videoRecorder.onStarted = { [weak self] in self?.recordingDidStart() }
        videoRecorder.onFinished = { [weak self] file in self?.recordingDidFinish(file) }
    }

    deinit {
        if let runtimeObserver { NotificationCenter.default.removeObserver(runtimeObserver) }
    }

    static func isAuthorized(for mediaType: AVMediaType) -> Bool {
        if #available(macOS 10.14, *) {
            return AVCaptureDevice.authorizationStatus(for: mediaType) == .authorized
        }
        return true
    }

    static func needsPermission(for mediaType: AVMediaType) -> Bool {
        if #available(macOS 10.14, *) {
            return AVCaptureDevice.authorizationStatus(for: mediaType) == .notDetermined
        }
        return false
    }

    static func requestAccess(for mediaType: AVMediaType, completionHandler: @escaping @Sendable (Bool) -> Void) {
        if #available(macOS 10.14, *) {
            AVCaptureDevice.requestAccess(for: mediaType, completionHandler: completionHandler)
        } else {
            completionHandler(true)
        }
    }

    func start() {
        queue.async {
            self.devices = AVCaptureDevice.devices(for: .video).filter { device in
                if #available(macOS 13.0, *) {
                    return !device.isContinuityCamera && device.deviceType != .deskViewCamera
                }
                return true
            }
            self.session.beginConfiguration()
            self.session.sessionPreset = .high
            let device: AVCaptureDevice?
            if let id = self.preferredDeviceID {
                device = self.devices.first { $0.uniqueID == id }
            } else {
                let defaultDeviceID = AVCaptureDevice.default(for: .video)?.uniqueID
                device = self.devices.first { $0.uniqueID == defaultDeviceID } ?? self.devices.first
            }
            if let device {
                self.install(device)
            }
            if !self.recordsVideoNote, self.session.canAddOutput(self.photos) {
                self.session.addOutput(self.photos)
            }
            if self.recordsVideoNote, let input = self.makeAudioInput(), self.session.canAddInput(input) {
                self.session.addInput(input)
            }
            self.videoRecorder.install(in: self.session, allowsAudio: self.allowsAudio)
            self.session.commitConfiguration()
            let ready = self.videoInput != nil && self.videoRecorder.videoOutput.connection(with: .video) != nil
            if ready {
                self.runtimeObserver = NotificationCenter.default.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: self.session, queue: nil) { [weak self] _ in
                    self?.queue.async { [weak self] in
                        guard let self, !self.closed, !self.session.isRunning else { return }
                        self.reportCapabilities(ready: false)
                    }
                }
                self.session.startRunning()
            }
            self.reportCapabilities(ready: ready && self.session.isRunning)
        }
    }

    func setPreviewPaused(_ paused: Bool) {
        queue.async {
            guard !self.closed, self.videoInput != nil, self.recording == nil else { return }
            if paused, self.session.isRunning {
                self.session.stopRunning()
            } else if !paused, !self.session.isRunning {
                self.session.startRunning()
            }
        }
    }

    func stop() {
        queue.async {
            self.closed = true
            self.recording = nil
            self.videoRecorder.cancel()
            if self.session.isRunning {
                self.session.stopRunning()
            }
        }
    }

    func switchDevice() {
        queue.async {
            guard !self.closed, self.devices.count > 1, self.videoInput != nil else {
                self.completeSwitch()
                return
            }
            if var recording = self.recording {
                guard recording.requestSwitch() else {
                    self.completeSwitch()
                    return
                }
                self.recording = recording
                self.videoRecorder.stop()
            } else {
                self.switchInput()
                self.reportCapabilities(ready: self.photos.connection(with: .video) != nil)
                self.completeSwitch()
            }
        }
    }

    private func switchInput() {
        guard let current = videoInput else { return }
        let index = devices.firstIndex(of: current.device) ?? 0
        session.beginConfiguration()
        install(devices[(index + 1) % devices.count])
        session.commitConfiguration()
    }

    private func completeSwitch() {
        Queue.mainQueue().async { self.onSwitchCompleted?() }
    }

    private func reportCapabilities(ready: Bool) {
        let capabilities = Capabilities(canSwitch: devices.count > 1,
                                        alternateDeviceID: devices.first { $0.uniqueID != videoInput?.device.uniqueID }?.uniqueID)
        Queue.mainQueue().async {
            self.onReady?(ready, capabilities)
        }
    }

    private func install(_ device: AVCaptureDevice) {
        guard let input = try? AVCaptureDeviceInput(device: device) else { return }
        let old = videoInput
        if let old {
            session.removeInput(old)
        }
        if session.canAddInput(input) {
            session.addInput(input)
            videoInput = input
        } else if let old, session.canAddInput(old) {
            session.addInput(old)
        } else {
            videoInput = nil
        }
    }

    func photo() {
        queue.async {
            guard self.session.isRunning, let connection = self.photos.connection(with: .video), connection.isActive else {
                self.emit(nil)
                return
            }
            if #available(macOS 10.15, *), let photos = self.photos as? AVCapturePhotoOutput {
                photos.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
            } else if let photos = self.photos as? AVCaptureStillImageOutput {
                photos.captureStillImageAsynchronously(from: connection) { [weak self] buffer, error in
                    let data = error == nil ? buffer.flatMap(AVCaptureStillImageOutput.jpegStillImageNSDataRepresentation) : nil
                    self?.finishPhoto(data)
                }
            } else {
                self.emit(nil)
            }
        }
    }

    private func makeAudioInput() -> AVCaptureDeviceInput? {
        guard allowsAudio, Self.isAuthorized(for: .audio),
              !session.inputs.contains(where: { $0.ports.contains(where: { $0.mediaType == .audio }) }),
              let device = AVCaptureDevice.default(for: .audio) else { return nil }
        return try? AVCaptureDeviceInput(device: device)
    }

    func record(zoom: CGFloat = 1, maximumDuration: Double = StoryCreationRendering.maximumVideoDuration) {
        let time = ProcessInfo.processInfo.systemUptime
        queue.async {
            guard !self.closed, self.recording == nil, self.session.isRunning else {
                self.emit(nil)
                return
            }
            if let input = self.makeAudioInput() {
                self.session.beginConfiguration()
                if self.session.canAddInput(input) {
                    self.session.addInput(input)
                }
                self.session.commitConfiguration()
            }
            if !self.startSegment(StoryCameraRecording(zoomFactor: zoom, maximumDuration: maximumDuration), at: time) {
                self.emit(nil)
            }
        }
    }

    private func startSegment(_ previous: StoryCameraRecording, at time: TimeInterval) -> Bool {
        guard !closed, session.isRunning, previous.remaining > 0 else { return false }
        var recording = previous
        recording.phase = .capturing
        recording.startedAt = nil
        recording.zoom = StoryCaptureZoom(factor: recording.zoomFactor, at: time)
        self.recording = recording
        videoRecorder.record(maximumDuration: recording.remaining)
        return true
    }

    func updateRecordingZoom(_ zoom: CGFloat, at time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        queue.async {
            guard var recording = self.recording, recording.phase != .stopping else { return }
            recording.zoomFactor = zoom
            if recording.phase == .capturing {
                recording.zoom.record(zoom, at: time)
            }
            self.recording = recording
        }
    }

    func stopRecording() {
        queue.async {
            guard self.recording != nil else { return }
            self.recording?.phase = .stopping
            self.videoRecorder.stop()
        }
    }

    private func finishPhoto(_ data: Data?) {
        guard let data else {
            emit(nil)
            return
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("jpg")
        do {
            try data.write(to: url, options: .atomic)
            emit(.photo(StoryDraftFile(url, owned: true)))
        } catch {
            emit(nil)
        }
    }

    private func recordingDidStart() {
        guard var recording else { return }
        let startedAt = ProcessInfo.processInfo.systemUptime
        recording.startedAt = startedAt
        self.recording = recording
        let elapsed = recording.elapsed
        Queue.mainQueue().async {
            self.onRecordingStarted?(startedAt, elapsed)
        }
    }

    private func recordingDidFinish(_ file: StoryDraftFile?) {
        guard var recording else { return }
        if let file,
           let duration = AVURLAsset(url: file.url).tracks(withMediaType: .video).first?.timeRange.duration.seconds,
           duration.isFinite, duration > 0 {
            let zoom = recording.zoom.starting(at: recording.startedAt ?? ProcessInfo.processInfo.systemUptime)
            recording.segments.append(StoryRecordedSegment(file: file, zoom: zoom))
            recording.elapsed += duration
        }
        if recording.phase == .switching, recording.remaining > 0.15 {
            switchInput()
            if startSegment(recording, at: ProcessInfo.processInfo.systemUptime) {
                reportCapabilities(ready: true)
                return
            }
        }
        self.recording = nil
        emit(recording.segments.isEmpty ? nil : .video(recording.segments))
    }

    private func emit(_ result: StoryCameraCapture?) {
        Queue.mainQueue().async {
            self.onCapture?(result)
        }
    }
}

@available(macOS 10.15, *)
extension StoryCreationCamera: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        finishPhoto(error == nil ? photo.fileDataRepresentation() : nil)
    }
}
