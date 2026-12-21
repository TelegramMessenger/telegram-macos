import Cocoa
import TelegramContext
import WalletContext
import LoomCore
import LoomUI
import SceneEffects
import SwiftSignalKit
import TelegramTheme
import LoomAppKit; import FoundationUtils
import InputDataUI

@available(macOS 10.15, *)
final class WalletHomeLoomMedia {
    static let lottiePrefix = "wallet.collectibleLottie:"
    static let transferPrefix = "wallet.transfer:"

    private let context: any AccountContextProtocol
    private let environment: WalletUIEnvironment
    let stage: WalletCollectablesStage
    private let openCollectible: (WalletContext.Collectible) -> Void
    let cardSession: WalletCardSession

    private(set) var collectibleItems: [String: WalletContext.Collectible] = [:]
    private var collectibleGrid: WalletCollectablesGrid?
    private var gridRemoved = false
    private var collectibleOrder: [String] = []
    var gridHost: () -> LoomView? = { nil }
    var transferControl: (String) -> TransferControl? = { _ in nil }
    private var tileRevisions: [String: Int] = [:]
    private var themeRevision = 0
    private let tilePublisher = WalletLoomPublisher()
    private var publishedTiles: Value?
    private let themeDisposable = MetaDisposable()

    init(context: any AccountContextProtocol, environment: WalletUIEnvironment, stage: WalletCollectablesStage, receive: @escaping (LoomModalSource) -> Void, openCollectible: @escaping (WalletContext.Collectible) -> Void) {
        self.context = context
        self.environment = environment
        self.stage = stage
        self.openCollectible = openCollectible
        self.cardSession = WalletCardSession(account: context.account)
        cardSession.receive = { [weak cardSession] in
            receive(.region { [weak cardSession] in cardSession?.view.map { .init(view: $0, rect: $0.bounds) } })
        }
        cardSession.show(balance: nil, fiatRates: .null, name: "", address: "")
        themeDisposable.set((appearanceSignal
        |> deliverOnMainQueue).start(next: { [weak self] _ in
            guard let self else { return }
            self.themeRevision += 1
            self.publishTiles()
        }))
    }

    deinit {
        themeDisposable.dispose()
    }

    func registerImages(_ images: LoomImagePipeline) {
        WalletCollectibleTiles.registerImages(images, photo: { [weak self] address, size, scale, deliver in
            guard let self, let collectible = self.collectibleItems[address], let file = walletCollectibleWebFile(collectible.image ?? collectible.thumbnail) else {
                deliver(nil, true)
                return nil
            }
            return walletCollectiblePhoto(file, context: self.context, environment: self.environment, size: size, scale: scale, corners: LoomImageOptions(), actualDimensions: false, deliver: deliver)
        })
    }

    func subscribeTiles(_ update: @escaping (Value) -> Void) -> () -> Void {
        tilePublisher.subscribe(initial: tilesRecord(), update)
    }

    private func tilesRecord() -> Value {
        var tiles: [String: Value] = [:]
        let facts = stage.stickerFacts
        for (address, collectible) in collectibleItems {
            let revision = "\(themeRevision).\(tileRevisions[address] ?? 0)"
            tiles[address] = WalletCollectibleTiles.record(collectible, artwork: WalletCollectibleArtworks.shared.current(address), stage: facts, canStyle: stage.canApplyColor(for: address), revision: revision)
        }
        return .record(tiles)
    }

    func publishTiles() {
        guard !tilePublisher.isEmpty else { return }
        let tiles = tilesRecord()
        guard tiles != publishedTiles else { return }
        publishedTiles = tiles
        tilePublisher.send(tiles)
    }

    private func observeArtwork(_ collectible: WalletContext.Collectible) -> Disposable {
        let address = collectible.address
        return WalletCollectibleArtworks.shared.artwork(collectible, context: context).start(next: { [weak self] _ in
            guard let self else { return }
            self.tileRevisions[address, default: 0] += 1
            self.publishTiles()
        })
    }

