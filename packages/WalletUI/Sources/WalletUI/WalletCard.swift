import Foundation
import TelegramTheme
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomTelegramAPI
import LoomUI
import FoundationUtils; import Colors
import InlineStickerLayer
import Postbox
import TelegramCore
import TelegramEngineBackend
import SwiftSignalKit
import TelegramContext
import WalletContext

@available(macOS 10.15, *)
enum WalletCardAssets {
    private static let patternPrefix = "walletCardPattern:"
    private static let patternLimit = 4
    private static var patterns: [(name: String, image: LoomPixelImage)] = []
    private static var patternCount = 0

    private static let images: [String: LoomPixelImage] = {
        var images: [String: LoomPixelImage] = [:]
        for name in ["WalletCardBrush", "WalletCardGlyph"] {
            if let url = Bundle.module.url(forResource: name, withExtension: "png"), let data = try? Data(contentsOf: url) {
                images[name] = LoomImage(data: data)?.cgImage
            }
        }
        for name in ["Wallet_CardGram", "Wallet_CardInfo"] {
            images[name] = TelegramVectorIcons.named(name)?.precomposed()
        }
        return images
    }()

    static func image(_ name: String) -> LoomPixelImage? {
        if name.hasPrefix(patternPrefix) { return patterns.first(where: { $0.name == name })?.image }
        return images[name]
    }

    static func patternName(_ image: LoomPixelImage) -> String {
        if let known = patterns.first(where: { $0.image === image }) { return known.name }
        patternCount += 1
        let name = patternPrefix + String(patternCount)
        patterns.append((name, image))
        if patterns.count > patternLimit { patterns.removeFirst() }
        return name
    }

    static func install(in theme: inout LoomTheme) {
        let fallback = theme.images
        theme.images = { image($0) ?? fallback?($0) }
    }
}

@available(macOS 10.15, *)
private final class WalletCardStickerImages: LoomImageSource {
    static let prefix = "walletCardStickerArt:"
    private var frames: [String: LoomPixelImage] = [:]
    private var listeners: [String: [Int: (inset: Double, update: (LoomPixelImage?, Bool) -> Void)]] = [:]
    private var nextListener = 0

    func handles(_ name: String) -> Bool {
        name.hasPrefix(Self.prefix)
    }

    func loadImage(_ name: String, size _: CGSize, scale _: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        let parts = name.dropFirst(Self.prefix.count).split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, let inset = Double(parts[0]) else {
            update(nil, true)
            return nil
        }
        let id = parts[1]
        let key = nextListener
        nextListener += 1
        listeners[id, default: [:]][key] = (inset, update)
        update(image(id, inset: inset), false)
        return LoomImageRequest(cancel: { [weak self] in
            self?.listeners[id]?[key] = nil
        })
    }

    func imageSize(_: String, scale _: CGFloat) -> CGSize? {
        nil
    }

    private func image(_ id: String, inset: Double) -> LoomPixelImage? {
        frames[id] ?? WalletCollectibleArtworks.shared.art(id, inset: inset)
    }

    func show(_ frame: LoomPixelImage?, for id: String) {
        frames[id] = frame
        for listener in listeners[id]?.values ?? [:].values {
            listener.update(image(id, inset: listener.inset), false)
        }
    }
}

@available(macOS 10.15, *)
private final class WalletCardStickerPlayer: WalletCollectibleModelHost {
    static let prefix = "walletCardPlayer:"
    private let id: String
    private let images: WalletCardStickerImages
    private let inset: Double
    private var outlining = false
    private var pending: LoomPixelImage?

    init(id: String, inset: Double, file: TelegramMediaFile, account: Account, images: WalletCardStickerImages, finished: @escaping () -> Void) {
        (self.id, self.images, self.inset) = (id, images, inset)
        super.init(account: account)
        draws = false
        self.finished = finished
        set(file)
    }

    deinit {
        DispatchQueue.main.async { [images, id] in images.show(nil, for: id) }
    }

