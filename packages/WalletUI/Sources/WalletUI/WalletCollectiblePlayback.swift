import Foundation
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramContext
import WalletContext
import InlineStickerLayer
import LoomCore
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
        let gift, hasArt, hasModel, hasPhoto, hasLottie: Bool
        let style: WalletCollectibleArtwork.Shades?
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
        updates.set(Facts(rev: revision, gift: content?.gift == true, hasArt: artwork.art != nil, hasModel: artwork.modelFile != nil, hasPhoto: content?.image != nil,
                          hasLottie: content?.lottie != nil, style: artwork.shades).loomValue)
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
            if parts[1] != "photo", parts.count > 3, let argument = Double(parts[3]), argument.isFinite {
                deliver(self.artwork.image(String(parts[1]), argument, address: self.content?.collectible.address ?? "", size: size, scale: scale), true)
            } else if parts[1] == "photo", let image = walletCollectibleWebFile(self.content?.image) {
                return walletCollectiblePhoto(image, context: self.context, environment: self.environment, size: size, scale: scale, actualDimensions: true, deliver: deliver)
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
            let host = WalletCollectibleLottieLayer(context: self.context, file: lottie, address: content.collectible.address, synchronous: true)
            self.lottiePlayer = host
            return host
        }
    }
}

@available(macOS 10.15, *)
class WalletCollectibleModelHost: LoomLayerProvider {
    let nativeContent: LoomHostLayer = SimpleLayer()
    private let account: Account
    private var file: TelegramMediaFile?
    private var sticker: InlineStickerItemLayer?
    private weak var view: PlatformHost? { didSet { sticker?.superview = view } }
    private var size: CGSize = .zero
    private var reported = false
    private let preservesPlaybackOnResize: Bool
    var contentShown: ((WalletCollectibleModelHost) -> Void)?
    var finished: (() -> Void)?
    var draws = true

    init(account: Account, preservesPlaybackOnResize: Bool = false) {
        self.account = account
        self.preservesPlaybackOnResize = preservesPlaybackOnResize
    }

    func attached(to view: LoomHost?) { self.view = view as? PlatformHost }

    func set(_ file: TelegramMediaFile?) {
        guard file?.fileId != self.file?.fileId else { return }
        self.file = file
        rebuild()
    }

    func replay() { sticker?.playAgain() }

    func shown(_ frame: LoomPixelImage) {
        guard !reported else { return }
        reported = true
        contentShown?(self)
    }

    func fitted(_ size: CGSize, _ file: TelegramMediaFile) -> CGSize { size }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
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
        reported = false
        guard let file, size.width > 0 else { return }
        let frame = CGRect(origin: .zero, size: fitted(size, file))
        let current = InlineStickerItemLayer(account: account, file: file, size: frame.size, playPolicy: .onceEnd, ignorePreview: true)
        current.contentDidUpdate = { [weak self, weak current] image in
            if let self, let current, self.sticker === current { self.shown(image) }
        }
        if finished != nil { current.triggerOnState = (.finished, { [weak self] _ in self?.finished?() }) }
        sticker = current
        current.superview = view
        current.frame = frame
        current.opacity = draws ? 1 : 0
        layer.addSublayer(current)
        current.isPlayable = true
    }
}
