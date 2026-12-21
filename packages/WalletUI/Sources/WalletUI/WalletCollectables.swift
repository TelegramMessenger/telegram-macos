import Cocoa
import InputDataUI
import LoomCore
import LoomUI
import LoomAppKit; import FoundationUtils; import Colors
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import WalletContext

struct WalletStickerPose {
    var center: CGPoint
    var side: CGFloat
    var angle: CGFloat = 0
    var border: CGFloat = 1
    var opacity: CGFloat = 1

    var value: Value {
        .record([
            "x": .double(Double(center.x)), "y": .double(Double(center.y)), "side": .double(Double(side)),
            "angle": .double(Double(angle)), "border": .double(Double(border)), "opacity": .double(Double(opacity)),
        ])
    }
}

enum WalletCollectableImages {
    static func art(_ id: String) -> CGImage? {
        return WalletCollectibleArtworks.shared.current(id).art
    }
}

@available(macOS 10.15, *)
final class WalletCollectablesStage {
    static let limit = 10

    private struct Drag {
        let id: String
        let gift: WalletContext.Collectible
        let fromCard: Bool
    }

    private let context: any AccountContextProtocol
    private let walletContext: WalletContext
    private lazy var tutorial = WalletStickerTutorial(context: context)
    private var configuration: WalletConfiguration
    private weak var card: WalletCardSession?
    private weak var gridView: WalletCollectablesGrid?
    private var overlay: WalletStickerOverlay?
    private var drag: Drag?
    private var address: String?
    private var canEdit = false
    private var placements: [WalletContext.CardSticker] = []
    private var pendingCommit: [WalletContext.CardSticker]?
    private var collectibles: [String: WalletContext.Collectible] = [:]
    private var suppressed: Set<String> = []
    private var artworkDisposables: [String: Disposable] = [:]
    private var patterns: [String: CGImage] = [:]

    var limitReached: (() -> Void)?

    init(context: any AccountContextProtocol, walletContext: WalletContext) {
        self.context = context
        self.walletContext = walletContext
        self.configuration = WalletConfiguration.with(appConfiguration: context.appConfiguration)
    }

    deinit {
        for disposable in artworkDisposables.values {
            disposable.dispose()
        }
    }

    func attach(card: WalletCardSession) {
        if self.card !== card {
            self.card.map(detachHandlers(from:))
            self.card = card
            card.stickerEvent = { [weak self] event in
                self?.handle(event)
            }
            card.attached = { [weak self] in
                self?.sync()
            }
            syncCard(animated: false)
        }
        sync()
    }

    func gridDidUpdate() {
        let answer = tutorialAnswer(offered: nil)
        tutorial.updateVisibility(answer?["visible"]?.isTruthy == true)
        guard let id = answer?["gift"]?.asString, let gift = collectibles[id], let card, let grid = gridView,
              let spot = card.spreadSticker(excluding: id, aim: nil, scale: 1) else { return }
        tutorial.start(card: card, grid: grid, gift: gift, spot: spot, canStart: { [weak self] in
            self?.tutorialAnswer(offered: id)?["holds"]?.isTruthy == true
        })
    }

    private func tutorialAnswer(offered: String?) -> LoomRecord? {
        guard let view = gridView?.coordinateView else { return nil }
        let facts: Value = .record([
            "stage": stickerFacts,
            "accepts": .bool(card?.acceptsStickers == true),
            "visible": .list((gridView?.visibleIds ?? []).map(Value.string)),
            "seen": .bool(tutorial.seen),
            "offered": offered.map(Value.string) ?? .null,
        ])
        guard view.handle("stickerTutorial", [facts]), case let .record(answer)? = view.runtime.value(of: "stickerTutorialAnswer") else { return nil }
        return answer
    }

    func attach(grid: WalletCollectablesGrid) {
        gridView = grid
        grid.stage = self
    }

    func detach(grid: WalletCollectablesGrid) {
        if gridView === grid {
            gridView = nil
            tutorial.end()
        }
    }

    func hide(_ addresses: Set<String>) {
        guard addresses != suppressed else { return }
        suppressed = addresses
        syncCard()
    }