    override func shown(_ frame: LoomPixelImage) {
        guard !outlining else {
            pending = frame
            return
        }
        outlining = true
        let inset = self.inset
        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            let image = TelegramThemeInk.collectible.bitmap(frame, state: ["side": .int(WalletCollectibleArtworks.artSide), "inset": .double(inset)])
            DispatchQueue.main.async {
                guard let self else { return }
                self.outlining = false
                if let image { self.images.show(image, for: self.id) }
                if let next = self.pending {
                    self.pending = nil
                    self.shown(next)
                }
            }
        }
    }

    override func fitted(_ size: CGSize, _ file: TelegramMediaFile) -> CGSize {
        let box = CGSize(width: size.width * (1 - inset * 2), height: size.width * (1 - inset * 2))
        return file.dimensions?.size.aspectFitted(box) ?? box
    }
}

@available(macOS 10.15, *)
final class WalletCardSession {
    struct StickerSpot {
        let center: CGPoint
        let scale: CGFloat
    }

    private struct Sticker: LoomEncodableRecord {
        struct Style: Encodable { let inner, outer, pattern: Int32 }
        let id: String
        let x, y, width, aspect, angle: Double
        var style: Style?
        var image = ""
        var imageAspect: Double?
        var hasArt = false, playable = false, canStyle = false, gift = false
        var points: [[Double]]?

        init(_ sticker: WalletContext.CardSticker) {
            (id, x, y, width, aspect, angle) = (sticker.gift.address, sticker.x, sticker.y, sticker.renderedWidthFraction, sticker.aspectRatio ?? 1, sticker.angle)
        }
    }

    enum StickerMode: String {
        case none = ""
        case play
        case edit
        case receive
    }

    static let documentName = "wallet.card"
    private static let libraries = LoomLibraries.standard

    private(set) weak var view: LoomView?
    private let account: Account?
    private let stickerImages = WalletCardStickerImages()
    private var details: (handler: String, arguments: [Value])?
    private var stickers: [WalletContext.CardSticker] = []
    private var artwork: [String: Disposable] = [:]

    deinit { for item in artwork.values { item.dispose() } }
    func render(_ source: WalletCard?, balance: Int64?, name: String, rates: Value, context: any AccountContextProtocol) {
        show(balance: balance, fiatRates: rates, name: name, address: source?.address ?? "", peerCard: true)
        let items = source?.placements ?? []
        let ids = Set(items.map(\.gift.address))
        for id in artwork.keys where !ids.contains(id) { artwork.removeValue(forKey: id)?.dispose() }
        update(stickers: items, animated: false)
        for item in items where artwork[item.gift.address] == nil {
            artwork[item.gift.address] = WalletCollectibleArtworks.shared.artwork(item.gift, context: context, modelFile: item.modelFile).start(next: { [weak self] _ in
                if let self { self.update(stickers: self.stickers, animated: false) }
            })
        }
    }
    private var stage: Value = .record([:])
    private var canStyle: (String) -> Bool = { _ in false }
    private var hint: Value = .null
    private var colours = false
    private var pattern: (WalletContext.CardSticker) -> LoomPixelImage? = { WalletCollectibleArtworks.shared.current($0.gift.address).pattern }
    private var isInteracting = false

    var receive: (() -> Void)?
    var transferInfo: (() -> Void)?
    var stickerEvent: ((String, [Value]) -> Void)?
    var attached: (() -> Void)?

    init(account: Account? = nil) {
        self.account = account
    }

    var stickerMode = StickerMode.none {
        didSet {
            if oldValue != stickerMode { send("setStickerMode", [.string(stickerMode.rawValue)]) }
        }
    }

    func childDocument() -> LoomChildDocument? {
        guard LoomShaders.isAvailable, let document = try? LoomScreenSource.bundled(id: Self.documentName, bundle: .module).bundledDocument() else { return nil }
        var context = LoomUIContext(theme: .light, localize: _NSLocalizedString)
        context.libraries = Self.libraries
        let child = LoomChildDocument(document: document, trust: .app, context: context, images: stickerImages, initialState: ["ready": .bool(false), "diamond": .bool(walletDrawsDiamond)], configure: { [weak self] view in
            self?.attach(view)
        })
        child.layers = { [weak self] element in
            self?.player(element)
        }
        child.followsAncestorOpacity = true
        child.followsAncestorMotion = true
        child.followsAncestorTransforms = true
        child.drawsOutsideFrame = true
        return child
    }

