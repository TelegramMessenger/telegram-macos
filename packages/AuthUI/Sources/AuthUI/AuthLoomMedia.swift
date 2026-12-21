import QuartzCore
import FeatureNavigation
import ImageDecodeXPC
import LoomAppKit
import SwiftSignalKit
import LottiePlayer
import TelegramHelpers
import TelegramMediaResources
import TelegramTheme
import ColorPalette
import LoomCore
import LoomUI

private enum AuthAnimatedSticker: String {
    case keychain
    case code_note
    case email_recovery
    case qrcode_matrix
    case login_airplane
    case login_word
    case pirate_flag

    private static let cachedData = Atomic<[String: Data]>(value: [:])

    var data: Data? {
        let name = self.rawValue
        if let data = Self.cachedData.with({ $0[name] }) {
            return data
        }
        guard let data = LocalBundleResources.bytes(name: name, ext: "tgs") else { return nil }
        _ = Self.cachedData.modify { current in
            var current = current
            current[name] = data
            return current
        }
        return data
    }
}

enum AuthLoomMedia {
    static let layers: LoomHostedLayerFactory = { element in
        let source = element.style.image
        if source.hasPrefix(AuthAnimationLayer.lottiePrefix) {
            return AuthAnimationLayer.lottie(source)
        }
        switch source {
        case "auth:qr-matrix": return AuthAnimationLayer(sticker: .qrcode_matrix, policy: .loop, followsTheme: false, colors: { [LottieColor(keyPath: "", color: dayClassicPalette.text)] })
        case "auth:qr-airplane": return AuthAnimationLayer(sticker: .login_airplane, policy: .loop, followsTheme: false, colors: { [] })
        default: return nil
        }
    }
}

private final class AuthAnimationLayer: LoomHostedLayer {
    static let lottiePrefix = "lottie:"

    let layer = CALayer()
    let playsMedia = true
    private let sticker: AuthAnimatedSticker
    private let policy: LottiePlayPolicy
    private let followsTheme: Bool
    private let colors: () -> [LottieColor]
    private weak var appliedTheme: PresentationTheme?
    private var context: AnimationPlayerContext?
    private var size: CGSize = .zero
    private var scale: CGFloat = 0
    private var playable = false
    private var playbackRevision = 0

    init(sticker: AuthAnimatedSticker, policy: LottiePlayPolicy, followsTheme: Bool, colors: @escaping () -> [LottieColor]) {
        self.sticker = sticker
        self.policy = policy
        self.followsTheme = followsTheme
        self.colors = colors
        layer.actions = ["contents": NSNull()]
    }

    static func lottie(_ source: String) -> AuthAnimationLayer? {
        let parts = source.dropFirst(lottiePrefix.count).split(separator: ":")
        guard let name = parts.first, let sticker = AuthAnimatedSticker(rawValue: String(name)) else { return nil }
        let themed = sticker == .code_note
        return AuthAnimationLayer(sticker: sticker, policy: parts.dropFirst().contains("once") ? .onceEnd : .loop, followsTheme: themed, colors: {
            guard themed else { return [] }
            let colors = presentation.colors
            return [
                LottieColor(keyPath: "Bubble.Group 1.Fill 1", color: colors.accent),
                LottieColor(keyPath: "Note.Path.Fill 1", color: colors.grayText),
                LottieColor(keyPath: "Note.Path-2.Stroke 1", color: colors.grayText),
                LottieColor(keyPath: "Phone.Combined-Shape.Fill 1", color: colors.grayText),
            ]
        })
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        let themed = followsTheme && appliedTheme !== presentation
        guard self.size != size || self.scale != scale || themed else { return }
        self.size = size
        self.scale = scale
        if followsTheme {
            appliedTheme = presentation
        }
        updatePlayback()
    }

    func setPlayable(_ playable: Bool) {
        guard self.playable != playable else { return }
        self.playable = playable
        updatePlayback()
    }

    private func updatePlayback() {
        playbackRevision += 1
        guard playable, size.width > 0, size.height > 0, scale > 0, let data = sticker.data else {
            context = nil
            return
        }
        let revision = playbackRevision
        let animation = LottieAnimation(compressed: data, key: .init(key: .bundle(sticker.rawValue), size: size, backingScale: Int(scale), fitzModifier: nil), playPolicy: policy, colors: colors())
        context = AnimationPlayerContext(animation, displayFrame: { [weak self] frame, _ in
            let image = frame.image
            DispatchQueue.main.async { [weak self] in
                guard let self, self.playbackRevision == revision else { return }
                self.layer.contents = image
            }
        }, release: {}, updateState: { _ in })
    }
}

final class AuthQrImages: LoomImageSource {
    private static let prefix = "authQr:"

    func handles(_ name: String) -> Bool {
        name.hasPrefix(Self.prefix)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard handles(name), size.width > 0, size.height > 0, scale > 0 else { return nil }
        let url = String(name.dropFirst(Self.prefix.count))
        guard !url.isEmpty else { return nil }
        let versions = qrCode(string: url, color: dayClassicPalette.text, backgroundColor: dayClassicPalette.background, icon: .custom(theme.icons[.login_qr_empty_cap]))
        let disposable = versions.start(next: { _, generate in
            let arguments = TransformImageArguments(corners: LoomImageOptions(radius: 10), imageSize: size, boundingSize: size, scale: scale)
            update(generate(arguments)?.makeImage(), true)
        })
        return LoomImageRequest(cancel: { disposable.dispose() })
    }
}

final class AuthSignupPhotos {
    let images = LoomPickedImages(limit: 1)
    private var generation = 0

    func clear() {
        generation += 1
        images.removeAll()
    }

    func pick(event: String, call: LoomCall) {
        guard let window = (call.origin as? LoomView)?.window as? Window else { return }
        let previewScale = min(2, max(1, window.backingScaleFactor))
        FeatureFilePanelsHooks.filePanel(with: FeatureFilePanelsHooks.photoExts, allowMultiple: false, canChooseDirectories: false, for: window, completion: { [weak self] paths in
            guard let self, let path = paths?.first else { return }
            self.clear()
            let generation = self.generation
            call.send(event, [.string(path), .string("")])
            isolatedImage(contentsOf: URL(fileURLWithPath: path)) { [weak self] image in
                guard self?.generation == generation, let image = image?._cgImage else { return }
                LoomImagePipeline.background { [weak self] in
                    guard let preview = LoomImageTransform.apply(image, size: CGSize(width: 140, height: 140), scale: previewScale, options: .init()) else { return }
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.generation == generation,
                              let view = call.origin as? LoomView,
                              view.runtime.value(of: "photo") == .string(path) else { return }
                        call.send(event, [.string(path), .string(self.images.add(preview))])
                    }
                }
            }
        })
    }
}