    func update(state: WalletContext.State) {
        let address = state.walletAddress
        if address != self.address {
            cancel()
            placements = []
            pendingCommit = nil
            card?.clearStyle()
        }
        self.address = address
        if case .wallet = state.phase {
            canEdit = true
        } else {
            canEdit = false
        }
        let stored = state.cardStickers
        for item in state.collectibles.items {
            collectibles[item.address] = item
        }
        if pendingCommit == stored {
            pendingCommit = nil
        }
        let value = pendingCommit ?? stored
        if value != placements {
            if let drag, drag.fromCard, !value.contains(where: { $0.gift.address == drag.id }) {
                cancel()
            }
            placements = value
        }
        overlay?.keepOnCard(placements.map(\.gift.address))
        prepareArtworks()
        sync()
    }

    private var styledIds: [String] {
        placements.filter { $0.style != nil }.map(\.gift.address)
    }

    var stickerFacts: Value {
        .record([
            "canEdit": .bool(canEdit),
            "dragging": drag.map { .string($0.id) } ?? .null,
            "editing": .bool(card?.isEditing == true),
            "pending": .bool(pendingCommit != nil),
            "placed": .list(placements.map { .string($0.gift.address) }),
            "styled": .list(styledIds.map(Value.string)),
            "sent": .list(suppressed.sorted().map(Value.string)),
            "carried": overlay?.carried ?? .list([]),
        ])
    }

    func invalidate() {
        cancel()
        card.map(detachHandlers(from:))
    }

    private func detachHandlers(from card: WalletCardSession) {
        card.stickerEvent = nil
        card.attached = nil
        card.stickerMode = .none
    }

    private func cancel() {
        tutorial.end()
        card?.cancelEdit()
        card?.deselect(animated: false)
        if drag != nil {
            drag = nil
            Platform.current.cursor.pop()
        }
        for id in overlay?.carriedIds ?? [] { gridView?.setReturn(id, since: nil) }
        finishOverlay()
        sync()
    }

    private func prepareArtworks() {
        let ids = Set(placements.map(\.gift.address))
        for (id, disposable) in artworkDisposables where !ids.contains(id) {
            disposable.dispose()
            artworkDisposables[id] = nil
        }
        for sticker in placements where artworkDisposables[sticker.gift.address] == nil {
            let id = sticker.gift.address
            artworkDisposables[id] = WalletCollectibleArtworks.shared.artwork(sticker.gift, context: context, modelFile: sticker.modelFile).start(next: { [weak self] artwork in
                self?.artworkUpdated(id, artwork)
            })
        }
    }

    private func artworkUpdated(_ id: String, _ artwork: WalletCollectibleArtwork) {
        if let style = artwork.style, let pattern = artwork.pattern {
            patterns[walletCardStyleKey(style)] = pattern
        }
        if let index = placements.firstIndex(where: { $0.gift.address == id }), let modelFile = artwork.modelFile, placements[index].modelFile != modelFile || (artwork.style != nil && walletCardStyleKey(placements[index].giftStyle) != walletCardStyleKey(artwork.style)) {
            let sticker = placements[index]
            placements[index] = WalletContext.CardSticker(gift: sticker.gift, x: sticker.x, y: sticker.y, angle: sticker.angle, scale: sticker.scale, modelFile: modelFile, geometryVersion: sticker.geometryVersion, style: sticker.style, giftStyle: artwork.style ?? sticker.giftStyle, aspectRatio: sticker.aspectRatio, cornerRadius: sticker.cornerRadius)
            if drag == nil {
                commit()
            }
        }
        sync()
    }

    private func sync() {
        syncCard()
        gridView?.updateTiles()
        guard card != nil else { return }
        gridDidUpdate()
    }

    private func syncCard(settling: String? = nil, animated: Bool = true) {
        guard let card else { return }
        card.stickerMode = canEdit ? .edit : .receive
        card.update(stickers: placements, stage: stickerFacts, settling: settling, animated: animated, canStyle: { [weak self] in self?.canApplyColor(for: $0) == true }, pattern: { [weak self] in self?.stylePattern($0.style) })
    }

    private func commit() {
        guard canEdit, let address else {
            return
        }
        placements = WalletContext.CardSticker.validated(placements)
        pendingCommit = placements
        walletContext.updateCardStickers(placements, walletAddress: address)
    }

    func updateConfiguration(_ configuration: WalletConfiguration) {
        self.configuration = configuration
    }