    func update(collectibles: [WalletContext.Collectible]) {
        let items = Dictionary(collectibles.map { ($0.address, $0) }, uniquingKeysWith: { first, _ in first })
        let order = collectibles.map(\.address)
        guard items != collectibleItems || order != collectibleOrder else { return }
        collectibleItems = items
        collectibleOrder = order
        guard !gridRemoved else {
            publishTiles()
            return
        }
        let grid = self.grid
        grid.order = order
        grid.updateTiles(collectibles: items)
    }

    var activeGrid: WalletCollectablesGrid? {
        return collectibleGrid
    }

    private var grid: WalletCollectablesGrid {
        if let collectibleGrid {
            return collectibleGrid
        }
        let grid = WalletCollectablesGrid(coordinateView: gridHost)
        grid.order = collectibleOrder
        grid.tilesChanged = { [weak self] in
            self?.publishTiles()
        }
        grid.visibilityChanged = { [weak stage] in
            stage?.gridDidUpdate()
        }
        grid.open = { [weak self] collectible in
            self?.openCollectible(collectible)
        }
        grid.observeArtwork = { [weak self] collectible in
            self?.observeArtwork(collectible)
        }
        collectibleGrid = grid
        stage.attach(grid: grid)
        return grid
    }

    func refreshCollectibleVisibility() {
        collectibleGrid?.refreshVisibility()
    }

    func removeGrid() {
        gridRemoved = true
        if let collectibleGrid {
            stage.detach(grid: collectibleGrid)
            self.collectibleGrid = nil
        }
    }

    var media: LoomNativeControlFactory {
        return { [weak self] element, _ in
            guard let self, element.kind == .media else { return nil }
            guard element.style.image.hasPrefix(WalletHomeLoomMedia.transferPrefix) else { return nil }
            let id = String(element.style.image.dropFirst(WalletHomeLoomMedia.transferPrefix.count))
            return self.transferControl(id)
        }
    }

    var layers: LoomHostedLayerFactory {
        return { [weak self] element in
            guard let self, element.style.image.hasPrefix(Self.lottiePrefix) else { return nil }
            let address = String(element.style.image.dropFirst(Self.lottiePrefix.count))
            guard let collectible = self.collectibleItems[address], let file = walletCollectibleWebFile(collectible.lottie) else { return nil }
            let key = "wallet_collectible_tile_\(address)_\(file.resource.id.stringRepresentation)"
            return WalletCollectibleLottieLayer(context: self.context, file: file, synchronous: false, cacheKey: { _ in key })
        }
    }
}

@available(macOS 10.15, *)
final class TransferControl: LoomNativeAnimatedControl {
    let diamond: InteractiveDiamondView
    var landed: (() -> Void)?
    private var values = ["width": 34.0, "speed": 2.0 * .pi / 26.0, "done": 0.0]
    private var isDark = theme.colors.isDark

    init(diamond: InteractiveDiamondView) {
        self.diamond = diamond
    }

    var view: NSView { diamond.slot.view }
    var followsAncestorMotion: Bool { true }
    var followsAncestorOpacity: Bool { true }
    var hitPolicy: LoomNativeHitPolicy { .none }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        isDark = theme.isDark
        draw()
    }

    func apply(_ values: [String: Double]) {
        self.values.merge(values) { $1 }
        draw()
    }

    func handle(event name: String, arguments: [Value]) {
        switch name {
        case "spin":
            diamond.spin(Float(arguments.first?.asDouble ?? 0), decay: Float(arguments.last?.asDouble ?? 0))
        case "landed":
            landed?()
        case "rest":
            diamond.isRenderingEnabled = false
        default:
            break
        }
    }

    private func draw() {
        diamond.updateWalletTransfer(width: CGFloat(values["width"] ?? 34), rotationSpeed: Float(values["speed"] ?? 0), completion: values["done"] == 1, isDark: isDark)
    }
}
