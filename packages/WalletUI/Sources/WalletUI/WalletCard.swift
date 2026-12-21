import Cocoa
import TelegramTheme
import ImageIO
import InputDataUI
import Localization
import LoomCore
import LoomUI
import Metal
import LoomAppKit; import FoundationUtils; import Colors
import InlineStickerLayer
import TelegramCore
import SwiftSignalKit
import TelegramContext
import SceneEffects
import WalletContext

func walletCardFrameTime() -> CFTimeInterval {
    return CACurrentMediaTime()
}

@available(macOS 10.15, *)
enum WalletCardAssets {
    private static let patternPrefix = "walletCardPattern:"
    private static let patternLimit = 4
    private static var patterns: [(name: String, image: CGImage)] = []
    private static var patternCount = 0

    static let shadersRegistered: Bool = {
        guard LoomShaders.isAvailable, let library = try? MTLCreateSystemDefaultDevice()?.makeDefaultLibrary(bundle: .module),
              library.functionNames.contains("walletCardTexture") else { return false }
        LoomShaders.register(bundle: .module)
        return true
    }()

    private static let images: [String: CGImage] = {
        var images: [String: CGImage] = [:]
        for name in ["WalletCardBrush", "WalletCardGlyph"] {
            if let url = Bundle.module.url(forResource: name, withExtension: "png"),
               let source = CGImageSourceCreateWithURL(url as CFURL, nil),
               let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                images[name] = image
            }
        }
        for name in ["Wallet_CardGram", "Wallet_CardInfo"] {
            images[name] = TelegramVectorIcons.named(name)?.precomposed()
        }
        return images
    }()

    static func image(_ name: String) -> CGImage? {
        if name.hasPrefix(patternPrefix) { return patterns.first(where: { $0.name == name })?.image }
        return images[name]
    }

    static func patternName(_ image: CGImage) -> String {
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
    private var frames: [String: CGImage] = [:]
    private var listeners: [String: [Int: (inset: Double, update: (CGImage?, Bool) -> Void)]] = [:]
    private var nextListener = 0

    func handles(_ name: String) -> Bool {
        name.hasPrefix(Self.prefix)
    }

    func loadImage(_ name: String, size _: CGSize, scale _: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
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

    private func image(_ id: String, inset: Double) -> CGImage? {
        frames[id] ?? WalletCollectibleArtworks.shared.art(id, inset: inset)
    }

    func show(_ frame: CGImage?, for id: String) {
        frames[id] = frame
        for listener in listeners[id]?.values ?? [:].values {
            listener.update(image(id, inset: listener.inset), false)
        }
    }
}

@available(macOS 10.15, *)
private final class WalletCardStickerPlayer: LoomHostedLayer {
    static let prefix = "walletCardPlayer:"
    let layer = CALayer()
    private let id: String
    private let images: WalletCardStickerImages
    private let player: InlineStickerItemLayer
    private var outlining = false
    private var pending: CGImage?
    private let inset: CGFloat

    init(id: String, side: CGFloat, inset: CGFloat, file: TelegramMediaFile, account: Account, images: WalletCardStickerImages, card: LoomView?, finished: @escaping () -> Void) {
        self.id = id
        self.images = images
        self.inset = inset
        let box = side * (1 - inset * 2)
        let size = file.dimensions?.size.aspectFitted(NSMakeSize(box, box)) ?? NSMakeSize(box, box)
        player = InlineStickerItemLayer(account: account, file: file, size: size, playPolicy: .onceEnd, ignorePreview: true)
        player.frame = CGRect(origin: .zero, size: size)
        player.opacity = 0
        player.contentDidUpdate = { [weak self] frame in
            self?.outline(frame)
        }
        player.triggerOnState = (.finished, { _ in finished() })
        layer.addSublayer(player)
        player.superview = card
        player.isPlayable = true
    }

    deinit {
        player.contentDidUpdate = nil
        player.triggerOnState = nil
        player.removeFromSuperlayer()
        let images = self.images
        let id = self.id
        DispatchQueue.main.async {
            images.show(nil, for: id)
        }
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {}

    private func outline(_ frame: CGImage) {
        guard !outlining else {
            pending = frame
            return
        }
        outlining = true
        let inset = self.inset
        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            let side = WalletCollectibleArtworks.artSide
            let image = TelegramThemeInk.collectible.bitmap(frame, state: ["side": .int(side), "inset": .double(inset)])
            DispatchQueue.main.async {
                guard let self else { return }
                self.outlining = false
                if let image {
                    self.images.show(image, for: self.id)
                }
                if let next = self.pending {
                    self.pending = nil
                    self.outline(next)
                }
            }
        }
    }
}

#if arch(arm64)
private final class WalletCardView {
    let gramDiamondView = InteractiveDiamondView(frame: NSZeroRect)
}

@available(macOS 10.15, *)
private final class WalletCardMediaControl: LoomNativeSnapshotControl {
    private let host = WalletCardView()
    private weak var card: LoomView?
    private var stopObserving: (() -> Void)?
    private var snapshot: LoomElementSnapshot?
    private var state = LoomRecord()
    private var spins = 0

    init(card: LoomView?, changed: @escaping (Value) -> Void) {
        self.card = card
        diamond.slot.view.setAccessibilityElement(false)
        diamond.onExpansionChanged = { [weak self] _ in
            self?.updateRefraction()
        }
        diamond.onMotionUpdated = { motion in
            changed(.list([motion.map { .double(Double($0.rotation)) } ?? .null, .double(walletCardFrameTime())]))
        }
        stopObserving = card?.observePointer { [weak self] in
            self?.updateTilt()
        }
    }

    deinit {
        stopObserving?()
    }

    var view: NSView { host.gramDiamondView.slot.view }
    var followsAncestorTransforms: Bool { true }
    var drawsOutsideFrame: Bool { true }

    private var diamond: InteractiveDiamondView { host.gramDiamondView }

    private func numbers(_ name: String) -> [CGFloat] {
        state[name]?.asList?.compactMap { $0.asDouble.map { CGFloat($0) } } ?? []
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        guard case let .record(next) = element.style.embedState, next != state else { return }
        state = next
        let card = numbers("card"), frame = numbers("frame")
        guard card.count == 2, frame.count == 4, let width = state["width"]?.asDouble else { return }
        let isShown = state["rendering"]?.isTruthy == true
        diamond.isRenderingEnabled = isShown
        diamond.slot.view.isHidden = !isShown
        diamond.starContainer = CGRect(x: -frame[0], y: -frame[1], width: card[0], height: card[1])
        diamond.update(size: CGSize(width: frame[2], height: frame[3]), diamondWidth: CGFloat(width), isVisible: isShown, lightBackground: false, appearance: .white, expansionStyle: .wallet, tapToSpin: true)
        let isInteractive = state["interactive"]?.isTruthy == true
        if diamond.isInteractionEnabled != isInteractive {
            diamond.isInteractionEnabled = isInteractive
        }
        let tint = numbers("tint")
        diamond.setTint(tint.count == 4 ? NSColor(srgbRed: tint[0], green: tint[1], blue: tint[2], alpha: 1) : nil, amount: tint.count == 4 ? tint[3] : 0)
        let spin = numbers("spin")
        if spin.count == 2, Int(spin[1]) != spins {
            spins = Int(spin[1])
            diamond.spin(Float(spin[0]), decay: Float(state["decay"]?.asDouble ?? 0))
        }
        updateTilt()
    }

    func snapshotChanged(_ snapshot: LoomElementSnapshot?) {
        self.snapshot = snapshot
        if diamond.isExpanded {
            updateRefraction()
        }
    }

    private func updateTilt() {
        guard let leftInset = state["leftInset"]?.asDouble else { return }
        let limit = CGFloat(state["tilt"]?.asDouble ?? 0)
        let pointer = limit > 0 ? card?.pointerState(of: "face") ?? LoomPointerState() : LoomPointerState()
        diamond.updateWalletTilt(pitch: -CGFloat(pointer.y) * limit, roll: CGFloat(pointer.x) * limit + CGFloat(pointer.roll), scale: 1, leftInset: CGFloat(leftInset))
    }

    private func updateRefraction() {
        guard diamond.isExpanded, let snapshot, let image = snapshot.image, let texture = walletDiamondRefractionTexture(image) else {
            diamond.updateRefractionSource(nil)
            return
        }
        let rect = snapshot.rect.offsetBy(dx: -diamond.slot.view.bounds.midX, dy: -diamond.slot.view.bounds.midY)
        diamond.updateRefractionSource(InteractiveDiamondView.RefractionSource(texture: texture, uv: SIMD4(0, 0, 1, 1), rect: rect, preservesColors: true))
    }
}
#endif

@available(macOS 10.15, *)
final class WalletCardSession {
    struct Geometry: Equatable {
        let x: Double
        let y: Double
        let angle: Double
        let scale: Double

        fileprivate init?(_ values: ArraySlice<Value>) {
            let numbers = values.compactMap(\.asDouble)
            guard numbers.count == 4 else { return nil }
            x = numbers[0]
            y = numbers[1]
            angle = numbers[2]
            scale = numbers[3]
        }

        func applied(to sticker: WalletContext.CardSticker) -> WalletContext.CardSticker {
            sticker.updated(x: x, y: y, angle: angle, scale: scale, geometryVersion: 1)
        }
    }

    enum EditOutcome: String {
        case fits
        case moved
        case reverted
    }

    struct StickerSpot {
        let center: CGPoint
        let scale: CGFloat
    }

    enum StickerEvent {
        case pick(String, CGPoint, CGFloat)
        case move(CGPoint)
        case release(CGPoint)
        case pinch(magnification: CGFloat, degrees: CGFloat)
        case grabbed
        case detach(String, CGPoint, Geometry, CGFloat)
        case edited(String, Geometry, EditOutcome)
        case menu(String, Value)
        case editing
    }

    enum StickerMode: String {
        case none = ""
        case play
        case edit
        case receive
    }

    static let documentName = "wallet.card"
    private static let document = try? LoomScreenSource.bundled(id: documentName, bundle: .module).bundledDocument()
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
    private var pattern: (WalletContext.CardSticker) -> CGImage? = { WalletCollectibleArtworks.shared.current($0.gift.address).pattern }
    private var isInteracting = false

    var receive: (() -> Void)?
    var transferInfo: (() -> Void)?
    var stickerEvent: ((StickerEvent) -> Void)?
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
        guard WalletCardAssets.shadersRegistered, let document = Self.document else { return nil }
        var context = LoomUIContext(theme: .light, localize: _NSLocalizedString)
        context.libraries = Self.libraries
        let child = LoomChildDocument(document: document, trust: .app, context: context, images: stickerImages, initialState: ["ready": .bool(false), "diamond": .bool(Self.hasDiamond)], configure: { [weak self] view in
            self?.attach(view)
        })
        child.media = { [weak self] element, changed in
            #if arch(arm64)
            if element.style.image == "wallet.card.diamond" { return WalletCardMediaControl(card: self?.view, changed: changed) }
            #endif
            return nil
        }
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

    private static var hasDiamond: Bool {
        #if arch(arm64)
        return true
        #else
        return false
        #endif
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
        let id = arguments.first?.asString
        func point(_ index: Int) -> CGPoint {
            CGPoint(x: arguments.count > index ? arguments[index].asDouble ?? 0 : 0, y: arguments.count > index + 1 ? arguments[index + 1].asDouble ?? 0 : 0)
        }
        switch name {
        case "receive": if view?.window != nil { receive?() }
        case "info": transferInfo?()
        case "stickerPick": if let id, arguments.count > 3, let scale = arguments[3].asDouble { stickerEvent?(.pick(id, point(1), CGFloat(scale))) }
        case "stickerMove": stickerEvent?(.move(point(0)))
        case "stickerRelease": stickerEvent?(.release(point(0)))
        case "stickerPinch": stickerEvent?(.pinch(magnification: point(0).x, degrees: point(0).y))
        case "stickerGrabbed": stickerEvent?(.grabbed)
        case "stickerDetach": if let id, arguments.count > 7, let scale = arguments[7].asDouble, let geometry = Geometry(arguments[3...6]) { stickerEvent?(.detach(id, point(1), geometry, CGFloat(scale))) }
        case "stickerEdited": if let id, arguments.count > 5, let outcome = EditOutcome(rawValue: arguments[5].asString ?? ""), let geometry = Geometry(arguments[1...4]) { stickerEvent?(.edited(id, geometry, outcome)) }
        case "stickerMenu": if let id, arguments.count > 1 { stickerEvent?(.menu(id, arguments[1])) }
        case "stickerEditing": stickerEvent?(.editing)
        default: break
        }
    }

    private func player(_ element: Element) -> LoomHostedLayer? {
        let name = element.style.image
        guard name.hasPrefix(WalletCardStickerPlayer.prefix), let account, case let .record(state) = element.style.embedState, let run = state["run"], let side = state["side"]?.asDouble, let inset = state["inset"]?.asDouble else { return nil }
        let id = String(name.dropFirst(WalletCardStickerPlayer.prefix.count))
        guard let data = modelFile(id), let file = walletDecodedMediaFile(data) else { return nil }
        return WalletCardStickerPlayer(id: id, side: CGFloat(side), inset: CGFloat(inset), file: file, account: account, images: stickerImages, card: view, finished: { [weak self] in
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

    func update(stickers: [WalletContext.CardSticker], stage: Value = .record([:]), settling: String? = nil, animated: Bool? = nil, canStyle: ((String) -> Bool)? = nil, pattern: ((WalletContext.CardSticker) -> CGImage?)? = nil) {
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
        .list(stickers.map { sticker in
            let id = sticker.gift.address
            let image = sticker.style == nil ? nil : pattern(sticker)
            return .record([
                "id": .string(id),
                "x": .double(sticker.x),
                "y": .double(sticker.y),
                "width": .double(sticker.renderedWidthFraction),
                "aspect": .double(sticker.aspectRatio ?? 1),
                "angle": .double(sticker.angle),
                "hasArt": .bool(WalletCollectableImages.art(id) != nil),
                "playable": .bool(modelFile(id) != nil),
                "style": Self.record(sticker.style),
                "image": .string(image.map(WalletCardAssets.patternName) ?? ""),
                "imageAspect": image.flatMap { $0.height > 0 ? .double(Double($0.width) / Double($0.height)) : nil } ?? .null,
                "canStyle": .bool(canStyle(id)),
                "gift": .bool(sticker.gift.kind == .gift),
            ])
        })
    }

    func setStickerHint(_ sticker: WalletContext.CardSticker?, outline: [CGPoint]?) {
        if let sticker, let outline, outline.count > 2 {
            hint = .record([
                "x": .double(sticker.x),
                "y": .double(sticker.y),
                "width": .double(sticker.renderedWidthFraction),
                "aspect": .double(sticker.aspectRatio ?? 1),
                "angle": .double(sticker.angle),
                "points": .list(outline.map { .list([.double(Double($0.x)), .double(Double($0.y))]) }),
            ])
        } else {
            hint = .null
        }
        send("setStickerHint", [hint])
    }

    private static func record(_ style: WalletContext.CardGiftStyle?) -> Value {
        guard let style else { return .null }
        return .record(["inner": .int(Int(style.innerColor)), "outer": .int(Int(style.outerColor)), "pattern": .int(Int(style.patternColor))])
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

    var window: NSWindow? { view?.window }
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

    func stickerCenter(_ sticker: WalletContext.CardSticker) -> NSPoint {
        let size = surfaceSize
        return NSMakePoint(CGFloat(sticker.x) * size.width, CGFloat(sticker.y) * size.height)
    }

    func stickerSide(_ sticker: WalletContext.CardSticker) -> CGFloat {
        surfaceSize.width * CGFloat(sticker.renderedWidthFraction)
    }

    func windowPoint(_ point: CGPoint) -> NSPoint? {
        guard let view, view.window != nil else { return nil }
        return view.convert(point, to: nil)
    }

    func stickerPose(_ sticker: WalletContext.CardSticker, in target: LoomView) -> WalletStickerPose? {
        guard let view, view.frame.width > 0 else { return nil }
        let local = stickerCenter(sticker)
        let center = target.convert(local, from: view)
        let probe = target.convert(NSMakePoint(local.x + 10, local.y), from: view)
        let k = hypot(probe.x - center.x, probe.y - center.y) / 10
        return WalletStickerPose(center: center, side: stickerSide(sticker) * k, angle: CGFloat(sticker.angle) + atan2(probe.y - center.y, probe.x - center.x))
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

public final class WalletCardMedia {
    public let binding: (id: Int64, name: String, state: Signal<(String?, Value, Int64?, Int64?), NoError>, attach: (LoomCall) -> Void, render: (WalletCard?, Value, Int64?) -> Void)
    private let current = Atomic<String?>(value: nil)
    var address: String? { current.with { $0 } }

    @available(macOS 10.15, *)
    init(card: WalletCardSession, context: any AccountContextProtocol, wallet: WalletContext, id: Int64, name: String) {
        card.stickerMode = .play
        let live = id == context.peerId.toInt64() && WalletConfiguration.with(appConfiguration: context.appConfiguration).isStakingAvailable
        let updates = live ? wallet.staking.beginUpdates() : nil
        let position: Signal<WalletStakingInfo?, NoError> = live ? wallet.staking.info : .single(nil)
        let state = combineLatest(queue: .mainQueue(), wallet.state, position)
        |> map { ($0.walletAddress, walletFiatRates($0), $1?.staked, $1?.monthlyProfit) }
        |> afterDisposed { updates?.dispose() }
        binding = (id, name, state, { call in
            guard let view = call.origin as? LoomView else { return }
            card.receive = { [weak view] in view?.handle("receive") }
            card.install(in: view)
        }, { [current] source, rates, balance in
            _ = current.swap(source?.address)
            card.render(source, balance: balance, name: name, rates: rates, context: context)
        })
    }
}