    func canCustomizeCard(for id: String) -> Bool {
        guard canEdit, let gift = placements.first(where: { $0.gift.address == id })?.gift ?? collectibles[id] else { return false }
        return gift.kind == .gift && WalletCollectableImages.art(id) != nil
    }

    func canApplyColor(for id: String) -> Bool {
        guard let gift = placements.first(where: { $0.gift.address == id })?.gift ?? collectibles[id] else { return false }
        let artwork = WalletCollectibleArtworks.shared.current(id)
        return artwork.style != nil && artwork.pattern != nil && configuration.allowsCardBackground(giftSlug: gift.giftSlug)
    }

    func isColorRestricted(for id: String) -> Bool {
        guard configuration.cardBackgroundGiftCollections != nil,
              let gift = placements.first(where: { $0.gift.address == id })?.gift ?? collectibles[id] else { return false }
        return !configuration.allowsCardBackground(giftSlug: gift.giftSlug)
    }

    func cardSticker(for id: String) -> WalletContext.CardSticker? {
        return placements.first(where: { $0.gift.address == id })
    }

    @discardableResult
    func showMenu(for id: String, facts: Value, event: NSEvent, anchor: NSView) -> Bool {
        guard case let .record(data) = facts else { return false }
        return LoomMenuHost.show("wallet.collectible.menu", bundle: .module, data: data.dictionary, event: event, for: anchor) { [weak self] picked in
            self?.menuAction(id, color: picked == "color")
        }
    }

    func placeFromDetails(_ id: String, color: Bool, source: NSView, sourceRect: CGRect) -> Bool {
        guard !sourceRect.isEmpty, placements.count < WalletCollectablesStage.limit, canPlace(id, color: color),
              let gift = collectibles[id], let window = card?.window, source.window === window,
              let spot = card?.spreadSticker(excluding: id, aim: nil, scale: 1), let overlay = prepareOverlay(window) else { return false }
        let frame = overlay.view.convert(sourceRect, from: source)
        let origin = WalletStickerPose(center: NSMakePoint(frame.midX, frame.midY), side: frame.width, border: 0)
        place(gift, from: origin.value, spot: spot, angle: 0, cause: "added", style: color ? WalletCollectibleArtworks.shared.current(id).style : nil)
        return true
    }

    private func canPlace(_ id: String, color: Bool) -> Bool {
        guard let view = gridView?.coordinateView, view.handle("askStickerPlace", [.string(id), .bool(color)]) else { return false }
        return view.runtime.value(of: "stickerPlaceAnswer")?.isTruthy == true
    }

    func menuAction(_ id: String, color: Bool) {
        guard canEdit, let card, let window = card.window else {
            return
        }
        let artwork = WalletCollectibleArtworks.shared.current(id)
        if color, placements.first(where: { $0.gift.address == id })?.style == nil {
            guard canApplyColor(for: id) else { return }
        }
        if let index = placements.firstIndex(where: { $0.gift.address == id }) {
            if color {
                let apply = placements[index].style == nil
                guard !apply || artwork.style != nil, let kept = card.styledAfter(styled: styledIds, id: id, change: apply ? "gain" : "drop") else {
                    return
                }
                placements = placements.map { $0.withStyle(kept.contains($0.gift.address) ? ($0.gift.address == id ? artwork.style : $0.style) : nil) }
            } else {
                if placements[index].gift.address == card.selectedSticker {
                    card.deselect(animated: true)
                }
                let sticker = placements.remove(at: index)
                if let overlay = prepareOverlay(window), let from = card.stickerPose(sticker, in: overlay.view) {
                    returnGift(id, from: from.value, cause: "removed")
                }
            }
            commit()
            sync()
        } else {
            guard let gift = collectibles[id], let grid = gridView, grid.coordinateView?.window === window, let overlay = prepareOverlay(window), let cell = tileRect(id, in: overlay), let spot = card.spreadSticker(excluding: id, aim: nil, scale: 1) else {
                WalletCollectablesStage.haptic()
                return
            }
            let from = Self.tile(cell)
            place(gift, from: from, spot: spot, angle: 0, cause: "added", style: color ? artwork.style : nil)
        }
    }

