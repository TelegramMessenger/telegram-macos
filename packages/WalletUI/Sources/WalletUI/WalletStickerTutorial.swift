import Foundation
import Vision
import TelegramContext
import WalletContext
import InputDataUI
import LoomAppKit
import LoomCore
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
    private var carrying = false
    private var visible = false
    private var shown = false
    private var tip: LoomView?
    private var tipGeometry: [Value] = []

    private var noticeKey: String {
        return "wallet.cardStickersTutorial.\(context.peerId.toInt64())"
    }

    init(context: any AccountContextProtocol) {
        self.context = context
    }

    func updateVisibility(_ visible: Bool) {
        self.visible = visible
        if !visible, offer == nil { end() }
    }

    var seen: Bool {
        return shown || UserDefaults.standard.bool(forKey: noticeKey)
    }

    func start(card: WalletCardSession, grid: WalletCollectablesGrid, gift: WalletContext.Collectible, spot: WalletCardSession.StickerSpot, canStart: @escaping () -> Bool) {
        guard offer == nil, sticker == nil, let view = makeTip(for: card) else { return }
        offer = Offer(card: card, grid: grid, gift: gift, spot: spot, canStart: canStart)
        view.handle("offer")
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
        UserDefaults.standard.set(true, forKey: noticeKey)
        self.card = card
        self.grid = grid
        let size = card.surfaceSize
        sticker = WalletContext.CardSticker(gift: gift, x: Double(offer.spot.center.x / max(1, size.width)), y: Double(offer.spot.center.y / max(1, size.height)), angle: 0, scale: Double(offer.spot.scale), modelFile: nil, geometryVersion: 1)
        tip?.handle("begin", [.double(ProcessInfo.processInfo.systemUptime)])
        if let image = WalletCollectibleArtworks.shared.current(gift.address).art {
            walletStickerOutline(image) { [weak self] path in
                guard let self, let sticker = self.sticker, sticker.gift.address == gift.address, let path else { return }
                self.card?.setStickerHint(sticker, outline: path)
            }
        }
    }

    func picked(_ id: String) {
        guard sticker?.gift.address == id else { return }
        carrying = true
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
            old.onEmit = nil
            DispatchQueue.main.async { old.removeFromSuperview() }
        }
        tip = nil
        tipGeometry = []
        offer = nil
        sticker = nil
        carrying = false
    }

    private func makeTip(for card: WalletCardSession) -> LoomView? {
        guard let parent = card.view?.window?.contentView, let document = Self.tipDocument,
              let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let view = LoomView(document: document, context: environment.refreshTheme(), frame: parent.bounds, trust: .app, rendersInitially: false)
        view.backgroundToken = "clear"
        view.acceptsFocus = false
        view.passesThroughUnpainted = true
        view.autoresizingMask = [.width, .height]
        view.onEmit = { [weak self] event, arguments in
            self?.handle(event, arguments)
        }
        parent.addSubview(view)
        tip = view
        tipGeometry = []
        return view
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
        guard let sticker, let tip, let parent = tip.superview else { return }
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
            .bool(carrying), box(cardRect), box(grid?.tileFrame(sticker.gift.address, in: parent)),
            .double(Double(parent.bounds.width)), .double(Double(parent.bounds.height)),
            .bool(parent.isFlipped), .double(Double(parent.window?.backingScaleFactor ?? 2)),
        ]
        guard geometry != tipGeometry else { return }
        tipGeometry = geometry
        tip.handle("target", geometry)
    }
}

private func walletStickerOutline(_ image: CGImage, completion: @escaping ([CGPoint]?) -> Void) {
    guard #available(macOS 11.0, *) else {
        completion((0 ..< 48).map { index in
            let angle = CGFloat(index) / 48 * 2 * .pi
            return CGPoint(x: 0.5 + 0.42 * cos(angle), y: 0.5 + 0.42 * sin(angle))
        })
        return
    }
    DispatchQueue.global(qos: .userInitiated).async {
        let side = 256
        var path: [CGPoint]?
        if let alpha = PlatformImage(image).pixels(width: side, height: side)?.premultipliedRGBA.enumerated().filter({ $0.offset % 4 == 3 }).map(\.element),
           let silhouette = PlatformImage(width: side, height: side, pixels: PlatformPixels(premultipliedRGBA: Data(alpha.flatMap { [$0, $0, $0, 255] })))?.cgImage {
            let request = VNDetectContoursRequest()
            request.detectsDarkOnLight = false
            request.maximumImageDimension = side
            try? VNImageRequestHandler(cgImage: silhouette, options: [:]).perform([request])
            if let outer = request.results?.first?.topLevelContours.max(by: { lhs, rhs in
                let a = lhs.normalizedPath.boundingBox
                let b = rhs.normalizedPath.boundingBox
                return a.width * a.height < b.width * b.height
            }) {
                let smooth = (try? outer.polygonApproximation(epsilon: 0.003)) ?? outer
                path = smooth.normalizedPoints.map { CGPoint(x: CGFloat($0.x), y: 1 - CGFloat($0.y)) }
            }
        }
        DispatchQueue.main.async { completion(path) }
    }
}
