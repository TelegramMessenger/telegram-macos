import FeatureNavigation
import Foundation
import ImageDecodeXPC
import PlatformServices
import LottiePlayer
import TelegramUtils
import TelegramMediaResources
import TelegramTheme
import ColorPalette
import LoomCore
import LoomUI

enum AuthLoomMedia {
    private static let animations = ["keychain", "code_note", "email_recovery", "login_airplane", "login_word", "pirate_flag"]

    static let layers: LoomHostedLayerFactory = { element in
        switch element.style.image {
        case "auth:qr-matrix": return layer("qrcode_matrix") { [LottieColor(keyPath: "", color: dayClassicPalette.text)] }
        case "auth:qr-airplane": return layer("login_airplane")
        default:
            let parts = element.style.image.components(separatedBy: ":")
            guard parts.count > 1, parts[0] == "lottie", animations.contains(parts[1]) else { return nil }
            return layer(parts[1], loops: !parts.contains("once"), colors: parts[1] == "code_note" ? noteColors : { [] })
        }
    }

    private static func layer(_ name: String, loops: Bool = true, colors: @escaping () -> [LottieColor] = { [] }) -> LoomHostedLayer? {
        LocalBundleResources.bytes(name: name, ext: "tgs").map { LottieLoomLayer(name: name, data: $0, loops: loops, colors: colors) }
    }

    private static func noteColors() -> [LottieColor] {
        let colors = presentation.colors
        return [
            LottieColor(keyPath: "Bubble.Group 1.Fill 1", color: colors.accent),
            LottieColor(keyPath: "Note.Path.Fill 1", color: colors.grayText),
            LottieColor(keyPath: "Note.Path-2.Stroke 1", color: colors.grayText),
            LottieColor(keyPath: "Phone.Combined-Shape.Fill 1", color: colors.grayText),
        ]
    }
}

final class AuthQrImages: LoomImageSource {
    private static let prefix = "authQr:"

    func handles(_ name: String) -> Bool {
        name.hasPrefix(Self.prefix)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        guard handles(name), size.width > 0, size.height > 0, scale > 0 else { return nil }
        let url = String(name.dropFirst(Self.prefix.count))
        guard !url.isEmpty else { return nil }
        update(QRCode.image(url, ink: dayClassicPalette.text, paper: dayClassicPalette.background, emblem: theme.icons[.login_qr_empty_cap], side: size.width, radius: 10, scale: scale), true)
        return LoomImageRequest(cancel: {})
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
        guard let window = (call.origin as? PlatformHost)?.hostWindow else { return }
        let previewScale = min(2, max(1, window.backingScaleFactor))
        FeatureFilePanelsHooks.filePanel(with: FeatureFilePanelsHooks.photoExts, allowMultiple: false, canChooseDirectories: false, for: window, completion: { [weak self] paths in
            guard let self, let path = paths?.first else { return }
            self.clear()
            let generation = self.generation
            call.send(event, [.string(path), .string("")])
            isolatedImage(contentsOf: URL(fileURLWithPath: path)) { [weak self] image in
                guard self?.generation == generation, let image else { return }
                LoomImagePipeline.background { [weak self] in
                    guard let preview = LoomImageTransform.apply(image, size: CGSize(width: 140, height: 140), scale: previewScale, options: .init()) else { return }
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.generation == generation,
                              let host = call.origin as? any LoomDocumentHost,
                              host.runtime.value(of: "photo") == .string(path) else { return }
                        call.send(event, [.string(path), .string(self.images.add(preview))])
                    }
                }
            }
        })
    }
}
