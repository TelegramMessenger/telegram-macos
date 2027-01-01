import Foundation
import PlatformServices; import FoundationUtils
import ColorPalette
import TelegramTheme
import SwiftSignalKit
import TelegramContext
import InputDataUI
import WalletContext
import LoomCore
import LoomTelegram
import LoomUI

@available(macOS 10.15, *)
struct WalletCollectibleFacts: LoomEncodableRecord {
    struct Gift: Encodable {
        let name: String
        let number: Int32?
    }
    let gift: Gift?
    let name, subtitle: String
    let hasArt, glass, photo, lottie, canStyle: Bool
    let inner, outer: Int32?
    let contentFilter: ContentFilter
    let stage: Value
    let revision: Int

    init(_ collectible: WalletContext.Collectible, stage: Value, canStyle: Bool) {
        let artwork = WalletCollectibleArtworks.shared.current(collectible.address)
        gift = collectible.kind == .gift ? Gift(name: collectible.name, number: (artwork.gift ?? collectible.nft?.gift)?.number) : nil
        (name, subtitle) = (collectible.name, collectible.subtitle)
        (hasArt, glass, self.canStyle) = (artwork.art != nil, System.liquidGlass, canStyle)
        photo = walletCollectibleWebFile(collectible.image ?? collectible.thumbnail) != nil
        lottie = walletCollectibleWebFile(collectible.lottie) != nil
        (inner, outer) = (artwork.styleSource?.inner, artwork.styleSource?.outer)
        (contentFilter, self.stage, revision) = (theme.contentFilter, stage, artwork.revision)
    }
}

@available(macOS 10.15, *)
final class WalletCollectablesGrid {
    private let context: any AccountContextProtocol
    private let stage: WalletCollectablesStage
    private let open: (WalletContext.Collectible, String) -> Void
    private let host: () -> (any LoomPageView)?
    private(set) var items: [String: WalletContext.Collectible] = [:]
    private var order: [String] = []
    private var observations: [String: Disposable] = [:]
    private var realized: Set<String> = []
    private var updateScheduled = false
    private var closed = false
    private let publisher = WalletLoomPublisher()
    private var published: Value?
    private let appearance = MetaDisposable()

    init(context: any AccountContextProtocol, stage: WalletCollectablesStage, host: @escaping () -> (any LoomPageView)?, open: @escaping (WalletContext.Collectible, String) -> Void) {
        (self.context, self.stage, self.host, self.open) = (context, stage, host, open)
        appearance.set((appearanceSignal |> deliverOnMainQueue).start(next: { [weak self] _ in self?.publish() }))
    }

    deinit {
        appearance.dispose()
        observations.values.forEach { $0.dispose() }
    }

    func close() {
        closed = true
        observations.values.forEach { $0.dispose() }
        observations = [:]
        stage.detach(grid: self)
    }

    var coordinateView: (any LoomPageView)? { closed ? nil : host() }

    static func elementId(_ id: String) -> String { "collectible_" + id }

    private func frame(_ id: String, in view: any LoomPageView) -> CGRect? {
        view.pageRect(id: Self.elementId(id)).flatMap { $0.width > 0 ? $0 : nil }
    }

    var visibleIds: [String] {
        guard let view = coordinateView, view.window != nil, !view.isHiddenOrHasHiddenAncestor else { return [] }
        return order.filter { frame($0, in: view)?.intersects(view.visibleRect) == true }
    }

    func update(_ collectibles: [WalletContext.Collectible]) {
        let items = Dictionary(collectibles.map { ($0.address, $0) }, uniquingKeysWith: { first, _ in first })
        guard items != self.items || collectibles.map(\.address) != order else { return }
        (self.items, order) = (items, collectibles.map(\.address))
        publish()
        if !closed { scheduleUpdate() }
    }

    func refreshVisibility() {
        if !order.isEmpty { scheduleUpdate() }
    }

