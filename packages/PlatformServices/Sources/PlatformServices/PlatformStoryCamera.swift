import Foundation

public protocol PlatformStoryCamera: AnyObject {
    var previewLayer: AnyObject { get }
    var captureSession: AnyObject { get }
    var isRunning: Bool { get }
    var hasVideoInput: Bool { get }
    var canSwitch: Bool { get }
    var alternateDeviceID: String? { get }
    var hasActivePhotoConnection: Bool { get }
    var hasPhotoVideoConnection: Bool { get }
    var onRuntimeError: (() -> Void)? { get set }
    func configure(preferredDeviceID: String?, allowsAudio: Bool, recordsVideoNote: Bool, installRecorder: () -> Void)
    func startRunning() -> Bool
    func stopRunning()
    func switchInput()
    func ensureAudioInput(allowsAudio: Bool)
    func capturePhoto(_ completion: @escaping (Data?) -> Void)
}
