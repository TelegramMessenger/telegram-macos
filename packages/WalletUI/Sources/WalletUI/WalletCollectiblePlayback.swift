import Cocoa
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramContext
import WalletContext
import InlineStickerLayer
import LoomCore
import LoomUI
import LoomTelegramAPI

@available(macOS 10.15, *)
final class WalletCollectiblePlayback: LoomPlaybackSlot {
    struct Content: Equatable {
        let collectible: WalletContext.Collectible
        let gift: Bool
        let image: WalletNftFile?
        let lottie: WalletNftFile?
    }

    private let context: any AccountContextProtocol
    private let environment: WalletUIEnvironment
    private let updates = ValuePromise<Value>(.null, ignoreRepeated: true)
    private let request = MetaDisposable()
    private(set) var content: Content?
    private var artwork = WalletCollectibleArtwork()
    private var revision = ""
    private weak var model: WalletCollectibleModelHost?
    private weak var lottiePlayer: WalletCollectibleLottieLayer?

    init(context: any AccountContextProtocol, environment: WalletUIEnvironment, content: Content?) {
        self.context = context
        self.environment = environment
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
        model?.set(artwork.modelFile.flatMap(walletDecodedMediaFile))
        updates.set(["rev": .string(revision), "gift": .bool(content?.gift == true),
                     "hasArt": .bool(artwork.art != nil), "hasModel": .bool(artwork.modelFile != nil),
                     "style": walletCollectibleStyleColors(artwork), "hasPhoto": .bool(content?.image != nil),
                     "hasLottie": .bool(content?.lottie != nil)])
    }

    func observePlayback(_ update: @escaping (Value) -> Void) -> () -> Void {
        updates.get().start(next: update).dispose
    }

    func replay() {
        model?.replay()
        lottiePlayer?.replay()
    }

    func registerImages(in pipeline: LoomImagePipeline) {
        pipeline.register("walletHero:") { [weak self] name, size, scale, deliver in
            let parts = name.split(separator: ":")
            guard let self, parts.count >= 3, parts[2] == self.revision else { deliver(nil, true); return nil }
            if parts[1] == "art" {
                let inset = parts.count > 3 ? Double(parts[3]) : nil
                deliver(inset.flatMap { self.artwork.artInset == $0 ? self.artwork.art : nil }, true)
            } else if parts[1] == "backdrop", parts.count > 3, let center = Double(parts[3]), center.isFinite {
                deliver(walletCollectibleBackdropImage(artwork: self.artwork, centerY: CGFloat(center), size: size, scale: scale), true)
            } else if parts[1] == "photo", let image = walletCollectibleWebFile(self.content?.image) {
                return walletCollectiblePhoto(image, context: self.context, environment: self.environment, size: size, scale: scale, corners: LoomImageOptions(), actualDimensions: true, deliver: deliver)
            } else {
                deliver(nil, true)
            }
            return nil
        }
    }

    var layers: LoomHostedLayerFactory {
        return { [weak self] element in
            guard let self else { return nil }
            if element.style.image == "walletHero.model" {
                let host = WalletCollectibleModelHost(account: self.context.account)
                host.set(self.artwork.modelFile.flatMap(walletDecodedMediaFile))
                self.model = host
                return host
            }
            guard element.style.image == "walletHero.lottie:\(self.revision)", let content = self.content, let lottie = walletCollectibleWebFile(content.lottie) else { return nil }
            let address = content.collectible.address
            let host = WalletCollectibleLottieLayer(context: self.context, file: lottie, synchronous: true, cacheKey: { data in
                "wallet_collectible_hero_\(address)_\(data.hashValue)"
            })
            self.lottiePlayer = host
            return host
        }
    }
}

@available(macOS 10.15, *)
final class WalletCollectibleModelHost: LoomHostedLayer {
    let layer = CALayer()
    private let account: Account
    private var file: TelegramMediaFile?
    private var sticker: InlineStickerItemLayer?
    private weak var view: NSView?
    private var size: CGSize = .zero
    private let preservesPlaybackOnResize: Bool
    var contentShown: ((WalletCollectibleModelHost) -> Void)?

    init(account: Account, preservesPlaybackOnResize: Bool = false) {
        self.account = account
        self.preservesPlaybackOnResize = preservesPlaybackOnResize
    }

    func hosted(in view: NSView?) {
        self.view = view
        sticker?.superview = view
    }

    func set(_ file: TelegramMediaFile?) {
        guard file?.fileId != self.file?.fileId else { return }
        self.file = file
        rebuild()
    }

    func replay() { sticker?.playAgain() }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        guard size.width > 0, size.height > 0, size != self.size else { return }
        self.size = size
        if preservesPlaybackOnResize, let sticker {
            sticker.frame = CGRect(origin: .zero, size: size)
        } else {
            rebuild()
        }
    }

    private func rebuild() {
        sticker?.removeFromSuperlayer()
        sticker = nil
        guard let file, size.width > 0 else { return }
        let current = InlineStickerItemLayer(account: account, file: file, size: size, playPolicy: .onceEnd, ignorePreview: true)
        if contentShown != nil {
            current.contentDidUpdate = { [weak self, weak current] _ in
                guard let self, let current, self.sticker === current else { return }
                current.contentDidUpdate = nil
                self.contentShown?(self)
            }
        }
        sticker = current
        current.superview = view
        current.frame = CGRect(origin: .zero, size: size)
        layer.addSublayer(current)
        current.isPlayable = true
    }
}
