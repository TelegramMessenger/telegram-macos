import Cocoa
import LoomAppKit; import FoundationUtils
import TelegramTheme
import SwiftSignalKit
import WalletContext
import UniqueGiftRenderer
import LoomCore
import LoomUI

@available(macOS 10.15, *)
final class WalletCollectablesGrid {
    private let getCoordinateView: () -> LoomView?
    weak var stage: WalletCollectablesStage?
    var open: ((WalletContext.Collectible) -> Void)?
    var observeArtwork: ((WalletContext.Collectible) -> Disposable?)?
    var order: [String] = []
    private var collectibles: [String: WalletContext.Collectible] = [:]
    private var artworkObservations: [String: Disposable] = [:]
    private var realized: Set<String> = []
    private var updateScheduled = false
    private var wiggling: (id: String, since: CFTimeInterval?)?
    var tilesChanged: (() -> Void)?
    var visibilityChanged: (() -> Void)?

    init(coordinateView: @escaping () -> LoomView?) {
        self.getCoordinateView = coordinateView
    }

    deinit {
        artworkObservations.values.forEach { $0.dispose() }
    }

    var coordinateView: LoomView? { getCoordinateView() }

    static func elementId(_ id: String) -> String {
        return "collectible_" + id
    }

    private func renderedFrame(_ id: String, in view: LoomView) -> NSRect? {
        guard let element = view.element(id: Self.elementId(id)) else {
            return nil
        }
        let frame = view.rect(of: element)
        return frame.width > 0 ? frame : nil
    }

    private func isVisible(_ id: String, in view: LoomView) -> Bool {
        guard let frame = renderedFrame(id, in: view) else {
            return false
        }
        return !view.isHiddenOrHasHiddenAncestor && frame.intersects(view.visibleRect)
    }

    var visibleIds: [String] {
        guard let view = coordinateView, view.window != nil else {
            return []
        }
        return order.filter { isVisible($0, in: view) }
    }

    var isShown: Bool {
        return !visibleIds.isEmpty
    }

    func appeared(_ id: String) {
        realized.insert(id)
        scheduleUpdate()
    }

    func disappeared(_ id: String) {
        realized.remove(id)
        scheduleUpdate()
    }

    func refreshVisibility() {
        if !updateScheduled && !order.isEmpty {
            scheduleUpdate()
        }
    }

    func scheduleUpdate() {
        guard !updateScheduled else {
            return
        }
        updateScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else {
                return
            }
            self.updateScheduled = false
            self.syncArtworkObservations()
            self.tilesChanged?()
            self.visibilityChanged?()
        }
    }

    private func syncArtworkObservations() {
        for (id, disposable) in artworkObservations where !realized.contains(id) {
            disposable.dispose()
            artworkObservations[id] = nil
        }
        for id in realized where artworkObservations[id] == nil {
            guard let collectible = collectibles[id], collectible.kind == .gift, let disposable = observeArtwork?(collectible) else {
                continue
            }
            artworkObservations[id] = disposable
        }
    }

    func setModelWiggle(_ id: String, since: CFTimeInterval?) {
        guard wiggling?.id != id || wiggling?.since != since, let view = coordinateView else { return }
        wiggling = (id, since)
        _ = view.handle("tileWiggle", [.string(id), since.map { .double($0) } ?? .null])
    }

    func setReturn(_ id: String, since: CFTimeInterval?) {
        _ = coordinateView?.handle("tileReturn", [.string(id), since.map { .double($0) } ?? .null])
    }

    func tileFrame(_ id: String, in target: NSView) -> NSRect? {
        guard let view = coordinateView, let window = view.window, target.window === window,
              let frame = frameInGrid(id) else {
            return nil
        }
        return target.convert(frame, from: view)
    }

    private func frameInGrid(_ id: String) -> NSRect? {
        guard let view = coordinateView, view.window != nil else {
            return nil
        }
        if let frame = renderedFrame(id, in: view) {
            return frame
        }
        guard let tiles = view.element(id: "collectibles"), view.handle("placeTile", [.string(id)]),
              let place = view.runtime.value(of: "placedTile")?.asList?.compactMap(\.asDouble), place.count == 3 else {
            return nil
        }
        let origin = view.rect(of: tiles).origin
        return NSRect(x: origin.x + place[0], y: origin.y + place[1], width: place[2], height: place[2])
    }

    private func windowPoint(_ id: String, _ local: CGPoint) -> NSPoint? {
        guard let view = coordinateView, view.window != nil, let frame = frameInGrid(id) else {
            return nil
        }
        return view.convert(NSPoint(x: frame.minX + local.x, y: frame.minY + local.y), to: nil)
    }

    func updateTiles(collectibles: [String: WalletContext.Collectible]? = nil) {
        if let collectibles {
            self.collectibles = collectibles
            scheduleUpdate()
        }
        tilesChanged?()
    }

    func lift(_ id: String, at point: CGPoint) {
        guard let stage, let start = windowPoint(id, point), stage.beginCellDrag(id, in: self, windowPoint: start), let window = coordinateView?.window else {
            return
        }
        stage.moveCellDrag(to: window.mouseLocationOutsideOfEventStream)
    }

    func move(_ id: String, to point: CGPoint) {
        guard let target = windowPoint(id, point) else {
            return
        }
        stage?.moveCellDrag(to: target)
    }

    func release(_ id: String, at point: CGPoint) {
        stage?.endCellDrag(at: windowPoint(id, point))
    }

    func magnify(_ magnification: CGFloat) {
        stage?.adjustDrag(magnification: magnification)
    }

    func rotate(_ degrees: CGFloat) {
        stage?.adjustDrag(rotation: degrees)
    }

    func openTile(_ id: String) {
        guard let collectible = collectibles[id] else {
            return
        }
        open?(collectible)
    }

    func showMenu(_ id: String, facts: Value) {
        guard let view = coordinateView, let event = Platform.current.input.nativeEvent else {
            return
        }
        stage?.showMenu(for: id, facts: facts, event: event, anchor: view)
    }

    func perform(_ id: String, action: String) {
        stage?.menuAction(id, color: action == "color")
    }

    static func implement(_ libraries: LoomLibraries, grid: @escaping () -> WalletCollectablesGrid?) {
        libraries.bindAction("walletCollectibleGrid.lift") { (id: String, x: Double, y: Double, _: LoomCall) in
            grid()?.lift(id, at: CGPoint(x: x, y: y))
        }
        libraries.bindAction("walletCollectibleGrid.move") { (id: String, x: Double, y: Double, _: LoomCall) in
            grid()?.move(id, to: CGPoint(x: x, y: y))
        }
        libraries.bindAction("walletCollectibleGrid.release") { (id: String, x: Double, y: Double, _: LoomCall) in
            grid()?.release(id, at: CGPoint(x: x, y: y))
        }
        libraries.bindAction("walletCollectibleGrid.magnify") { (value: Double, _: LoomCall) in grid()?.magnify(CGFloat(value)) }
        libraries.bindAction("walletCollectibleGrid.rotate") { (value: Double, _: LoomCall) in grid()?.rotate(CGFloat(value)) }
        libraries.bindAction("walletCollectibleGrid.appeared") { (id: String, _: LoomCall) in grid()?.appeared(id) }
        libraries.bindAction("walletCollectibleGrid.disappeared") { (id: String, _: LoomCall) in grid()?.disappeared(id) }
        libraries.bindAction("walletCollectibleGrid.open") { (id: String, _: LoomCall) in grid()?.openTile(id) }
        libraries.bindAction("walletCollectibleGrid.menu") { (id: String, facts: Value, _: LoomCall) in grid()?.showMenu(id, facts: facts) }
        libraries.bindAction("walletCollectibleGrid.perform") { (id: String, action: String, _: LoomCall) in grid()?.perform(id, action: action) }
    }
}

