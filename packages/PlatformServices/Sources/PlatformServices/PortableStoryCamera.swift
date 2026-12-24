import Foundation

public final class PortableStoryCamera: PlatformStoryCamera {
    public let previewLayer: AnyObject
    public var captureSession: AnyObject { feed }
    public var onRuntimeError: (() -> Void)?
    private let surface: PlatformVideoSurface
    private let devices: PlatformCaptureDevices
    private let permissions: PlatformCapturePermissions
    private let makeSession: (String) -> PlatformCameraSession?
    private let makePhoto: (PlatformVideoFrame) -> Data?
    private let feed: PortableCameraFeed
    private let lock = NSLock()
    private var cameras: [PlatformCaptureInput] = []
    private var camera: PlatformCaptureInput?
    private var takesPhotos = false
    private var session: PlatformCameraSession?
    private var isOpening = false
    private var photo: ((Data?) -> Void)?

    public convenience init(previewLayer: AnyObject, surface: PlatformVideoSurface, devices: PlatformCaptureDevices, permissions: PlatformCapturePermissions,
                            makeSession: @escaping (String) -> PlatformCameraSession?, makePhoto: @escaping (PlatformVideoFrame) -> Data?) {
        self.init(previewLayer: previewLayer, surface: surface, devices: devices, permissions: permissions, makeSession: makeSession, makePhoto: makePhoto,
                  now: { Int64(clamping: DispatchTime.now().uptimeNanoseconds) })
    }

    init(previewLayer: AnyObject, surface: PlatformVideoSurface, devices: PlatformCaptureDevices, permissions: PlatformCapturePermissions,
         makeSession: @escaping (String) -> PlatformCameraSession?, makePhoto: @escaping (PlatformVideoFrame) -> Data?, now: @escaping () -> Int64) {
        self.previewLayer = previewLayer
        self.surface = surface
        self.devices = devices
        self.permissions = permissions
        self.makeSession = makeSession
        self.makePhoto = makePhoto
        feed = PortableCameraFeed(devices: devices, now: now)
    }

    deinit { stopRunning() }

    public var isRunning: Bool { lock.withLock { session != nil } }
    public var hasVideoInput: Bool { camera != nil }
    public var canSwitch: Bool { cameras.count > 1 }
    public var alternateDeviceID: String? { cameras.first { $0.uniqueID != camera?.uniqueID }?.uniqueID }
    public var hasPhotoVideoConnection: Bool { takesPhotos && hasVideoInput }
    public var hasActivePhotoConnection: Bool { hasPhotoVideoConnection && isRunning }

    public func configure(preferredDeviceID: String?, allowsAudio: Bool, recordsVideoNote: Bool, installRecorder: () -> Void) {
        cameras = devices.cameras(includingMuxed: false).filter { $0.isConnected && !$0.isSuspended }
        let wanted = preferredDeviceID ?? devices.defaultCamera?.uniqueID
        camera = cameras.first { $0.uniqueID == wanted } ?? (preferredDeviceID == nil ? cameras.first : nil)
        takesPhotos = !recordsVideoNote
        feed.hasCamera = hasVideoInput
        installRecorder()
        if recordsVideoNote { ensureAudioInput(allowsAudio: allowsAudio) }
    }

    public func startRunning() -> Bool {
        if isRunning { return true }
        guard let camera, open(camera) else { return false }
        feed.start()
        guard isRunning else {
            feed.stop()
            return false
        }
        return true
    }

    public func stopRunning() {
        close()
        end()
    }

    public func switchInput() {
        guard let current = camera, canSwitch else { return }
        let index = cameras.firstIndex { $0.uniqueID == current.uniqueID } ?? 0
        let next = cameras[(index + 1) % cameras.count]
        guard isRunning else {
            camera = next
            return
        }
        close()
        if open(next) { camera = next } else if !open(current) { fail() }
    }

    public func ensureAudioInput(allowsAudio: Bool) {
        guard allowsAudio, permissions.status(of: .audio) == .granted else { return }
        feed.addSound()
    }

    public func capturePhoto(_ completion: @escaping (Data?) -> Void) {
        let waits: Bool = lock.withLock {
            guard session != nil, takesPhotos, photo == nil else { return false }
            photo = completion
            return true
        }
        if !waits { completion(nil) }
    }

    private func open(_ camera: PlatformCaptureInput) -> Bool {
        guard let opened = makeSession(camera.uniqueID) else { return false }
        lock.withLock { (session, isOpening) = (opened, true) }
        opened.start(preview: surface) { [weak self, weak opened] event in
            guard let self, let opened else { return }
            switch event {
            case let .frame(frame, _): self.receive(frame, from: opened)
            case .failed: self.lose(opened)
            }
        }
        return lock.withLock {
            isOpening = false
            return session === opened
        }
    }

    private func close() {
        let open: PlatformCameraSession? = lock.withLock {
            defer { session = nil }
            return session
        }
        open?.stop()
    }

    private func receive(_ frame: PlatformVideoFrame, from source: PlatformCameraSession) {
        let (isCurrent, completion): (Bool, ((Data?) -> Void)?) = lock.withLock {
            guard session === source else { return (false, nil) }
            defer { photo = nil }
            return (true, photo)
        }
        guard isCurrent else { return }
        feed.show(frame)
        if let completion { DispatchQueue.global(qos: .userInitiated).async { [makePhoto] in completion(makePhoto(frame)) } }
    }

    private func lose(_ lost: PlatformCameraSession) {
        let isUnexpected: Bool = lock.withLock {
            guard session === lost else { return false }
            session = nil
            return !isOpening
        }
        if isUnexpected { fail() }
    }

    private func fail() {
        end()
        onRuntimeError?()
    }

    private func end() {
        feed.stop()
        let completion: ((Data?) -> Void)? = lock.withLock {
            defer { photo = nil }
            return photo
        }
        completion?(nil)
    }
}