    func beginCellDrag(_ id: String, in grid: WalletCollectablesGrid, windowPoint: NSPoint) -> Bool {
        guard let gift = collectibles[id], let window = grid.coordinateView?.window, let overlay = prepareOverlay(window), let cell = tileRect(id, in: overlay) else {
            return false
        }
        let origin = Self.tile(cell)
        return pick(id, gift: gift, origin: origin, fromCard: false, scale: 1, windowPoint: windowPoint)
    }

    func moveCellDrag(to windowPoint: NSPoint) {
        guard let drag, !drag.fromCard else {
            return
        }
        move(to: windowPoint)
    }

    func endCellDrag(at windowPoint: NSPoint?) {
        guard let drag, !drag.fromCard else {
            return
        }
        if let windowPoint {
            move(to: windowPoint)
        }
        release()
    }

    private func handle(_ event: WalletCardSession.StickerEvent) {
        switch event {
        case let .pick(id, point, scale):
            guard let card, let window = card.window, let start = card.windowPoint(point), let overlay = prepareOverlay(window), let sticker = placements.first(where: { $0.gift.address == id }), let origin = card.stickerPose(sticker, in: overlay.view) else { return }
            _ = pick(id, gift: sticker.gift, origin: origin.value, fromCard: true, scale: scale, windowPoint: start)
        case let .detach(id, point, geometry, scale):
            guard let card, let window = card.window, let start = card.windowPoint(point), let overlay = prepareOverlay(window), let sticker = placements.first(where: { $0.gift.address == id }).map(geometry.applied(to:)), let origin = card.stickerPose(sticker, in: overlay.view) else { return }
            _ = pick(id, gift: sticker.gift, origin: origin.value, fromCard: true, scale: scale, windowPoint: start)
        case let .move(point):
            guard drag?.fromCard == true, let target = card?.windowPoint(point) else { return }
            move(to: target)
        case let .release(point):
            guard drag?.fromCard == true else { return }
            card?.windowPoint(point).map(move(to:))
            release()
        case let .pinch(magnification, degrees):
            guard drag?.fromCard == true else { return }
            overlay?.pinch(magnification: magnification, degrees: degrees)
        case .grabbed:
            Platform.current.cursor.set(.closedHand)
        case let .edited(id, geometry, outcome):
            edited(id, geometry, outcome)
        case .editing:
            gridView?.updateTiles()
        case let .menu(id, facts):
            guard let view = card?.view, let event = view.menuEvent ?? Platform.current.input.nativeEvent else { return }
            showMenu(for: id, facts: facts, event: event, anchor: view)
        }
    }

    func adjustDrag(magnification: CGFloat) {
        overlay?.pinch(magnification: magnification, degrees: 0)
    }

    func adjustDrag(rotation degrees: CGFloat) {
        overlay?.pinch(magnification: 0, degrees: degrees)
    }

    private func edited(_ id: String, _ geometry: WalletCardSession.Geometry, _ outcome: WalletCardSession.EditOutcome) {
        guard canEdit, let index = placements.firstIndex(where: { $0.gift.address == id }) else {
            return
        }
        Platform.current.cursor.set(.openHand)
        if outcome != .reverted {
            placements[index] = geometry.applied(to: placements[index])
        }
        commit()
        if outcome == .fits {
            sync()
        } else {
            syncCard(settling: id)
            gridView?.updateTiles()
        }
    }

    static func overlayHost(for view: NSView) -> NSView? {
        var ancestor = view.superview
        while let current = ancestor, !(current is LoomView) {
            ancestor = current.superview
        }
        return (ancestor ?? view.enclosingScrollView ?? view.superview)?.superview
    }

    private func prepareOverlay(_ window: NSWindow) -> WalletStickerOverlay? {
        guard let presenter = gridView?.coordinateView, presenter.window === window else {
            return nil
        }
        if let overlay, overlay.presenter === presenter, overlay.isAttached {
            return overlay
        }
        overlay?.close()
        overlay = WalletStickerOverlay(presenter: presenter)
        overlay?.event = { [weak self] name, arguments in
            self?.stageEvent(name, arguments)
        }
        return overlay
    }

    private func trashArea(in overlay: WalletStickerOverlay) -> CGRect {
        let host = card?.view.flatMap(WalletCollectablesStage.overlayHost(for:)) ?? gridView?.coordinateView.flatMap(WalletCollectablesStage.overlayHost(for:))
        guard let host, host.window === overlay.view.window else {
            return overlay.view.bounds
        }
        return overlay.view.convert(host.bounds, from: host)
    }

