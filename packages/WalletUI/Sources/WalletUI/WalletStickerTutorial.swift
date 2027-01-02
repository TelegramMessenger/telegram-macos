import Foundation
import TelegramContext
import TelegramRust
import WalletContext
import InputDataUI
import PlatformServices
import LoomApp
import LoomUI

@available(macOS 10.15, *)
final class WalletStickerTutorial {
    private static let tipDocument = try? LoomScreenSource.bundled(id: "wallet.sticker-tip", bundle: .module).bundledDocument()

    private let context: any AccountContextProtocol
    private struct Offer {
        weak var card: WalletCardSession?
        weak var grid: WalletCollectablesGrid?
        let gift: WalletContext.Collectible
        let spot: WalletCardSession.StickerSpot
        let canStart: () -> Bool
    }

    private weak var card: WalletCardSession?
    private weak var grid: WalletCollectablesGrid?
    private var offer: Offer?
    private var sticker: WalletContext.CardSticker?
    private var shown = false
    private var tip: LoomApplicationPage?
    private var tipGeometry: [Value] = []

    private var noticeKey: String {
        return "wallet.cardStickersTutorial.\(context.peerId.toInt64())"
    }

    init(context: any AccountContextProtocol) {
        self.context = context
    }

    func updateVisibility(_ visible: Bool) {
        if !visible, offer == nil { end() }
    }

    var seen: Bool {
        return shown || UserDefaults.settings.bool(forKey: noticeKey)
    }

    func start(card: WalletCardSession, grid: WalletCollectablesGrid, gift: WalletContext.Collectible, spot: WalletCardSession.StickerSpot, canStart: @escaping () -> Bool) {
        guard offer == nil, sticker == nil, let parent = card.view?.window?.contentView, let document = Self.tipDocument,
              let environment = (context as? LoomUIContextProviding)?.loomUI else { return }
        let page = LoomApplicationPage(id: nil, document: document, context: environment.refreshTheme(), initialState: [:], frame: parent.bounds, trust: .app)
        page.platformView.backgroundToken = "clear"
        page.platformView.acceptsFocus = false
        page.platformView.passesThroughUnpainted = true
        page.platformView.autoresizingMask = [.width, .height]
        page.onEvent = { [weak self] event, arguments in self?.handle(event, arguments) }
        page.startSources()
        parent.addSubview(page.platformView)
        tip = page
        offer = Offer(card: card, grid: grid, gift: gift, spot: spot, canStart: canStart)
        page.handle("offer")
    }

    private func begin() {
        guard let offer else { return }
        self.offer = nil
        guard offer.canStart(), let card = offer.card, let grid = offer.grid else {
            end()
            return
        }
        let gift = offer.gift
        shown = true
        UserDefaults.settings.set(true, forKey: noticeKey)
        self.card = card
        self.grid = grid
        let size = card.surfaceSize
        sticker = WalletContext.CardSticker(gift: gift, x: Double(offer.spot.center.x / max(1, size.width)), y: Double(offer.spot.center.y / max(1, size.height)), angle: 0, scale: Double(offer.spot.scale), modelFile: nil, geometryVersion: 1)
        tip?.handle("begin", [.double(PlatformClock.now)])
        guard let art = WalletCollectibleArtworks.shared.current(gift.address).art else { return }
        let image = PlatformImage(art)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let side = 256
            guard let rgba = image.pixels(width: side, height: side)?.premultipliedRGBA,
                  rgba.count == side * side * 4 else { return }
            let input = [UInt8](rgba)
            guard let raw = telegram_sticker_outline_trace(UInt64(side), input, input.count).bytes else { return }
            var reader = TelegramRustReader(raw)
            var points: [[Double]] = []
            points.reserveCapacity(raw.count / 16)
            while reader.offset < raw.count {
                guard let x = reader.f64(), let y = reader.f64() else { return }
                points.append([x, y])
            }
            DispatchQueue.main.async { [points] in
                guard let self, let sticker = self.sticker, sticker.gift.address == gift.address else { return }
                self.card?.setStickerHint(sticker, outline: points)
            }
        }
    }

    func picked(_ id: String) {
        guard sticker?.gift.address == id else { return }
        tipGeometry = []
        tip?.handle("picked")
    }

    func finish() {
        guard sticker != nil else { return }
        tip?.handle("finish")
        end()
    }

    func end() {
        if let sticker {
            grid?.animate("tileWiggle", sticker.gift.address, since: nil)
        }
        card?.setStickerHint(nil, outline: nil)
        if let old = tip {
            old.onEvent = nil
            DispatchQueue.main.async { old.platformView.removeFromSuperview() }
        }
        tip = nil
        tipGeometry = []
        offer = nil
        sticker = nil
    }

    private func handle(_ event: String, _ arguments: [Value]) {
        switch event {
        case "ready":
            begin()
        case "wiggle":
            if let sticker { grid?.animate("tileWiggle", sticker.gift.address, since: arguments.first?.asDouble) }
        case "locate":
            if grid?.visibleIds.isEmpty == false, card?.view?.window != nil { positionTip() } else { end() }
        case "toast":
            if let text = arguments.first?.asString { LoomAppUI.toast(text, for: context.window) }
        default:
            break
        }
    }

    private func positionTip() {
        guard let sticker, let tip, let parent = tip.platformView.superview else { return }
        func box(_ rect: CGRect?) -> Value {
            rect.map { .list([$0.minX, $0.minY, $0.width, $0.height].map { .double(Double($0)) }) } ?? .null
        }
        var cardRect: CGRect?
        if let card, let view = card.view {
            let center = card.stickerCenter(sticker)
            let side = card.stickerSide(sticker)
            cardRect = parent.convert(CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side), from: view)
        }
        let geometry: [Value] = [
            box(cardRect), box(grid?.tileFrame(sticker.gift.address, in: parent)),
            .double(Double(parent.bounds.width)), .double(Double(parent.bounds.height)),
            .bool(parent.isFlipped), .double(Double(parent.window?.backingScaleFactor ?? 2)),
        ]
        guard geometry != tipGeometry else { return }
        tipGeometry = geometry
        tip.handle("target", geometry)
    }
}