    private func scheduleUpdate() {
        guard !updateScheduled else { return }
        updateScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.closed else { return }
            self.updateScheduled = false
            self.observeArtwork()
            self.publish()
            self.stage.gridDidUpdate()
        }
    }

    private func observeArtwork() {
        for (id, observation) in observations where !realized.contains(id) || items[id] == nil {
            observation.dispose()
            observations[id] = nil
        }
        for id in realized where observations[id] == nil {
            guard let item = items[id], item.kind == .gift else { continue }
            observations[id] = WalletCollectibleArtworks.shared.artwork(item, context: context).start(next: { [weak self] _ in self?.publish() })
        }
    }

    func subscribe(_ update: @escaping (Value) -> Void) -> () -> Void {
        publisher.subscribe(initial: facts, update)
    }

    private var facts: Value {
        let stage = self.stage.facts.loomValue
        return items.mapValues { WalletCollectibleFacts($0, stage: stage, canStyle: self.stage.canApplyColor(for: $0.address)) }.loomValue
    }

    func publish() {
        guard !publisher.isEmpty else { return }
        let facts = self.facts
        guard facts != published else { return }
        published = facts
        publisher.send(facts)
    }

    func animate(_ handler: String, _ id: String, since: TimeInterval?) {
        _ = coordinateView?.handleTaking(handler, [.string(id), since.loomValue])
    }

    func tileFrame(_ id: String, in target: PlatformHost) -> CGRect? {
        guard let view = coordinateView, let window = view.window, target.hostWindow === window else { return nil }
        return place(id, in: view).map { target.rect($0, fromHost: view) }
    }

    private func place(_ id: String, in view: any LoomPageView) -> CGRect? {
        if let frame = frame(id, in: view) { return frame }
        guard let origin = view.pageRect(id: "collectibles")?.origin, view.handleTaking("placeTile", [.string(id)]),
              let place = LoomScreenController.owner(of: view)?.slotValue("placedTile")?.asList?.compactMap(\.asDouble), place.count == 3 else { return nil }
        return CGRect(x: origin.x + place[0], y: origin.y + place[1], width: place[2], height: place[2])
    }

    private func windowPoint(_ id: String, _ x: Double, _ y: Double) -> CGPoint? {
        guard let view = coordinateView, view.window != nil, let frame = place(id, in: view) else { return nil }
        return view.convert(CGPoint(x: frame.minX + x, y: frame.minY + y), to: nil)
    }

    func bind(_ libraries: LoomLibraries) {
        libraries.bind.walletCollectibleGrid.lift { [weak self] id, x, y, _ in
            guard let self, let start = self.windowPoint(id, x, y), self.stage.beginCellDrag(id, windowPoint: start),
                  let window = self.coordinateView?.window else { return }
            self.stage.moveCellDrag(to: window.mouseLocationOutsideOfEventStream)
        }
        libraries.bind.walletCollectibleGrid.move { [weak self] id, x, y, _ in
            if let self, let point = self.windowPoint(id, x, y) { self.stage.moveCellDrag(to: point) }
        }
        libraries.bind.walletCollectibleGrid.release { [weak self] id, x, y, _ in self?.stage.endCellDrag(at: self?.windowPoint(id, x, y)) }
        libraries.bind.walletCollectibleGrid.magnify { [weak self] value, _ in self?.stage.pinch(magnification: value) }
        libraries.bind.walletCollectibleGrid.rotate { [weak self] value, _ in self?.stage.pinch(degrees: value) }
        libraries.bind.walletCollectibleGrid.appeared { [weak self] id, _ in
            self?.realized.insert(id)
            self?.scheduleUpdate()
        }
        libraries.bind.walletCollectibleGrid.disappeared { [weak self] id, _ in
            self?.realized.remove(id)
            self?.scheduleUpdate()
        }
        libraries.bind.walletCollectibleGrid.open { [weak self] id, _ in
            if let self, !self.closed, let item = self.items[id] { self.open(item, "") }
        }
        libraries.bind.walletCollectibleGrid.menu { [weak self] id, facts, _ in
            if let self, let view = self.coordinateView { self.stage.showMenu(for: id, facts: facts, event: Platform.current.input.currentEvent, anchor: view) }
        }
        libraries.bind.walletCollectibleGrid.perform { [weak self] id, action, _ in
            guard let self, !self.closed else { return }
            if let item = self.items[id], item.kind == .username { self.open(item, action) } else { self.stage.menuAction(id, color: action == "color") }
        }
    }
}

@available(macOS 10.15, *)
enum WalletCollectibleImages {
    private static let baked = "walletAsset:"
    private static let scaled = "walletAssetScaled:"

    static func register(_ images: LoomImagePipeline, context: any AccountContextProtocol, item: @escaping (String) -> WalletContext.Collectible?) {
        let load: LoomImagePipeline.Loader = { name, size, scale, deliver in
            guard let key = key(name), let item = item(key.address) else {
                deliver(nil, true)
                return nil
            }
            if key.kind == "photo" { return photo(item, key.argument, context: context, size: size, scale: scale, deliver: deliver) }
            return (WalletCollectibleArtworks.shared.artwork(item, context: context)
            |> mapToSignal { artwork in
                artwork.image(key.kind, Double(key.argument) ?? 0, address: key.address, size: size, scale: scale)
                |> map { ($0, artwork.revision) }
            }
            |> filter { _, revision in WalletCollectibleArtworks.shared.current(key.address).revision == revision }
            |> map { image, revision in (image, revision > 0 && key.revision == String(revision)) }
            |> take(until: { SignalTakeAction(passthrough: true, complete: $0.1) }))
            .start(next: { image, final in deliver(image, final) }).dispose
        }
        images.register(baked, baking: { load($0, $1, $2, $4) })
        images.register(scaled, loader: load)
    }

    private static func key(_ name: String) -> (kind: String, argument: String, revision: String, address: String)? {
        let parts = name.split(separator: ":", maxSplits: 4, omittingEmptySubsequences: false).map(String.init)
        return parts.count == 5 ? (parts[1], parts[2], parts[3], parts[4]) : nil
    }

    private static func photo(_ item: WalletContext.Collectible, _ use: String, context: any AccountContextProtocol, size: CGSize, scale: CGFloat, deliver: @escaping LoomImagePipeline.Deliver) -> (() -> Void)? {
        let source = use == "chip" ? item.thumbnail ?? item.image : use == "tile" ? item.image ?? item.thumbnail : item.image
        guard let file = walletCollectibleWebFile(source) else {
            deliver(nil, true)
            return nil
        }
        return walletCollectiblePhoto(file, context: context, size: size, scale: scale, actualDimensions: use != "tile", deliver: deliver)
    }

    static func lottie(_ element: any LoomMediaSlot, context: any AccountContextProtocol, synchronous: Bool, item: (String) -> WalletContext.Collectible?) -> WalletCollectibleLottieLayer? {
        guard element.image.hasPrefix(baked), let key = key(element.image), key.kind == "lottie", let file = walletCollectibleWebFile(item(key.address)?.lottie) else { return nil }
        return WalletCollectibleLottieLayer(context: context, file: file, address: key.address, synchronous: synchronous)
    }
}