    private func pick(_ id: String, gift: WalletContext.Collectible, origin: Value, fromCard: Bool, scale: CGFloat, windowPoint: NSPoint) -> Bool {
        guard drag == nil, let overlay else {
            return false
        }
        tutorial.picked(id)
        card?.deselect(animated: true)
        drag = Drag(id: id, gift: gift, fromCard: fromCard)
        card?.setInteracting(true)
        Platform.current.cursor.push(.closedHand)
        WalletCollectablesStage.haptic()
        overlay.pick(id, origin: origin, fromCard: fromCard, scale: scale, at: overlay.view.convert(windowPoint, from: nil), area: trashArea(in: overlay))
        showFrame()
        sync()
        return true
    }

    private func move(to windowPoint: NSPoint) {
        guard drag != nil, let overlay else {
            return
        }
        overlay.move(to: overlay.view.convert(windowPoint, from: nil))
    }

    private func cardRect(in overlay: WalletStickerOverlay) -> NSRect? {
        guard let view = card?.view, view.window === overlay.view.window, view.frame.width > 0 else {
            return nil
        }
        if let home = gridView?.coordinateView, let rect = overlay.rect(ofElement: "card", in: home), rect.width > 0 {
            return rect
        }
        return overlay.view.convert(view.bounds, from: view)
    }

    private func tileRect(_ id: String, in overlay: WalletStickerOverlay) -> NSRect? {
        if let home = gridView?.coordinateView, let rect = overlay.rect(ofElement: WalletCollectablesGrid.elementId(id), in: home), rect.width > 0 {
            return rect
        }
        return gridView?.tileFrame(id, in: overlay.view)
    }

    private static func tile(_ cell: NSRect) -> Value {
        return .record(["tile": true, "x": .double(Double(cell.midX)), "y": .double(Double(cell.midY)), "side": .double(Double(cell.width))])
    }

    private func tilePose(_ id: String, in overlay: WalletStickerOverlay) -> Value? {
        return tileRect(id, in: overlay).map(Self.tile)
    }

    private func places(in overlay: WalletStickerOverlay) -> [String: Value] {
        var places: [String: Value] = [:]
        for (id, anchor) in overlay.anchors {
            if anchor == "tile" {
                places[id] = tilePose(id, in: overlay)
            } else if anchor == "card", let sticker = placements.first(where: { $0.gift.address == id }) {
                places[id] = card?.stickerPose(sticker, in: overlay.view)?.value
            }
        }
        return places
    }

    private func release() {
        guard drag != nil, let overlay else { return }
        overlay.release(card: cardRect(in: overlay), width: card?.surfaceSize.width ?? 0, takesStickers: card?.acceptsStickers == true)
    }

    private func endDrag() -> Drag? {
        guard let drag else { return nil }
        self.drag = nil
        Platform.current.cursor.pop()
        return drag
    }

    private func stageEvent(_ name: String, _ arguments: [Value]) {
        let id = arguments.first?.asString ?? ""
        switch name {
        case "tick":
            answerFrame()
        case "trashFeedback":
            WalletCollectablesStage.haptic()
        case "contact":
            WalletCollectablesStage.haptic()
            syncCard()
        case "handoff":
            tutorial.finish()
            sync()
        case "returnAt":
            gridView?.setReturn(id, since: arguments.last?.asDouble)
        case "done":
            gridView?.setReturn(id, since: nil)
            sync()
        case "idle":
            DispatchQueue.main.async { [weak self] in
                guard let self, self.drag == nil, self.overlay?.carriedIds.isEmpty != false else { return }
                self.finishOverlay()
            }
        case "trashed":
            guard endDrag() != nil else { return }
            placements.removeAll { $0.gift.address == id }
            WalletCollectablesStage.haptic()
            commit()
            sync()
        case "placed":
            guard case let .record(fields)? = arguments.first, let drag = endDrag() else { return }
            placed(drag, fields)
        case "returned":
            guard case let .record(fields)? = arguments.first, let drag = endDrag() else { return }
            returned(drag, from: fields["pose"] ?? .null, cause: fields["cause"]?.asString ?? "returned")
        default:
            break
        }
    }

