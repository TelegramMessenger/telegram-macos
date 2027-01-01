import Foundation
import SwiftSignalKit
import TelegramCore
import TelegramContext
import WalletContext
import LoomApp; import LoomCore
import LoomTelegram
import LoomUI
import LoomTelegramAPI
import PlatformServices
@available(macOS 10.15, *)
final class WalletCollectiblePlayback: LoomPlaybackSlot {
    struct Content: Equatable {
        let collectible: WalletContext.Collectible
        let gift: Bool
        let image: WalletNftFile?
        let lottie: WalletNftFile?
    }

    private struct Facts: LoomEncodableRecord {
        let rev: String
        let gift, hasArt, hasPhoto, hasLottie: Bool
        let model: String?
        let style: WalletCollectibleArtwork.Shades?
    }

    private let context: any AccountContextProtocol
    private let updates = ValuePromise<Value>(.null, ignoreRepeated: true)
    private let request = MetaDisposable()
    private(set) var content: Content?
    private var artwork = WalletCollectibleArtwork()
    private var revision = ""
    private weak var lottiePlayer: WalletCollectibleLottieLayer?

    init(context: any AccountContextProtocol, content: Content?) {
        self.context = context
        update(content)
    }

    deinit { request.dispose() }

    func update(_ content: Content?) {
        guard self.content != content || revision.isEmpty else { return }
        request.set(nil)
        self.content = content
        apply(WalletCollectibleArtwork())
        guard let content, content.gift else { return }
        request.set((WalletCollectibleArtworks.shared.artwork(content.collectible, context: context)
        |> deliverOnMainQueue).start(next: { [weak self] art in
            if self?.content == content { self?.apply(art) }
        }))
    }

    private func apply(_ artwork: WalletCollectibleArtwork) {
        self.artwork = artwork
        revision = UUID().uuidString
        updates.set(Facts(rev: revision, gift: content?.gift == true, hasArt: artwork.art != nil, hasPhoto: content?.image != nil,
                          hasLottie: content?.lottie != nil, model: artwork.model?.key, style: artwork.shades).loomValue)
    }

    func observePlayback(_ update: @escaping (Value) -> Void) -> () -> Void {
        updates.get().start(next: update).dispose
    }

    func replay() { lottiePlayer?.replay() }

    func registerImages(in pipeline: LoomImagePipeline) {
        pipeline.register("walletHero:") { [weak self] name, size, scale, deliver in
            let parts = name.split(separator: ":")
            guard let self, parts.count >= 3, parts[2] == self.revision else { deliver(nil, true); return nil }
            if parts[1] != "photo", parts.count > 3, let argument = Double(parts[3]), argument.isFinite {
                return self.artwork.image(String(parts[1]), argument, address: self.content?.collectible.address ?? "", size: size, scale: scale)
                    .start(next: { [weak self] image in
                        guard let self, parts[2] == self.revision else { return }
                        deliver(image, true)
                    }).dispose
            } else if parts[1] == "photo", let image = walletCollectibleWebFile(self.content?.image) {
                return walletCollectiblePhoto(image, context: self.context, size: size, scale: scale, actualDimensions: true, deliver: deliver)
            } else {
                deliver(nil, true)
            }
            return nil
        }
    }

    var layers: LoomHostedLayerFactory {
        return { [weak self] element in
            guard let self, element.style.image == "walletHero.lottie:\(self.revision)", let content = self.content, let lottie = walletCollectibleWebFile(content.lottie) else { return nil }
            let host = WalletCollectibleLottieLayer(context: self.context, file: lottie, address: content.collectible.address, synchronous: true)
            self.lottiePlayer = host
            return host
        }
    }
}
