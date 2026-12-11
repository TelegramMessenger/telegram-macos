import AppKit
import AVFoundation
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramCallsCore
import LottiePlayer
import TelegramMediaResources
import TelegramUtils
import TgVoipWebrtc
import TGUIKit

final class DesktopCapturerNativePreview: LoomNativeControl {
    let view: NSView = DesktopCapturerPassiveView(frame: NSRect(x: 0, y: 0, width: 660, height: 360))
    private var selection: DesktopCapturePreviewSelection?
    private var stop: (() -> Void)?
    private weak var current: NSView?
    private var visible = false
    private var hasPresented = false

    init() {
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.black.cgColor
        view.layer?.cornerRadius = 10
        view.layer?.masksToBounds = true
    }

    deinit {
        stop?()
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}

    func setVisible(_ visible: Bool) {
        guard self.visible != visible else { return }
        self.visible = visible
        update(animated: false)
    }

    func setSelection(_ selection: DesktopCapturePreviewSelection?) {
        self.selection = selection
        update(animated: hasPresented)
        hasPresented = hasPresented || selection != nil
    }

    private func update(animated: Bool) {
        stop?()
        stop = nil
        let next = visible ? selection.flatMap(makePreview) : nil
        let shouldAnimate = animated && visible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !shouldAnimate {
            for previous in view.subviews {
                previous.removeFromSuperview()
            }
        } else if let previous = current {
            if let layer = previous.layer {
                let opacity = CGFloat(layer.presentation()?.opacity ?? layer.opacity)
                layer.animateAlpha(from: opacity, to: 0, duration: 0.2, removeOnCompletion: false, completion: { [weak previous] _ in
                    previous?.removeFromSuperview()
                })
            } else {
                previous.removeFromSuperview()
            }
        }
        current = next
        if let next {
            next.frame = view.bounds
            next.autoresizingMask = [.width, .height]
            view.addSubview(next)
            if shouldAnimate {
                next.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
            }
        }
    }

    private func makePreview(_ selection: DesktopCapturePreviewSelection) -> NSView? {
        guard selection.available else { return nil }
        switch selection.source {
        case let .desktop(source, manager):
            let size = CGSize(width: view.bounds.width * 2.5, height: view.bounds.height * 2.5)
            let scope = DesktopCaptureSourceScopeMac(source: source, data: DesktopCaptureSourceDataMac(size: size, fps: 24, captureMouse: true))
            let view = manager.create(forScope: scope)
            manager.start(scope)
            stop = { manager.stop(scope) }
            return view
        case let .camera(source):
            let capture = DesktopCaptureCameraPreview(source, gravity: .resizeAspect)
            let view = View()
            view.layer = capture.layer
            capture.setRunning(true)
            stop = { capture.setRunning(false) }
            return view
        }
    }
}

final class DesktopCaptureCameraPreview {
    private static let queue = DispatchQueue(label: "CallsUI.DesktopCaptureCamera")
    private let session = AVCaptureSession()
    private let wantsCapture = Atomic(value: false)
    let layer: AVCaptureVideoPreviewLayer

    init(_ camera: CameraCaptureDevice, gravity: AVLayerVideoGravity) {
        if let input = try? AVCaptureDeviceInput(device: camera.device), session.canAddInput(input) {
            session.addInput(input)
        }
        layer = AVCaptureVideoPreviewLayer(session: session)
        layer.connection?.automaticallyAdjustsVideoMirroring = false
        layer.connection?.isVideoMirrored = shouldBeMirrored(camera.device)
        layer.videoGravity = gravity
    }

    func setRunning(_ running: Bool) {
        guard wantsCapture.swap(running) != running else { return }
        Self.queue.async { [session, wantsCapture] in
            let shouldRun = wantsCapture.with { $0 }
            guard session.isRunning != shouldRun else { return }
            if shouldRun {
                session.startRunning()
            } else {
                session.stopRunning()
            }
        }
    }
}

private final class DesktopCapturerPassiveView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

final class DesktopCapturerMicrophoneControl: LoomNativeControl {
    private static let cachedStickerData = Atomic<[String: Data]>(value: [:])

    let view: NSView = DesktopCapturerPassiveView(frame: NSRect(x: 0, y: 0, width: 50, height: 50))
    private let player = LottiePlayerView(frame: NSRect(x: 0, y: 0, width: 50, height: 50))
    private var current: String?

    init() {
        player.autoresizingMask = [.width, .height]
        view.addSubview(player)
    }

    private static func stickerData(named name: String) -> Data? {
        if let data = cachedStickerData.with({ $0[name] }) {
            return data
        }
        guard let data = LocalBundleResources.bytes(name: name, ext: "tgs") else { return nil }
        _ = cachedStickerData.modify { current in
            var current = current
            current[name] = data
            return current
        }
        return data
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let name = element.style.image
        guard current != name else { return }
        current = name
        let stickerName = name.contains(":unmute:") ? "voice_chat_unmute" : "voice_chat_mute"
        let shouldAnimate = name.hasSuffix(":play") && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let playPolicy: LottiePlayPolicy = shouldAnimate ? .toEnd(from: 0) : .toEnd(from: .max)
        if let data = Self.stickerData(named: stickerName) {
            player.set(.init(compressed: data, key: .init(key: .bundle(stickerName), size: player.bounds.size), cachePurpose: .none, playPolicy: playPolicy, runOnQueue: .mainQueue()))
        }
    }
}