    private func placed(_ drag: Drag, _ fields: LoomRecord) {
        func number(_ name: String) -> CGFloat { CGFloat(fields[name]?.asDouble ?? 0) }
        let pose = fields["pose"] ?? .null
        let outcome = card?.dropOutcome(drag.id, at: CGPoint(x: number("x"), y: number("y")), scale: number("scale"), tossed: fields["tossed"]?.isTruthy == true, fromCard: drag.fromCard) ?? .giveBack
        if case let .place(spot) = outcome {
            place(drag.gift, from: pose, spot: spot, angle: number("angle"), cause: fields["cause"]?.asString ?? "dropped")
            return
        }
        WalletCollectablesStage.haptic()
        if case .snapBack = outcome, let overlay, let original = placements.first(where: { $0.gift.address == drag.id }), let to = card?.stickerPose(original, in: overlay.view) {
            fly(drag.id, cause: "snapBack", from: pose, to: to.value)
            sync()
            return
        }
        returned(drag, from: pose, cause: "returned")
    }

    private func returned(_ drag: Drag, from pose: Value, cause: String) {
        placements.removeAll { $0.gift.address == drag.id }
        returnGift(drag.id, from: pose, cause: cause)
        if drag.fromCard {
            commit()
        }
        sync()
    }

    private func fly(_ id: String, cause: String, from: Value, to: Value?) {
        overlay?.fly(id, cause: cause, from: from, to: to ?? .null)
    }

    private func place(_ gift: WalletContext.Collectible, from: Value, spot: WalletCardSession.StickerSpot, angle: CGFloat, cause: String, style: WalletContext.CardGiftStyle? = nil) {
        guard let card, card.surfaceSize.width > 0 else {
            return
        }
        let size = card.surfaceSize
        let id = gift.address
        let previous = placements.first(where: { $0.gift.address == id })
        guard previous != nil || placements.count < WalletCollectablesStage.limit else {
            returnGift(id, from: from, cause: "returned")
            limitReached?()
            return
        }
        guard let kept = card.styledAfter(styled: styledIds, id: id, change: style != nil ? "gain" : "keep") else {
            return
        }
        let artwork = WalletCollectibleArtworks.shared.current(id)
        let sticker = WalletContext.CardSticker(gift: gift, x: Double(spot.center.x / size.width), y: Double(spot.center.y / size.height), angle: Double(angle), scale: Double(spot.scale), modelFile: artwork.modelFile ?? previous?.modelFile, geometryVersion: 1, style: kept.contains(id) ? style ?? previous?.style : nil, giftStyle: artwork.style ?? previous?.giftStyle, aspectRatio: previous?.aspectRatio, cornerRadius: previous?.cornerRadius)
        placements.removeAll { $0.gift.address == id }
        placements = placements.map { kept.contains($0.gift.address) ? $0 : $0.withStyle(nil) }
        placements.append(sticker)
        fly(id, cause: cause, from: from, to: nil)
        commit()
        sync()
    }

    private func returnGift(_ id: String, from: Value, cause: String) {
        let tile = overlay.flatMap { tilePose(id, in: $0) }
        if tile != nil {
            WalletCollectablesStage.haptic()
        }
        fly(id, cause: cause, from: from, to: tile)
    }

    private func finishOverlay() {
        overlay?.close()
        overlay = nil
        card?.setInteracting(false)
    }

    private func answerFrame() {
        guard let overlay else { return }
        overlay.frame(places: places(in: overlay), card: cardRect(in: overlay), area: trashArea(in: overlay))
    }

    private func showFrame() {
        answerFrame()
        overlay?.view.updateNow()
    }

    private func stylePattern(_ style: WalletContext.CardGiftStyle?) -> CGImage? {
        guard let style else {
            return nil
        }
        let key = walletCardStyleKey(style)
        if let cached = patterns[key] {
            return cached
        }
        for sticker in placements where walletCardStyleKey(sticker.giftStyle) == key {
            if let pattern = WalletCollectibleArtworks.shared.current(sticker.gift.address).pattern {
                patterns[key] = pattern
                return pattern
            }
        }
        return nil
    }

    static func haptic() {
        Platform.current.haptics.perform(.generic, performanceTime: .now)
    }
}

