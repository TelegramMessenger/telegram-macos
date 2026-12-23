import LoomCore
import LoomUI
import LottiePlayer
import PlatformServices
import SwiftSignalKit
import TelegramMediaResources
import TgVoipWebrtc

final class DesktopCaptureCameraLayer: LoomLayerProvider {
    private let preview: PlatformCameraPreview
    private let gate: DesktopCaptureGate?
    let nativeContent: LoomHostLayer
    var playsMedia: Bool { gate != nil }
    var playsInBackgroundWindow: Bool { gate != nil }

    init?(settingsDeviceID: String) {
        guard let preview = Platform.current.captureDevices.cameraPreview(uniqueID: settingsDeviceID, mirrored: true, fills: true),
              let layer = preview.layer as? LoomHostLayer else { return nil }
        (self.preview, nativeContent, gate) = (preview, layer, nil)
        preview.setRunning(true)
    }

    init?(cameraID: String, fills: Bool, visibility: Signal<Bool, NoError>, startDelay: Double) {
        guard let preview = Platform.current.captureDevices.cameraPreview(uniqueID: cameraID, mirrored: nil, fills: fills),
              let layer = preview.layer as? LoomHostLayer else { return nil }
        (self.preview, nativeContent) = (preview, layer)
        gate = DesktopCaptureGate(window: visibility, startDelay: startDelay, start: { preview.setRunning(true) }, stop: { preview.setRunning(false) })
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {}
    func setPlayable(_ playable: Bool) { gate?.setPlayable(playable) }
}

final class DesktopCapturerNativePreview: LoomHostProvider, LoomNativePlaybackControl {
    let nativeHost: LoomHost
    private let gate: DesktopCaptureGate
    var hitPolicy: LoomNativeHitPolicy { .none }
    var followsAncestorOpacity: Bool { true }
    var playsInBackgroundWindow: Bool { true }

    init(source: DesktopCaptureSourceMac, manager: DesktopCaptureSourceManagerMac, size: CGSize, visibility: Signal<Bool, NoError>) {
        let scope = DesktopCaptureSourceScopeMac(source: source, data: DesktopCaptureSourceDataMac(size: CGSize(width: size.width * 2.5, height: size.height * 2.5), fps: 24, captureMouse: true))
        nativeHost = manager.create(forScope: scope)
        gate = DesktopCaptureGate(window: visibility, startDelay: 0, start: { [weak manager] in manager?.start(scope) }, stop: { [weak manager] in manager?.stop(scope) })
    }

    func setPlayable(_ playable: Bool) { gate.setPlayable(playable) }
    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

final class DesktopCapturerMicrophoneLayer: LoomLayerProvider {
    static let prefix = "desktopCapturer:microphone:"

    private let player = LottieLayerPlayer(frame: .zero)
    private var stickers: [String: Data] = [:]
    var nativeContent: LoomHostLayer { player.layer }

    static func request(_ source: String) -> (sticker: String, policy: LottiePlayPolicy)? {
        guard source.hasPrefix(prefix) else { return nil }
        let options = source.dropFirst(prefix.count).split(separator: ":").map(String.init)
        guard options.count == 2, options[0] == "voice_chat_mute" || options[0] == "voice_chat_unmute" else { return nil }
        return (options[0], .toEnd(from: options[1] == "play" ? 0 : .max))
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        guard size.width > 0, size.height > 0, let (sticker, policy) = Self.request(element.style.image),
              let data = stickers[sticker] ?? LocalBundleResources.bytes(name: sticker, ext: "tgs") else { return }
        stickers[sticker] = data
        player.layer.bounds.size = size
        player.set(LottieAnimation(compressed: data, key: .init(key: .bundle(sticker), size: size, backingScale: max(1, Int(scale))),
                                   cachePurpose: .none, playPolicy: policy, runOnQueue: .mainQueue()), saveContext: true)
    }
}
