import Foundation

public protocol PlatformCaptureInput: AnyObject {
    var uniqueID: String { get }
    var localizedName: String { get }
    var isConnected: Bool { get }
    var isSuspended: Bool { get }
    var capturesVideo: Bool { get }
    var capturesMuxedMedia: Bool { get }
}

public struct PlatformAudioOutput: Equatable {
    public let id: UInt32
    public let uniqueID: String
    public let localizedName: String

    public init(id: UInt32, uniqueID: String, localizedName: String) {
        self.id = id
        self.uniqueID = uniqueID
        self.localizedName = localizedName
    }
}

public protocol PlatformCameraPreview: AnyObject {
    var layer: AnyObject { get }
    func setRunning(_ running: Bool)
}

public protocol PlatformMicrophone: AnyObject {
    var sampleRate: Int { get }
    func stop()
}

public protocol PlatformCaptureDevices: AnyObject {
    func cameras(includingMuxed: Bool) -> [PlatformCaptureInput]
    var microphones: [PlatformCaptureInput] { get }
    var defaultCamera: PlatformCaptureInput? { get }
    var defaultMicrophone: PlatformCaptureInput? { get }
    var audioOutputs: [PlatformAudioOutput] { get }
    var defaultAudioOutputID: String { get }
    func observeChanges(on queue: DispatchQueue, _ handler: @escaping () -> Void) -> PlatformObservation
    func observeSampleRates(of outputs: [PlatformAudioOutput], _ handler: @escaping () -> Void) -> PlatformObservation
    func cameraPreview(uniqueID: String, mirrored: Bool?, fills: Bool) -> PlatformCameraPreview?
    func afterCameraPreviewChanges(_ action: @escaping () -> Void)
    func startMicrophone(uniqueID: String?, on queue: DispatchQueue, _ receive: @escaping ([UInt8]) -> Void) -> PlatformMicrophone?
}

public extension PlatformCaptureDevices {
    func startMicrophone(uniqueID: String?, on queue: DispatchQueue, _ receive: @escaping ([UInt8]) -> Void) -> PlatformMicrophone? { nil }
}

final class UnavailableCaptureDevices: PlatformCaptureDevices {
    func cameras(includingMuxed: Bool) -> [PlatformCaptureInput] { [] }
    var microphones: [PlatformCaptureInput] { [] }
    var defaultCamera: PlatformCaptureInput? { nil }
    var defaultMicrophone: PlatformCaptureInput? { nil }
    var audioOutputs: [PlatformAudioOutput] { [] }
    var defaultAudioOutputID: String { "" }
    func observeChanges(on queue: DispatchQueue, _ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation({}) }
    func observeSampleRates(of outputs: [PlatformAudioOutput], _ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation({}) }
    func cameraPreview(uniqueID: String, mirrored: Bool?, fills: Bool) -> PlatformCameraPreview? { nil }
    func afterCameraPreviewChanges(_ action: @escaping () -> Void) { DispatchQueue.main.async(execute: action) }
}
