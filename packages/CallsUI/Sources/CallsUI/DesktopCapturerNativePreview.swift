import AVFoundation
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramCallsCore
import LottiePlayer
import TelegramMediaResources
import TelegramUtils
import TgVoipWebrtc

final class DesktopCaptureCameraLayer: LoomLayerProvider {
    private let capture: DesktopCaptureCameraPreview
    private let gate: DesktopCaptureGate?
    var nativeContent: LoomHostLayer { capture.layer }
    var playsMedia: Bool { gate != nil }
    var playsInBackgroundWindow: Bool { gate != nil }

    init?(settingsDeviceID: String) {
        guard let device = AVCaptureDevice(uniqueID: settingsDeviceID) else { return nil }
        capture = DesktopCaptureCameraPreview(device, isMirrored: true, gravity: .resizeAspectFill)
        gate = nil
        capture.setRunning(true)
    }

    init(_ camera: CameraCaptureDevice, gravity: AVLayerVideoGravity, visibility: Signal<Bool, NoError>, startDelay: Double) {
        let device = camera.device as? AVCaptureDevice
        let capture = DesktopCaptureCameraPreview(input: device.flatMap { try? AVCaptureDeviceInput(device: $0) }, isMirrored: device.map(shouldBeMirrored) ?? false, gravity: gravity)
        self.capture = capture
        gate = DesktopCaptureGate(window: visibility, startDelay: startDelay, start: { capture.setRunning(true) }, stop: { capture.setRunning(false) })
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {}
    func setPlayable(_ playable: Bool) { gate?.setPlayable(playable) }
}

final class DesktopCapturerNativePreview: LoomNativePlaybackControl {
    let view: NSView
    private let gate: DesktopCaptureGate
    var hitPolicy: LoomNativeHitPolicy { .none }
    var followsAncestorOpacity: Bool { true }
    var playsInBackgroundWindow: Bool { true }

    init(source: DesktopCaptureSourceMac, manager: DesktopCaptureSourceManagerMac, size: CGSize, visibility: Signal<Bool, NoError>) {
        let scope = DesktopCaptureSourceScopeMac(source: source, data: DesktopCaptureSourceDataMac(size: CGSize(width: size.width * 2.5, height: size.height * 2.5), fps: 24, captureMouse: true))
        view = manager.create(forScope: scope)
        gate = DesktopCaptureGate(window: visibility, startDelay: 0, start: { [weak manager] in manager?.start(scope) }, stop: { [weak manager] in manager?.stop(scope) })
    }

    func setPlayable(_ playable: Bool) { gate.setPlayable(playable) }
    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

final class DesktopCaptureCameraPreview {
    static let queue = DispatchQueue(label: "CallsUI.DesktopCaptureCamera")
    private let session = AVCaptureSession()
    private let wantsCapture = Atomic(value: false)
    let layer: AVCaptureVideoPreviewLayer

    convenience init(_ device: AVCaptureDevice, isMirrored: Bool, gravity: AVLayerVideoGravity) {
        self.init(input: try? AVCaptureDeviceInput(device: device), isMirrored: isMirrored, gravity: gravity)
    }

    init(input: AVCaptureInput?, isMirrored: Bool, gravity: AVLayerVideoGravity) {
        if let input, session.canAddInput(input) { session.addInput(input) }
        layer = AVCaptureVideoPreviewLayer(session: session)
        layer.connection?.automaticallyAdjustsVideoMirroring = false
        layer.connection?.isVideoMirrored = isMirrored
        layer.videoGravity = gravity
    }

    deinit {
        Self.schedule(running: false, session: session, wantsCapture: wantsCapture, layer: layer)
    }

    func setRunning(_ running: Bool) {
        Self.schedule(running: running, session: session, wantsCapture: wantsCapture, layer: layer)
    }

    static func afterQueuedChanges(_ action: @escaping () -> Void) {
        queue.async { DispatchQueue.main.async(execute: action) }
    }

    private static func schedule(
        running: Bool,
        session: AVCaptureSession,
        wantsCapture: Atomic<Bool>,
        layer: AVCaptureVideoPreviewLayer
    ) {
        guard wantsCapture.swap(running) != running else { return }
        let retainedLayer = Atomic<AVCaptureVideoPreviewLayer?>(value: layer)
        queue.async { [session, wantsCapture] in
            let shouldRun = wantsCapture.with { $0 }
            if session.isRunning != shouldRun { shouldRun ? session.startRunning() : session.stopRunning() }
            DispatchQueue.main.async {
                let layer = retainedLayer.swap(nil)
                withExtendedLifetime(layer) {}
            }
        }
    }
}

final class DesktopCapturerMicrophoneLayer: LoomHostedLayer {
    static let prefix = "desktopCapturer:microphone:"
    private static let cachedStickerData = Atomic<[String: Data]>(value: [:])

    let layer = CALayer()
    private var context: AnimationPlayerContext?
    private var request: (source: String, size: CGSize, scale: Int)?
    private var generation = 0

    init() {
        layer.contentsGravity = .resize
        layer.actions = ["contents": NSNull()]
    }

    private static func stickerData(named name: String) -> Data? {
        if let data = cachedStickerData.with({ $0[name] }) { return data }
        guard let data = LocalBundleResources.bytes(name: name, ext: "tgs") else { return nil }
        _ = cachedStickerData.modify { var d = $0; d[name] = data; return d }
        return data
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        let source = element.style.image
        let backingScale = max(1, Int(scale))
        guard size.width > 0, size.height > 0, source.hasPrefix(Self.prefix),
              request?.source != source || request?.size != size || request?.scale != backingScale else { return }
        let options = source.dropFirst(Self.prefix.count).split(separator: ":")
        guard options.count == 2, options[0] == "voice_chat_mute" || options[0] == "voice_chat_unmute",
              let data = Self.stickerData(named: String(options[0])) else { return }

        let sticker = String(options[0])
        let policy: LottiePlayPolicy = .toEnd(from: options[1] == "play" ? 0 : .max)
        let animation = LottieAnimation(compressed: data, key: .init(key: .bundle(sticker), size: size, backingScale: backingScale), cachePurpose: .none, playPolicy: policy, runOnQueue: .mainQueue())
        request = (source, size, backingScale)
        generation &+= 1
        let current = generation
        layer.contentsScale = CGFloat(backingScale)
        context = AnimationPlayerContext(animation, displayFrame: { [weak self] frame, _ in
            let image = frame.image
            lottieDispatchMain { [weak self] in
                guard let self, self.generation == current else { return }
                self.layer.contents = image
            }
        }, release: {}, updateState: { _ in })
    }
}