    func install(in parent: LoomView) {
        guard parent.childDocuments[Self.documentName] == nil, let child = childDocument() else { return }
        parent.childDocuments[Self.documentName] = child
    }

    private func attach(_ view: LoomView) {
        self.view = view
        view.backgroundToken = "clear"
        view.acceptsFocus = false
        view.passesThroughUnpainted = true
        view.setAccessibilityElement(false)
        view.onEmit = { [weak self] name, arguments in
            self?.handle(name, arguments)
        }
        view.onWindowChange = { [weak self, weak view] change in
            guard let self, let view, self.view === view else { return }
            self.updateScale()
            if case .attachment = change, view.window != nil { self.attached?() }
        }
        view.runtime.set("stickerBase", .double(WalletContext.CardSticker.widthFraction))
        view.runtime.set("stickerLimits", .list([.double(WalletContext.CardSticker.minimumScale), .double(WalletContext.CardSticker.maximumScale)]))
        view.runtime.set("interacting", .bool(isInteracting))
        updateScale()
        if let details { view.runtime.handle(details.handler, details.arguments) }
        view.runtime.handle("setStickerMode", [.string(stickerMode.rawValue)])
        view.runtime.set("stage", stage)
        view.runtime.handle("setStickers", [stickerRecords(), .null, colours ? .bool(false) : .null])
        view.runtime.handle("setStickerHint", [hint])
        view.updateNow()
    }

    private func updateScale() {
        guard let view else { return }
        view.runtime.set("scale", .double(Double(view.window?.backingScaleFactor ?? System.backingScale)))
        view.updateNow()
    }

    private func send(_ handler: String, _ arguments: [Value] = []) {
        guard let view else { return }
        view.runtime.handle(handler, arguments)
        if view.runtime.hasPendingChanges { view.updateNow() }
    }

    private func handle(_ name: String, _ arguments: [Value]) {
        switch name {
        case "receive": if view?.window != nil { receive?() }
        case "info": transferInfo?()
        default: stickerEvent?(name, arguments)
        }
    }

    private func player(_ element: Element) -> LoomHostedLayer? {
        let name = element.style.image
        guard name.hasPrefix(WalletCardStickerPlayer.prefix), let account, case let .record(state) = element.style.embedState, let run = state["run"], let inset = state["inset"]?.asDouble else { return nil }
        let id = String(name.dropFirst(WalletCardStickerPlayer.prefix.count))
        guard let data = modelFile(id), let file = walletDecodedMediaFile(data) else { return nil }
        return WalletCardStickerPlayer(id: id, inset: inset, file: file, account: account, images: stickerImages, finished: { [weak self] in
            self?.send("stickerPlayed", [run])
        })
    }

    private func modelFile(_ id: String) -> Data? {
        stickers.first(where: { $0.gift.address == id })?.modelFile ?? WalletCollectibleArtworks.shared.current(id).modelFile
    }

    func show(balance: Int64?, fiatRates: Value, name: String, address: String, peerCard: Bool = false) {
        show("wallet", [
            balance.map { .string(String($0)) } ?? .null, fiatRates,
            .string(walletDecimalSeparator), .string(walletGroupingSeparator), .string(name), .string(address), .bool(peerCard),
        ])
    }

    func show(transfer: LoomRecord) {
        guard let amount = transfer["amount"], amount.asString != nil else { return }
        show("details", [
            amount, transfer["decimal"] ?? ".", .bool(transfer["fraction"]?.isTruthy == true), .bool(transfer["textual"]?.isTruthy == true), .bool(true),
            transfer["fiat"] ?? .null, .string(""), .string(""), .string(transfer["recipient"]?.text ?? ""),
        ])
    }

    private func show(_ handler: String, _ arguments: [Value]) {
        guard details?.handler != handler || details?.arguments != arguments else { return }
        details = (handler, arguments)
        send(handler, arguments)
    }

    func update(stickers: [WalletContext.CardSticker], stage: Value = .record([:]), settling: String? = nil, animated: Bool? = nil, canStyle: ((String) -> Bool)? = nil, pattern: ((WalletContext.CardSticker) -> LoomPixelImage?)? = nil) {
        self.stickers = stickers
        self.stage = stage
        if let canStyle { self.canStyle = canStyle }
        view?.runtime.set("stage", stage)
        colours = colours || animated != nil
        if let pattern { self.pattern = pattern }
        send("setStickers", [stickerRecords(), settling.map(Value.string) ?? .null, animated.map { .bool($0 && view?.window != nil) } ?? .null])
    }

