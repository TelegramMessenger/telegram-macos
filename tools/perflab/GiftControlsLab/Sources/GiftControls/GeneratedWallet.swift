import Cocoa
import SwiftSignalKit
final class WalletCollectibleArtworks {
    static let shared = WalletCollectibleArtworks()
    static let artSide: Int = 320
    static let artInset: CGFloat = 0.035
    static let patternSide: Int = 160

    private let queue = Queue(name: "org.telegram.walletCollectibleArtworks", qos: .userInitiated)
    private var values: [String: WalletCollectibleArtwork] = [:]
    private var promises: [String: Promise<WalletCollectibleArtwork>] = [:]
    private var requested: Set<String> = []
    private var requestedModels: [String: MediaId] = [:]
    private var requestedPatterns: [String: MediaId] = [:]
    private var disposableSets: [String: DisposableSet] = [:]

    func current(_ address: String) -> WalletCollectibleArtwork {
        return values[address] ?? WalletCollectibleArtwork()
    }

    func updates(_ address: String) -> Signal<WalletCollectibleArtwork, NoError> {
        return promise(address).get()
    }

    @available(macOS 10.15, *)
    func artwork(_ collectible: WalletContext.Collectible, context: any AccountContextProtocol, modelFile: Data? = nil) -> Signal<WalletCollectibleArtwork, NoError> {
        assert(Thread.isMainThread)
        let promise = self.promise(collectible.address)
        load(collectible, context: context, modelFile: modelFile)
        return promise.get()
    }

    @available(macOS 10.15, *)
    func preload(_ collectible: WalletContext.Collectible, context: any AccountContextProtocol, modelFile: Data?) {
        assert(Thread.isMainThread)
        load(collectible, context: context, modelFile: modelFile)
    }

    private func promise(_ address: String) -> Promise<WalletCollectibleArtwork> {
        if let current = promises[address] {
            return current
        }
        let promise = Promise<WalletCollectibleArtwork>(current(address))
        promises[address] = promise
        return promise
    }

    private func update(_ address: String, _ f: (inout WalletCollectibleArtwork) -> Void) {
        var value = current(address)
        f(&value)
        values[address] = value
        promise(address).set(.single(value))
    }

    private func disposables(_ address: String) -> DisposableSet {
        if let current = disposableSets[address] {
            return current
        }
        let set = DisposableSet()
        disposableSets[address] = set
        return set
    }

    @available(macOS 10.15, *)
    private func load(_ collectible: WalletContext.Collectible, context: any AccountContextProtocol, modelFile: Data?) {
        let address = collectible.address
        guard collectible.kind == .gift else {
            return
        }
        let postbox = context.account.postbox
        if let modelFile, current(address).modelFile == nil, let file = walletDecodedMediaFile(modelFile) {
            loadModel(file, address: address, postbox: postbox)
        }
        guard !requested.contains(address) else {
            return
        }
        requested.insert(address)
        if let gift = collectible.nft?.gift {
            apply(gift, address: address, postbox: postbox)
        } else if let slug = collectible.giftSlug {
            let gift = context.engine.payments.getUniqueStarGift(slug: slug)
            |> map(Optional.init)
            |> `catch` { _ -> Signal<StarGift.UniqueGift?, NoError> in
                return .single(nil)
            }
            |> deliverOnMainQueue
            disposables(address).add(gift.start(next: { [weak self] gift in
                guard let self else {
                    return
                }
                guard let gift else {
                    self.requested.remove(address)
                    return
                }
                self.apply(gift, address: address, postbox: postbox)
            }))
        }
    }


    private func apply(_ gift: StarGift.UniqueGift, address: String, postbox: Postbox) {
        update(address) { $0.gift = gift; $0.art = true }
    }
    private func loadModel(_ file: TelegramMediaFile, address: String, postbox: Postbox) {
        guard requestedModels[address] != file.fileId else { return }
        requestedModels[address] = file.fileId
        update(address) { $0.modelFile = Data([UInt8(file.fileId)]) }
    }
}
@available(macOS 10.15, *)
func preloadWalletPeerCard(context: any AccountContextProtocol, card: WalletCard) {
    #if DEBUG && !BETA
    var addresses = Set<String>()
    for serverSticker in card.stickers.prefix(10) {
        guard let sticker = WalletContext.CardSticker(serverSticker: serverSticker, backgroundNftAddress: card.backgroundNft?.address), addresses.insert(sticker.gift.address).inserted else {
            continue
        }
        WalletCollectibleArtworks.shared.preload(sticker.gift, context: context, modelFile: sticker.modelFile)
    }
    #endif
}