@available(macOS 10.15, *)
enum WalletCollectibleTiles {
    static let imagePrefix = "walletTile:"
    static let photoPrefix = "walletTilePhoto:"

    static func record(_ collectible: WalletContext.Collectible, artwork: WalletCollectibleArtwork, stage: Value, canStyle: Bool, revision: String) -> Value {
        let filter = theme.contentFilter
        return .record([
            "gift": collectible.kind == .gift ? .record([
                "name": .string(collectible.name),
                "number": (artwork.gift ?? collectible.nft?.gift).map { .int(Int($0.number)) } ?? .null,
            ]) : .null,
            "hasArt": .bool(artwork.art != nil),
            "inner": artwork.styleSource.map { .int(Int($0.inner)) } ?? .null,
            "outer": artwork.styleSource.map { .int(Int($0.outer)) } ?? .null,
            "contentFilter": walletContentFilterRecord(filter),
            "glass": .bool(System.liquidGlass),
            "photo": .bool(walletCollectibleWebFile(collectible.image ?? collectible.thumbnail) != nil),
            "lottie": .bool(walletCollectibleWebFile(collectible.lottie) != nil),
            "stage": stage,
            "canStyle": .bool(canStyle),
            "revision": .string(revision),
            "name": .string(collectible.name),
            "subtitle": .string(collectible.subtitle),
        ])
    }

    static func registerImages(_ images: LoomImagePipeline, photo: @escaping (String, CGSize, CGFloat, @escaping LoomImagePipeline.Deliver) -> (() -> Void)?) {
        images.register("theme:GiftRibbon") { _, _, _, deliver in
            deliver(TelegramThemeHooks.shared.image(.giftRibbon).precomposed(), true)
            return nil
        }
        images.register(photoPrefix) { name, size, scale, deliver in
            return photo(String(name.dropFirst(photoPrefix.count)), size, scale, deliver)
        }
        images.register(imagePrefix, baking: { name, _, _, _, deliver in
            let parts = name.dropFirst(imagePrefix.count).split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 4, let side = Double(parts[1]) else {
                deliver(nil, true)
                return nil
            }
            let artwork = WalletCollectibleArtworks.shared.current(parts[3])
            switch parts[0] {
            case "background":
                deliver(walletCollectibleBackground(artwork, side: CGFloat(side), patternOnly: false), true)
            case "backgroundPattern":
                deliver(walletCollectibleBackground(artwork, side: CGFloat(side), patternOnly: true), true)
            case let kind where kind.hasPrefix("art@"):
                deliver(Double(kind.dropFirst(4)).flatMap { WalletCollectibleArtworks.shared.art(parts[3], inset: $0) }, true)
            default:
                deliver(nil, true)
            }
            return nil
        })
    }
}

@available(macOS 10.15, *)
func walletCollectibleBackground(_ artwork: WalletCollectibleArtwork, side: CGFloat, patternOnly: Bool) -> CGImage? {
    guard side > 0, let source = artwork.styleSource, artwork.art != nil else {
        return nil
    }
    let colors = UniqueGiftColors(center: source.inner, edge: source.outer, pattern: source.pattern).mapped { theme.contentFilter.apply(rgb: $0) }
    let glyph = artwork.pattern.flatMap { UniqueGiftGlyph(image: $0) }?.mask
    return UniqueGiftBackgroundRenderer.makeImage(geometry: .item(size: NSMakeSize(side, side), giftCenterY: side / 2, cornerRadius: 0, patternOnly: patternOnly), colors: colors, glyph: glyph, scale: System.backingScale)
}