    func clearStyle() {
        send("pickStyle", [.list([]), .bool(false)])
    }

    private func stickerRecords() -> Value {
        stickers.map { sticker in
            let artwork = WalletCollectibleArtworks.shared.current(sticker.gift.address)
            var facts = Sticker(sticker)
            facts.hasArt = artwork.art != nil
            facts.playable = (sticker.modelFile ?? artwork.modelFile) != nil
            facts.canStyle = canStyle(facts.id)
            facts.gift = sticker.gift.kind == .gift
            if let style = sticker.style {
                facts.style = .init(inner: style.innerColor, outer: style.outerColor, pattern: style.patternColor)
                if let image = pattern(sticker) { (facts.image, facts.imageAspect) = (WalletCardAssets.patternName(image), Double(image.width) / Double(max(1, image.height))) }
            }
            return facts
        }.loomValue
    }

    func setStickerHint(_ sticker: WalletContext.CardSticker?, outline: [CGPoint]?) {
        var facts = sticker.map(Sticker.init)
        facts?.points = outline?.map { [$0.x, $0.y] }
        hint = facts.flatMap { $0.points?.count ?? 0 > 2 ? $0 : nil }.loomValue
        send("setStickerHint", [hint])
    }

    var selectedSticker: String? { view?.runtime.value(of: "selectedSticker")?.asString }
    var isEditing: Bool { view?.runtime.value(of: "editing")?.isTruthy == true }

    func setInteracting(_ interacting: Bool) {
        guard isInteracting != interacting else { return }
        isInteracting = interacting
        view?.runtime.set("interacting", .bool(interacting))
        view?.updateNow()
    }

    func deselect(animated: Bool) {
        send("deselect", [.bool(animated)])
    }

    func cancelEdit() {
        send("cancelEdit")
    }

    var surfaceSize: CGSize { view?.frame.size ?? .zero }

    var acceptsStickers: Bool {
        guard let view, view.window != nil, view.frame.width > 0 else { return false }
        return view.runtime.value(of: "takesStickers")?.isTruthy == true
    }

    func spreadSticker(excluding id: String, aim: CGPoint?, scale: CGFloat) -> StickerSpot? {
        guard let view, view.frame.width > 0 else { return nil }
        send("spreadSticker", [.string(id), aim.map { .list([.double(Double($0.x)), .double(Double($0.y))]) } ?? .null, .double(Double(scale)), .int(Int.random(in: 0 ..< 1 << 40))])
        guard case let .list(spot)? = view.runtime.value(of: "stickerSpot"), spot.count == 3, let x = spot[0].asDouble, let y = spot[1].asDouble, let s = spot[2].asDouble else { return nil }
        return StickerSpot(center: CGPoint(x: x, y: y), scale: CGFloat(s))
    }

    enum DropOutcome {
        case place(StickerSpot)
        case snapBack
        case giveBack
    }

    func dropOutcome(_ id: String, at point: CGPoint, scale: CGFloat, tossed: Bool, fromCard: Bool) -> DropOutcome {
        guard let view else { return .giveBack }
        send("dropSticker", [.string(id), .double(Double(point.x)), .double(Double(point.y)), .double(Double(scale)), .bool(tossed), .bool(fromCard), .int(Int.random(in: 0 ..< 1 << 40))])
        guard case let .record(outcome)? = view.runtime.value(of: "stickerDrop") else { return .giveBack }
        switch outcome["kind"]?.asString {
        case "place":
            guard let spot = outcome["spot"]?.asList?.compactMap(\.asDouble), spot.count == 3 else { return .giveBack }
            return .place(StickerSpot(center: CGPoint(x: spot[0], y: spot[1]), scale: CGFloat(spot[2])))
        case "snapBack":
            return .snapBack
        default:
            return .giveBack
        }
    }

    func styledAfter(styled: [String], id: String, change: String) -> Set<String>? {
        guard let view else { return nil }
        send("restyleStickers", [.list(styled.map(Value.string)), .string(id), .string(change)])
        guard let kept = view.runtime.value(of: "stickerStyled")?.asList else { return nil }
        return Set(kept.compactMap(\.asString))
    }

