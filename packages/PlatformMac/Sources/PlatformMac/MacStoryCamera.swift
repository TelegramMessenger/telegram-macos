import AVFoundation
import PlatformServices

final class MacStoryCamera: NSObject, PlatformStoryCamera {
    let previewLayer: AnyObject
    let captureSession: AnyObject
    var onRuntimeError: (() -> Void)?
    private let session: AVCaptureSession
    private let layer: AVCaptureVideoPreviewLayer
    private var devices: [AVCaptureDevice] = []
    private var videoInput: AVCaptureDeviceInput?
    private var photos: AVCaptureOutput?
    private var photoCompletion: ((Data?) -> Void)?
    private var runtimeObserver: NSObjectProtocol?
    private let captureDevices: PlatformCaptureDevices
    private var preferredDeviceID: String?
    private var recordsVideoNote = false

    init(captureDevices: PlatformCaptureDevices = MacCaptureDevices()) {
        self.captureDevices = captureDevices
        session = AVCaptureSession()
        layer = AVCaptureVideoPreviewLayer(session: session)
        previewLayer = layer
        captureSession = session
        super.init()
        layer.videoGravity = .resizeAspectFill
    }

    deinit {
        if let runtimeObserver { NotificationCenter.default.removeObserver(runtimeObserver) }
    }

    var isRunning: Bool { session.isRunning }
    var hasVideoInput: Bool { videoInput != nil }
    var canSwitch: Bool { devices.count > 1 }
    var alternateDeviceID: String? { devices.first { $0.uniqueID != videoInput?.device.uniqueID }?.uniqueID }
    var hasActivePhotoConnection: Bool { photos?.connection(with: .video)?.isActive == true }
    var hasPhotoVideoConnection: Bool { photos?.connection(with: .video) != nil }

    func configure(preferredDeviceID: String?, allowsAudio: Bool, recordsVideoNote: Bool, installRecorder: () -> Void) {
        self.preferredDeviceID = preferredDeviceID
        self.recordsVideoNote = recordsVideoNote
        devices = AVCaptureDevice.devices(for: .video).filter { device in
            if #available(macOS 13.0, *) { return !device.isContinuityCamera && device.deviceType != .deskViewCamera }
            return true
        }
        session.beginConfiguration()
        session.sessionPreset = .high
        if let device = selectedVideoDevice() { install(device) }
        if !recordsVideoNote {
            if #available(macOS 10.15, *) {
                photos = AVCapturePhotoOutput()
            } else {
                let output = AVCaptureStillImageOutput()
                output.outputSettings = [AVVideoCodecKey: AVVideoCodecType.jpeg]
                photos = output
            }
            if let photos, session.canAddOutput(photos) { session.addOutput(photos) }
        }
        if recordsVideoNote { ensureAudioInput(allowsAudio: allowsAudio) }
        installRecorder()
        session.commitConfiguration()
        runtimeObserver = NotificationCenter.default.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) { [weak self] _ in
            self?.onRuntimeError?()
        }
    }

    func startRunning() -> Bool {
        guard hasVideoInput else { return false }
        session.startRunning()
        return session.isRunning
    }

    func stopRunning() { if session.isRunning { session.stopRunning() } }

    func switchInput() {
        guard let current = videoInput, devices.count > 1 else { return }
        let index = devices.firstIndex(of: current.device) ?? 0
        session.beginConfiguration()
        install(devices[(index + 1) % devices.count])
        session.commitConfiguration()
    }

    func ensureAudioInput(allowsAudio: Bool) {
        guard allowsAudio, Platform.current.capturePermissions.status(of: .audio) == .granted,
              !session.inputs.contains(where: { $0.ports.contains { $0.mediaType == .audio } }),
              let device = captureDevices.defaultMicrophone as? AVCaptureDevice, let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else { return }
        session.beginConfiguration()
        session.addInput(input)
        session.commitConfiguration()
    }

    func capturePhoto(_ completion: @escaping (Data?) -> Void) {
        guard let photos, let connection = photos.connection(with: .video), connection.isActive else { completion(nil); return }
        if #available(macOS 10.15, *), let output = photos as? AVCapturePhotoOutput {
            photoCompletion = completion
            output.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
        } else if let output = photos as? AVCaptureStillImageOutput {
            output.captureStillImageAsynchronously(from: connection) { buffer, error in
                let data = error == nil ? buffer.flatMap(AVCaptureStillImageOutput.jpegStillImageNSDataRepresentation) : nil
                completion(data)
            }
        } else {
            photoCompletion = nil
            completion(nil)
        }
    }

    private func selectedVideoDevice() -> AVCaptureDevice? {
        if let preferredDeviceID { return devices.first { $0.uniqueID == preferredDeviceID } }
        let defaultID = AVCaptureDevice.default(for: .video)?.uniqueID
        return devices.first { $0.uniqueID == defaultID } ?? devices.first
    }

    private func install(_ device: AVCaptureDevice) {
        guard let input = try? AVCaptureDeviceInput(device: device) else { return }
        let old = videoInput
        if let old { session.removeInput(old) }
        if session.canAddInput(input) {
            session.addInput(input)
            videoInput = input
        } else if let old, session.canAddInput(old) {
            session.addInput(old)
        } else {
            videoInput = nil
        }
    }

}

@available(macOS 10.15, *)
extension MacStoryCamera: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let completion = photoCompletion
        photoCompletion = nil
        completion?(error == nil ? photo.fileDataRepresentation() : nil)
    }
}
