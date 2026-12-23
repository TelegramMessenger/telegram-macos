import AVFoundation
import CoreMediaIO
import PlatformServices

final class MacCameraPreview: PlatformCameraPreview {
    private final class Capture {
        let session = AVCaptureSession()
        private let lock = NSLock()
        private var wanted = false

        func request(_ running: Bool) -> Bool {
            lock.withLock {
                defer { wanted = running }
                return wanted != running
            }
        }

        func apply() {
            let running = lock.withLock { wanted }
            if session.isRunning != running { running ? session.startRunning() : session.stopRunning() }
        }
    }

    private final class LayerHold {
        var layer: AVCaptureVideoPreviewLayer?
        init(_ layer: AVCaptureVideoPreviewLayer) { self.layer = layer }
    }

    static let queue = DispatchQueue(label: "PlatformMac.CameraPreview")
    private let capture = Capture()
    let previewLayer: AVCaptureVideoPreviewLayer
    var layer: AnyObject { previewLayer }

    init(input: AVCaptureInput?, mirrored: Bool, fills: Bool) {
        if let input, capture.session.canAddInput(input) { capture.session.addInput(input) }
        previewLayer = AVCaptureVideoPreviewLayer(session: capture.session)
        previewLayer.connection?.automaticallyAdjustsVideoMirroring = false
        previewLayer.connection?.isVideoMirrored = mirrored
        previewLayer.videoGravity = fills ? .resizeAspectFill : .resizeAspect
    }

    deinit { Self.schedule(running: false, capture: capture, layer: previewLayer) }

    func setRunning(_ running: Bool) { Self.schedule(running: running, capture: capture, layer: previewLayer) }

    static func afterQueuedChanges(_ action: @escaping () -> Void) {
        queue.async { DispatchQueue.main.async(execute: action) }
    }

    static func isNaturallyMirrored(_ device: AVCaptureDevice) -> Bool {
        guard device.hasMediaType(.video) else { return false }
        guard let id = device.value(forKey: "_connectionID") as? CMIOObjectID else { return true }
        var address = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyLatency),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeWildcard),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementWildcard)
        )
        var dataSize: UInt32 = 0
        return CMIOObjectGetPropertyDataSize(id, &address, 0, nil, &dataSize) != OSStatus(kCMIOHardwareNoError)
    }

    private static func schedule(running: Bool, capture: Capture, layer: AVCaptureVideoPreviewLayer) {
        guard capture.request(running) else { return }
        let hold = LayerHold(layer)
        queue.async {
            capture.apply()
            DispatchQueue.main.async { hold.layer = nil }
        }
    }
}