    func stickerCenter(_ sticker: WalletContext.CardSticker) -> CGPoint {
        CGPoint(x: sticker.x * surfaceSize.width, y: sticker.y * surfaceSize.height)
    }

    func stickerSide(_ sticker: WalletContext.CardSticker) -> CGFloat {
        surfaceSize.width * CGFloat(sticker.renderedWidthFraction)
    }

    func windowPoint(_ point: CGPoint) -> CGPoint? {
        guard let view, view.window != nil else { return nil }
        return view.convert(point, to: nil)
    }

    func stickerPose(_ sticker: WalletContext.CardSticker, in target: LoomView) -> WalletStickerPose? {
        guard let view, view.frame.width > 0 else { return nil }
        let local = stickerCenter(sticker)
        let center = target.convert(local, from: view)
        let probe = target.convert(CGPoint(x: local.x + 10, y: local.y), from: view)
        let k = hypot(probe.x - center.x, probe.y - center.y) / 10
        return WalletStickerPose(x: center.x, y: center.y, side: stickerSide(sticker) * k, angle: sticker.angle + atan2(probe.y - center.y, probe.x - center.x))
    }
}

@available(macOS 10.15, *)
private extension WalletCard {
    var placements: [WalletContext.CardSticker] {
        stickers.compactMap { WalletContext.CardSticker(serverSticker: $0, backgroundNftAddress: backgroundNft?.address) }
    }
}

@available(macOS 10.15, *)
public func preloadWalletPeerCard(context: any AccountContextProtocol, card: WalletCard) {
    var addresses = Set<String>()
    for sticker in card.stickers.prefix(10) {
        guard let item = WalletContext.CardSticker(serverSticker: sticker, backgroundNftAddress: card.backgroundNft?.address), addresses.insert(item.gift.address).inserted else { continue }
        WalletCollectibleArtworks.shared.preload(item.gift, context: context, modelFile: item.modelFile)
    }
}

@available(macOS 10.15, *)
final class WalletCardMedia {
    private let card: WalletCardSession, context: any AccountContextProtocol, wallet: WalletContext, id: PeerId, name: String
    private let current = Atomic<String?>(value: nil)
    var address: String? { current.with { $0 } }

    init(card: WalletCardSession, context: any AccountContextProtocol, wallet: WalletContext, peer: Peer) {
        (self.card, self.context, self.wallet, id, name) = (card, context, wallet, peer.id, peer.displayTitle)
        card.stickerMode = .play
    }

    func observe(_ call: LoomCall, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        if let view = call.origin as? LoomView {
            card.receive = { [weak view] in view?.handle("receive") }
            card.install(in: view)
        }
        let data = context.engine.data, own = id == context.peerId
        let updates = own ? wallet.staking.beginUpdates() : nil
        let available = data.subscribe(EngineItem.Configuration.App())
        |> map { WalletConfiguration.with(appConfiguration: $0).isStakingAvailable } |> distinctUntilChanged
        let position: Signal<WalletStakingInfo?, NoError> = own ? (combineLatest(wallet.staking.info, available) |> map { $1 ? $0 : nil }) : .single(nil)
        let cards = data.subscribe(EngineItem.Peer.CachedData(id: id)) |> map { ($0 as? CachedUserData)?.walletCard } |> distinctUntilChanged
        let updated = combineLatest(queue: .mainQueue(), cards, wallet.state, position) |> afterDisposed { updates?.dispose() }
        return updated.start(next: { [self] source, wallet, position in
            let staked = position?.staked ?? source?.stakedBalance, balance = source?.totalBalance(staked: staked)
            _ = current.swap(source?.address)
            card.render(source, balance: balance, name: name, rates: walletFiatRates(wallet), context: context)
            emit(LoomAppDataUpdate(["peerId": .integer(id.toInt64()), "accountPeerId": .integer(context.peerId.toInt64()), "name": .string(name),
                "walletAddress": .optionalString(wallet.walletAddress), "balance": .optionalInt(balance), "staked": .optionalInt(staked),
                "reward": .optionalInt(position?.monthlyProfit ?? source?.monthlyProfit), "address": .optionalString(source?.address)]))
        }).dispose
    }
}