@available(macOS 10.15, *)
final class WalletStickerOverlay {
    private static let document = try? LoomScreenSource.bundled(id: "wallet.sticker-stage", bundle: .module).bundledDocument()
    private static let artPrefix = "walletStickerArt:"
    private static let trashIcon = "Icon_ChatSwipingDelete"
    private let overlay: LoomWindowOverlay
    let presenter: LoomView
    var event: ((String, [Value]) -> Void)?
    var view: LoomView { overlay.view }

    init?(presenter: LoomView) {
        guard let document = Self.document, let overlay = presenter.presentWindowOverlay(document, images: Self.images(), trust: .app) else {
            return nil
        }
        self.overlay = overlay
        self.presenter = presenter
        let view = overlay.view
        view.runtime.environment = presenter.runtime.environment
        view.runtime.refreshEnvironment()
        view.setAccessibilityElement(false)
        view.onEmit = { [weak self] name, arguments in
            self?.event?(name, arguments)
        }
        #if arch(arm64)
        view.runtime.set("wave", .bool(WalletCardAssets.shadersRegistered))
        #else
        view.runtime.set("wave", .bool(false))
        #endif
    }

    private func updateBackingScale() {
        let scale = Double(view.window?.backingScaleFactor ?? 2)
        if view.runtime.value(of: "backingScale")?.asDouble != scale {
            view.runtime.set("backingScale", .double(scale))
        }
    }

    var isAttached: Bool {
        return !overlay.isClosed && view.window != nil && view.window === presenter.window
    }

    func close() {
        overlay.close()
    }

    func rect(ofElement id: String, in source: LoomView) -> CGRect? {
        return overlay.rect(ofElement: id, in: source)
    }

    private static func list(_ rect: CGRect) -> Value {
        .list([rect.minX, rect.minY, rect.width, rect.height].map { .double(Double($0)) })
    }

    private func send(_ name: String, _ arguments: [Value]) {
        _ = view.runtime.handle(name, arguments)
    }

    private var now: Value { .double(CACurrentMediaTime()) }

    func pick(_ id: String, origin: Value, fromCard: Bool, scale: CGFloat, at point: CGPoint, area: CGRect) {
        updateBackingScale()
        send("pick", [now, .string(id), origin, .bool(fromCard), .double(Double(scale)), .double(Double(point.x)), .double(Double(point.y)), Self.list(area)])
    }

    func move(to point: CGPoint) {
        send("move", [now, .double(Double(point.x)), .double(Double(point.y))])
    }

    func pinch(magnification: CGFloat, degrees: CGFloat) {
        send("pinch", [.double(Double(magnification)), .double(Double(degrees))])
    }

    func release(card: CGRect?, width: CGFloat, takesStickers: Bool) {
        send("release", [now, card.map(Self.list) ?? .null, .double(Double(width)), .bool(takesStickers)])
    }

    func fly(_ id: String, cause: String, from: Value, to: Value) {
        send("fly", [.record(["id": .string(id), "cause": .string(cause), "start": now, "from": from, "to": to])])
    }

    func keepOnCard(_ ids: [String]) {
        send("keepOnCard", [.list(ids.map(Value.string))])
    }

    var carried: Value {
        view.runtime.value(of: "carried") ?? .list([])
    }

    var carriedIds: [String] {
        anchors.map { $0.id }
    }

    var anchors: [(id: String, anchor: String)] {
        carried.asList?.compactMap { entry in
            guard case let .record(record) = entry, let id = record["id"]?.asString else { return nil }
            return (id, record["anchor"]?.asString ?? "")
        } ?? []
    }

    private static func images() -> LoomImagePipeline {
        let images = LoomImagePipeline()
        images.register(trashIcon) { _, _, _, deliver in
            deliver(theme.icons[.chatSwiping_delete], true)
            return nil
        }
        images.register(artPrefix) { name, _, _, deliver in
            let parts = name.dropFirst(artPrefix.count).split(separator: ":", maxSplits: 1).map(String.init)
            deliver(parts.count == 2 ? Double(parts[0]).flatMap { WalletCollectibleArtworks.shared.art(parts[1], inset: $0) } : nil, true)
            return nil
        }
        return images
    }

    func frame(at time: CFTimeInterval = CACurrentMediaTime(), places: [String: Value], card: CGRect?, area: CGRect?) {
        updateBackingScale()
        send("frame", [.double(time), .record(LoomRecord(places)), card.map(Self.list) ?? .null, area.map(Self.list) ?? .null])
    }
}
