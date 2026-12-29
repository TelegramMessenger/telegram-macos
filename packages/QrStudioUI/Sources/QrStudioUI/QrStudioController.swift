import AppAnalytics
import ColorPalette
import InlineStickerLayer
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import LottiePlayer
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import Foundation
import PlatformServices; import Colors; import FoundationUtils
import ThemeSettings
import LoomTelegramAPI
import TelegramEngineBackend
import UniqueGiftBackground
import FeatureNavigation

public func showQrStudio(context: any AccountContextProtocol, peerId: EnginePeer.Id, morphSource: (() -> LoomHost?)? = nil, analyticsContext: AnalyticsContext? = nil) {
    let window = context.hostWindow
    guard !QrCard.isPresented(in: window) else { return }
    let restricted = (analyticsContext ?? Analytics.shared.unresolvedContext()).restricting(peerId: peerId)
    let presentation = restricted.beginPresentation()
    _ = (LoomShareArtwork.target(context.engine, peerId, context.privacy) |> deliverOnMainQueue).start(next: { target in
        defer { withExtendedLifetime(presentation) {} }
        guard let (peer, temporary, editable) = target, !QrCard.isPresented(in: window),
              let controller = LoomScreens.modal("qr.studio", context: context, state: ["contactOnly": .bool(temporary)], native: ["card": QrCard.Session(context: context, peer: peer, temporary: temporary, editable: editable, analyticsContext: restricted), "analyticsContext": restricted]) else { return }
        controller.modalLoad()
        controller.analyticsContext = restricted
        let onDeinit = controller.onDeinit
        controller.onDeinit = { onDeinit?(); presentation.end() }
        _ = LoomModalMorphContext.withSource(morphSource ?? LoomModalMorphContext.current) { LoomScreens.present(controller, for: window) }
    })
}

private func qrStudioRGB(_ value: Int32) -> UInt32 { UInt32(bitPattern: value) & 0xffffff }

private func qrStudioGift(_ gift: StarGift.UniqueGift, reference: StarGiftReference?) -> QrStudioGift? {
    var model: TelegramMediaFile?
    var pattern: TelegramMediaFile?
    var colors: (QrStudioColor, QrStudioColor, QrStudioColor, QrStudioColor)?
    for attribute in gift.attributes {
        switch attribute {
        case let .model(_, file, _, _): model = file
        case let .pattern(_, file, _): pattern = file
        case let .backdrop(_, _, inner, outer, pat, text, _):
            colors = (QrStudioColor(rgb: qrStudioRGB(inner)), QrStudioColor(rgb: qrStudioRGB(outer)), QrStudioColor(rgb: qrStudioRGB(pat)), QrStudioColor(rgb: qrStudioRGB(text)))
        default: break
        }
    }
    guard let model, let pattern, let colors else { return nil }
    return QrStudioGift(id: gift.id, gift: gift, reference: reference, model: model, pattern: pattern, inner: colors.0, outer: colors.1, patternColor: colors.2, text: colors.3)
}

public struct QrStudioEmojiPicker {
    public let controller: LoomScreenHost
    public let setSelected: (_ fileIds: [Int64: Int], _ unicode: [String: Int]) -> Void

    public init(controller: LoomScreenHost, setSelected: @escaping (_ fileIds: [Int64: Int], _ unicode: [String: Int]) -> Void) {
        self.controller = controller
        self.setSelected = setSelected
    }
}

public extension AppAction {
    static var qrStudioMakeEmojiPicker: AppAction<(TelegramPresentationTheme, (String) -> Bool, (TelegramMediaFile?, String?) -> Void), QrStudioEmojiPicker?> { .init("qrStudio.makeEmojiPicker") }
}

private final class QrStudioEmojiPickerSlot {
    enum Appearance { case initial, appeared, disappeared }

    let picker: QrStudioEmojiPicker
    var appearance: Appearance = .initial
    var isReady = false
    var applied: QrStudioEmojiSelection?
    weak var control: LoomNativeControl?
    let readyDisposable = MetaDisposable()

    init(picker: QrStudioEmojiPicker) { self.picker = picker }
    deinit { self.readyDisposable.dispose() }
}

public enum QrCard {
    static func isPresented(in window: PlatformWindow) -> Bool {
        LoomModals.controllers(in: window).contains { ($0 as? LoomScreenModal)?.screen.screenId == "qr.studio" }
    }

    public final class Session: LoomScreenLibrary, LoomPageBackend {
        private enum TaskKey { case export, appearance }
        private struct SharePreferences: Codable {
            let kind: Int32, colorId: Int32?, emojiUnicode: [String], emojiFileIds: [Int64], giftId: Int64?
            let codeRemoveFee: Bool?, codeExpires: Bool?, themeId: String?, backdropId: Int32?
            let gift: StarGift.UniqueGift?, giftReference: StarGiftReference?

            var record: Value {
                let symbols = zip(emojiUnicode, emojiFileIds).prefix(6).compactMap { text, id -> Value? in
                    if !text.isEmpty { return LoomShareStyle.Symbol.text(text).value }
                    return id == 0 ? nil : LoomShareStyle.Symbol.custom(id).value
                }
                return ["kind": .string(kind == 1 ? "emoji" : kind == 2 && giftId != nil ? "gift" : "color"),
                        "colorId": colorId.map { .int(Int($0)) } ?? .null, "backdropId": backdropId.map { .int(Int($0)) } ?? .null,
                        "emoji": .list(symbols), "giftId": giftId.map { .string(String($0)) } ?? .null,
                        "removeFee": .bool(codeRemoveFee == true), "expires": .bool(codeExpires == true)]
            }
        }

        private var link = ""
        private var hasExemption = false

        let context: any AccountContextProtocol
        let peer: EnginePeer
        let temporary: Bool
        let analyticsContext: AnalyticsContext

        var modalSize = CGSize(width: 400, height: 740)
        let stage = QrStudioBackgroundStage()
        let codeView = QrStudioCodeView()
        let pillEffects = QrStudioPillEffects()
        let hostText = LoomHostText(limit: 8, keepsTextForRegistration: true)
        private var emojiPickers: [Bool: QrStudioEmojiPickerSlot] = [:]
        private let availableEmoji = Atomic<QrStudioEmojiNames?>(value: nil)
        private weak var screen: LoomScreenController?

        private var look = QrStudioLook()
        private var codeState = QrStudioCodeState()
        private var paidPrice: Int64?

        private var didApplyCodeSettings = false

        private lazy var placeholderContactLink: String = {
            let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
            return "https://t.me/contact/" + String((0 ..< 32).map { _ in alphabet.randomElement()! })
        }()

        private let pan = QrStudioPan()
        private let drift = QrStudioDrift()
        private var tilt = QrStudioTilt()
        private var drag = QrStudioDrag()
        private var displayLink: LoomFrameLink?
        private var displayLinkIsFullRate = false
        private var isVisible = false
        private var tiltMonitor: PlatformObservation?

        private var isLookLoaded = false
        private var customEmojiFiles: [Int64: TelegramMediaFile] = [:]
        private var unicodeEmojiFiles: [String: TelegramMediaFile] = [:]
        private var shareInventory: ProfileGiftsContext?
        private var inventoryGifts: [Int64: Gift] = [:]
        private var localGift: Gift?, remoteGift: Gift?
        private var shareStyleKey: String?
        private var stagedStyle: LoomShareStyle?
        private var syncedShareTheme: Value = .null
        private let shareSaveTask = MetaDisposable()
        private var areGiftsLoaded = false
        private var isEmojiPlaceholder = false
        private var isRevealed = false
        private var panelIsDark: Bool = theme.colors.isDark
        private var cardState: QrStudioCardState?
        private var cardBounce = 0
        private var lastBounceToken: String?
        private var usernameSlot = 0
        private var spanCache: [String: (identity: AnyHashable, spans: Value)] = [:]

        private let statePromise = ValuePromise<Value>(ignoreRepeated: true)
        private let pillPromise = ValuePromise<Value>(ignoreRepeated: true)
        private var sendEvent: ((String, [Value]) -> Void)?
        private var pendingToast: String?
        private var tasks: [TaskKey: Disposable] = [:]

        private func setTask(_ key: TaskKey, _ disposable: Disposable?) {
            self.tasks.removeValue(forKey: key)?.dispose()
            if let disposable { self.tasks[key] = disposable }
        }

        init(context: any AccountContextProtocol, peer: EnginePeer, temporary: Bool, editable: Bool, analyticsContext: AnalyticsContext) {
            self.context = context
            self.peer = peer
            self.temporary = temporary
            self.canEdit = editable
            self.analyticsContext = analyticsContext

            self.codeView.playsLogoDip = { [weak self] layers in
                guard let loom = self?.screen?.loomView, loom.handle("logoDip") else { return }
                for layer in layers { loom.mirrorKeyframes(of: "code.logo-dip", onto: layer) }
            }
            self.stage.makeContent = { [weak self] backdrop in
                guard let self else { return QrStudioMeshBackgroundView(palette: .fallback) }
                switch backdrop {
                case let .color(palette): return QrStudioMeshBackgroundView(palette: palette)
                case let .emoji(items, palette): return QrStudioEmojiPatternView(context: self.context, files: items.map(\.file), palette: palette)
                case let .gift(gift): return QrStudioGiftPatternView(context: self.context, gift: gift)
                case let .theme(theme): return QrStudioThemeBackgroundView(context: self.context, theme: theme)
                }
            }
            self.stage.updateContent = { content, backdrop in
                if case let .emoji(items, _) = backdrop, let content = content as? QrStudioEmojiPatternView {
                    content.updateFiles(items.map(\.file), at: QrStudioClock.now)
                }
            }
            self.pillEffects.needsNextCode = { [weak self] in self?.sendEvent?("refreshLink", []) }
            self.pillEffects.clockChanged = { [weak self] in self?.publishPill() }
            self.pillEffects.scaleChanged = { [weak self] in
                DispatchQueue.main.async {
                    self?.publishPill()
                    self?.publish(animated: false)
                }
            }

            let colors = context.peerNameColors
            let ids = colors.profileDisplayOrder.isEmpty ? colors.profileColors.keys.sorted() : colors.profileDisplayOrder
            look.palettes = ids.compactMap { id in
                colors.profileColors[id].map { .profile(id: id, center: $0.main.rgb, edge: ($0.secondary ?? $0.main).rgb) }
            }
            self.publish(animated: false)

            self.setTask(.appearance, (appearanceSignal |> deliverOnMainQueue).start(next: { [weak self] appearance in
                guard let self, self.panelIsDark != appearance.presentation.colors.isDark else { return }
                self.panelIsDark = appearance.presentation.colors.isDark
                self.publish(animated: true)
            }))
        }

        deinit {
            for slot in self.emojiPickers.values where slot.appearance == .appeared {
                Session.disappear(slot)
            }
            self.removeTiltMonitor()
            self.displayLink?.invalidate()
            self.shareSaveTask.dispose()
            for task in self.tasks.values { task.dispose() }
        }

        let canEdit: Bool
        public typealias Gift = (StarGift.UniqueGift, StarGiftReference?)

        private func shareGift(_ id: Int64) -> Gift? {
            inventoryGifts[id] ?? (localGift?.0.id == id ? localGift : remoteGift?.0.id == id ? remoteGift : nil)
        }

        private func applyShareStyle(_ style: LoomShareStyle) {
            if !didApplyCodeSettings {
                didApplyCodeSettings = true
                codeState.removeFee = style.removeFee
                codeState.expires = style.expires
                if style.removeFee {
                    codeState.issuedAt = QrStudioClock.now
                    codeState.pourFrom = 0
                }
            }
            look.gifts = style.gifts.compactMap(shareGift).compactMap { qrStudioGift($0.0, reference: $0.1) }
            look.giftId = style.giftId
            look.colorId = style.colorId
            look.backdropId = style.backdropId
            look.themeId = style.themeId
            look.kind = .init(name: style.kind)
            look.emoji = style.emoji.compactMap { symbol in
                switch symbol {
                case let .text(text): return unicodeEmojiItem(text)
                case let .custom(id):
                    guard let file = customEmojiFiles[id], !canEdit || context.isPremium || !file.isPremiumEmoji else { return nil }
                    return QrStudioEmojiItem(file: file, unicode: nil)
                }
            }
            isEmojiPlaceholder = style.placeholder
            areGiftsLoaded = style.loaded
            isLookLoaded = true
            let animated = isRevealed && style.animated
            isRevealed = style.ready
            publish(animated: animated)
        }

        private func stageShareStyle(_ style: LoomShareStyle) {
            guard shareStyleKey != nil else { return }
            stagedStyle = style
            applyShareStyle(style)
            if canEdit {
                shareSaveTask.set((Signal<Void, NoError>.single(()) |> delay(0.5, queue: .mainQueue())).start(next: { [weak self] in self?.persistShareStyle() }))
            }
        }

        private func persistShareStyle() {
            guard let key = shareStyleKey, let style = stagedStyle, canEdit else { return }
            let selected = style.giftId.flatMap(shareGift)
            let record = SharePreferences(kind: style.kind == "emoji" ? 1 : style.kind == "gift" ? 2 : 0, colorId: style.colorId,
                emojiUnicode: style.emoji.map { if case let .text(text) = $0 { return text }; return "" },
                emojiFileIds: style.emoji.map { if case let .custom(id) = $0 { return id }; return 0 },
                giftId: style.giftId, codeRemoveFee: style.removeFee, codeExpires: style.expires, themeId: style.themeId,
                backdropId: style.backdropId, gift: selected?.0, giftReference: selected?.1)
            if let data = try? JSONEncoder().encode(record) { UserDefaults.settings.set(data, forKey: key) }
        }

        private func saveShareStyle() {
            guard let style = stagedStyle, canEdit else { return }
            shareSaveTask.set(nil)
            persistShareStyle()
            guard style.ready else { return }
            let update: TelegramShareThemeUpdate
            let target: Value
            if style.kind == "gift" {
                guard let id = style.giftId, style.gifts.contains(id), let (item, ref) = shareGift(id) else { return }
                update = .gift(gift: item, reference: ref ?? .slug(slug: item.slug))
                target = Self.shareThemeRecord(.gift(.unique(item)))
            } else {
                let reactions = style.kind == "emoji" ? style.emoji.compactMap { symbol -> MessageReaction.Reaction? in
                    switch symbol {
                    case let .text(text): return .builtin(text)
                    case let .custom(id): return context.isPremium ? .custom(id) : nil
                    }
                } : []
                let backdrop = style.themeId == nil ? style.backdropId : nil
                if reactions.isEmpty && backdrop == nil {
                    update = .default
                    target = Self.shareThemeRecord(.default)
                } else {
                    let values = reactions.isEmpty ? nil : reactions
                    update = .emojiBackdrop(emojis: values, backdropId: backdrop)
                    target = Self.shareThemeRecord(.emojiBackdrop(emojis: values, backdropId: backdrop))
                }
            }
            guard syncedShareTheme != target else { return }
            syncedShareTheme = target
            _ = (context.engine.peers.setShareTheme(peerId: peer.id, theme: update) |> deliverOnMainQueue).start(error: { [weak self] _ in
                if self?.syncedShareTheme == target { self?.syncedShareTheme = .null }
            })
        }

        private static func shareThemeRecord(_ theme: TelegramShareTheme?) -> Value {
            switch theme {
            case .none: return .null
            case let .gift(.unique(gift)): return ["kind": "gift", "id": .string(String(gift.id)), "slug": .string(gift.slug)]
            case let .emojiBackdrop(emoji, backdrop):
                let items = (emoji ?? []).compactMap { reaction -> Value? in
                    switch reaction {
                    case let .builtin(text): return LoomShareStyle.Symbol.text(text).value
                    case let .custom(fileId): return LoomShareStyle.Symbol.custom(fileId).value
                    case .stars: return nil
                    }
                }
                return ["kind": "emoji", "emoji": .list(items), "backdropId": backdrop.map { .int(Int($0)) } ?? .null]
            default: return ["kind": "default"]
            }
        }

        public func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
            let engine = context.engine
            switch read.fields {
            case let .shareStyle(peerValue):
                guard let raw = Int64(peerValue), EnginePeer.Id(raw) == peer.id else { emit(LoomAppDataUpdate(.null)); return {} }
                let id = peer.id
                let owner = engine.account.peerId
                let key = owner == id ? "qrStudioLook_\(id.toInt64())" : "qrStudioLook_\(owner.toInt64())_\(id.toInt64())"
                let saved = canEdit ? UserDefaults.settings.data(forKey: key).flatMap { try? JSONDecoder().decode(SharePreferences.self, from: $0) } : nil
                shareStyleKey = key
                if let item = saved?.gift, item.id == saved?.giftId { localGift = (item, saved?.giftReference) }
                let jobs = DisposableSet(), resolve = MetaDisposable()
                jobs.add(resolve)
                var current: Value = .null, colors: Value = .null, received = false, pending = false, revision = 0
                func publishStyle() {
                    revision += 1
                    emit(LoomAppDataUpdate(["theme": current, "backdrops": colors, "received": .bool(received),
                        "local": saved?.record ?? .null, "cachedGift": localGift.map { .string(String($0.0.id)) } ?? .null,
                        "unicodeReady": .bool(!unicodeEmojiFiles.isEmpty), "pending": .bool(pending), "revision": .int(revision)]))
                }
                let localIds = Set((saved?.emojiFileIds ?? []).prefix(6).filter { $0 != 0 })
                func load(_ ids: Set<Int64>) {
                    guard !ids.isEmpty else { publishStyle(); return }
                    pending = true
                    publishStyle()
                    let files = Array(ids)
                    let initial = engine.stickers.resolveInlineStickersLocal(fileIds: files) |> take(1)
                    let stream = initial |> mapToSignal { cached -> Signal<([Int64: TelegramMediaFile], Bool), NoError> in
                        let missing = files.filter { cached[$0] == nil }
                        guard !missing.isEmpty else { return .single((cached, false)) }
                        return .single((cached, true)) |> then(engine.stickers.resolveInlineStickers(fileIds: missing) |> take(1) |> map { ($0, false) })
                    }
                    resolve.set((stream |> deliverOnMainQueue).start(next: { [weak self] items, loading in
                        self?.customEmojiFiles.merge(items, uniquingKeysWith: { _, new in new })
                        pending = loading
                        publishStyle()
                    }))
                }
                load(localIds)
                let unicode: Signal<[String: TelegramMediaFile], NoError> = engine.stickers.loadedStickerPack(reference: .animatedEmoji, forceActualized: false) |> map { result -> [String: TelegramMediaFile] in
                    guard case let .result(_, items, _) = result else { return [:] }
                    return Dictionary(items.compactMap { item -> (String, TelegramMediaFile)? in
                        guard let key = item.getStringRepresentationsOfIndexKeys().first?.withoutColorizer else { return nil }
                        return (key, item.file._parse())
                    }, uniquingKeysWith: { _, new in new })
                } |> filter { !$0.isEmpty } |> take(1) |> deliverOnMainQueue
                jobs.add(unicode.start(next: { [weak self] items in
                    guard let self else { return }
                    if self.unicodeEmojiFiles.isEmpty {
                        self.unicodeEmojiFiles = items
                        _ = self.availableEmoji.swap(QrStudioEmojiNames(items.keys))
                    }
                    publishStyle()
                }))
                jobs.add((engine.peers.getShareTheme(peerId: id) |> deliverOnMainQueue).start(next: { [weak self] theme in
                    received = true
                    current = Self.shareThemeRecord(theme)
                    self?.syncedShareTheme = current
                    if case let .gift(.unique(item))? = theme { self?.remoteGift = (item, nil) }
                    if case let .emojiBackdrop(items, _)? = theme {
                        load(localIds.union((items ?? []).prefix(6).compactMap { if case let .custom(id) = $0 { return id }; return nil }))
                    } else { publishStyle() }
                }))
                jobs.add((engine.peers.shareThemeBackdrops() |> deliverOnMainQueue).start(next: { [weak self] items in
                    self?.look.backdrops = items.map {
                        .backdrop(id: $0.id, center: qrStudioRGB($0.centerColor), edge: qrStudioRGB($0.edgeColor), pattern: qrStudioRGB($0.patternColor), text: qrStudioRGB($0.textColor))
                    }
                    colors = .list(items.map { item in
                        ["id": .int(Int(item.id)), "name": .string(item.name), "center": .int(Int(item.centerColor)),
                         "edge": .int(Int(item.edgeColor)), "pattern": .int(Int(item.patternColor)), "text": .int(Int(item.textColor))]
                    })
                    publishStyle()
                }))
                return { [self] in
                    jobs.dispose()
                    saveShareStyle()
                }
            case let .inventory(peerValue):
                guard canEdit, let raw = Int64(peerValue), EnginePeer.Id(raw) == peer.id else { return nil }
                let inventory = LoomShareArtwork.takeGifts(engine, peer.id)
                shareInventory = inventory
                let subscription = (inventory.state |> deliverOnMainQueue).start(next: { [weak self] state in
                    guard case .ready = state.dataState else { return }
                    let gifts = state.filteredGifts.compactMap { gift -> Gift? in
                        guard case let .unique(item) = gift.gift else { return nil }
                        return (item, gift.reference)
                    }
                    self?.inventoryGifts = Dictionary(gifts.map { ($0.0.id, $0) }, uniquingKeysWith: { first, _ in first })
                    emit(LoomAppDataUpdate(["ready": true, "gifts": .list(gifts.map { ["id": .string(String($0.0.id)), "slug": .string($0.0.slug)] })]))
                })
                return { [weak self] in
                    subscription.dispose()
                    if self?.shareInventory === inventory { self?.shareInventory = nil }
                }
            default:
                return nil
            }
        }

        public func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
            switch action.fields {
            case let .stageShareStyle(inputStyle):
                if let style = LoomShareStyle(Value.record(inputStyle)) { stageShareStyle(style) }
                return true
            case .saveShareStyle:
                saveShareStyle()
                return true
            case .loadInventory:
                shareInventory?.loadMore()
                return true
            default:
                return false
            }
        }

        private func observe(_ call: LoomCall, _ emit: @escaping (Value) -> Void) -> () -> Void {
            sendEvent = call.send
            setScreen(call.ownerScreen)
            if let pendingToast {
                self.pendingToast = nil
                call.send("showToast", [.string(pendingToast)])
            }
            let disposable = statePromise.get().start(next: emit)
            return { [weak self] in
                disposable.dispose()
                self?.setScreen(nil)
                self?.sendEvent = nil
            }
        }

        private func apply(_ command: LoomCardCommand, _ call: LoomCall) {
            switch command {
            case let .export(target):
                let window = (call.origin as? PlatformHost)?.hostWindow
                switch target {
                case .share: shareImage(window: window)
                case .save: saveImage(window: window)
                case .copy: copyImage()
                }
            case let .pan(dx, dy, end): handlePan(dx: dx, dy: dy, ended: end)
            case .animate("picker"):
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.emojiPickers.values.forEach(self.updateAppearance)
                }
            case let .animate(transition): performCodeAction(transition)
            case let .link(url, price, remaining, exempt):
                let amount = price.flatMap { $0 > 0 ? Int64($0) : nil }
                guard link != url || paidPrice != amount || hasExemption != exempt || remaining != nil else { return }
                paidPrice = amount
                link = url
                hasExemption = exempt
                if let remaining {
                    let now = QrStudioClock.now
                    codeState.adopt(deadline: now + remaining, at: now)
                }
                publish(animated: isRevealed)
            }
        }

        func gift(for key: String, prefix: String) -> QrStudioGift? {
            guard key.hasPrefix(prefix), let id = Int64(key.dropFirst(prefix.count).split(separator: ":").first ?? "") else { return nil }
            return self.look.gifts.first { $0.id == id }
        }

        func makeLayers() -> LoomHostedLayerFactory {
            { [weak self] element in
                guard let self else { return nil }
                let key = element.style.image
                switch key {
                case "qrStudio.stage":
                    return QrStudioHostedLayer(self.stage.layer) { [weak self] size, scale, _ in
                        guard let self, size.width > 0, size.height > 0 else { return }
                        qrStudioEnsureTopDown(self.stage.layer)
                        self.stage.layer.contentsScale = scale
                        if self.modalSize != size {
                            self.modalSize = size
                            self.publish(animated: false)
                        }
                    }
                case "qrStudio.code":
                    let layer = self.codeView.layer
                    return QrStudioHostedLayer(layer) { _, scale, _ in
                        qrStudioEnsureTopDown(layer)
                        layer.contentsScale = scale
                    }
                case "qrStudio.noGifts":
                    return Bundle.module.url(forResource: "QrStudioNoGifts", withExtension: "tgs").flatMap { try? Data(contentsOf: $0) }.map { LottieLoomLayer(name: "qr_studio_no_gifts", data: $0, loops: true, colors: { [] }) }
                case "qrStudio.pillEffects":
                    let root = qrStudioMakeRootLayer(masksToBounds: false)
                    root.addSublayer(self.pillEffects.layer)
                    return QrStudioHostedLayer(root) { [weak self] size, scale, content in
                        guard let self else { return }
                        if self.pillEffects.layer.superlayer !== root { root.addSublayer(self.pillEffects.layer) }
                        self.pillEffects.layout(size: size, scale: scale, content: content) {
                            self.screen?.loomView?.artworkImage(source: "pill-burn-ink", scale: scale)
                        }
                    }
                default:
                    if let gift = self.gift(for: key, prefix: "qrStudio.giftSticker:") {
                        let sticker = InlineStickerItemLayer(account: self.context.account, file: gift.model, size: element.frame.size, playPolicy: .onceEnd)
                        return LoomAnimatedEmoji(sticker, respectsLiteMode: false)
                    }
                    return nil
                }
            }
        }

        func makeMedia() -> LoomNativeControlFactory {
            { [weak self] element, _ in
                let prefix = "qrStudio.emojiPicker:"
                guard let self, element.style.image.hasPrefix(prefix) else { return nil }
                return self.emojiPickerControl(isDark: element.style.image.dropFirst(prefix.count) == "true")
            }
        }

        func palette(for key: String) -> QrStudioPalette? {
            guard let id = QrStudioPaletteId(key: key) else { return nil }
            return self.look.backdrops.first { $0.id == id } ?? self.look.palettes.first { $0.id == id }
        }

        private static func emojiPresentation(isDark: Bool) -> TelegramPresentationTheme {
            if theme.colors.isDark == isDark { return theme }
            return isDark ? darkAppearance : theme.withUpdatedColors(dayClassicPalette)
        }

        private func emojiPickerControl(isDark: Bool) -> LoomNativeControl? {
            guard let slot = self.emojiPicker(isDark: isDark) else { return nil }
            let control = LoomDocumentModalView.HostedControl(view: slot.picker.controller.view)
            slot.control = control
            syncEmojiPickers()
            DispatchQueue.main.async { [weak self, weak slot] in
                if let self, let slot { self.updateAppearance(slot) }
            }
            return control
        }

        private func emojiPicker(isDark: Bool) -> QrStudioEmojiPickerSlot? {
            if let existing = self.emojiPickers[isDark] { return existing }
            let availableEmoji = self.availableEmoji
            let emojiFilter: (String) -> Bool = { emoji in
                availableEmoji.with { $0.map { $0[emoji] != nil } ?? true }
            }
            guard let picker = AppActions.perform(.qrStudioMakeEmojiPicker, self.context, (Session.emojiPresentation(isDark: isDark), emojiFilter, { [weak self] in self?.pickEmoji(file: $0, unicode: $1) })) ?? nil else {
                return nil
            }
            let slot = QrStudioEmojiPickerSlot(picker: picker)
            self.emojiPickers[isDark] = slot
            slot.readyDisposable.set((picker.controller.ready.get() |> filter { $0 } |> take(1) |> deliverOnMainQueue).start(next: { [weak self, weak slot] _ in
                guard let self, let slot else { return }
                slot.isReady = true
                self.updateAppearance(slot)
            }))
            return slot
        }

        private func updateAppearance(_ slot: QrStudioEmojiPickerSlot) {
            if slot.control != nil, slot.picker.controller.view.window != nil {
                guard slot.appearance != .appeared else { return }
                slot.appearance = .appeared
                slot.picker.controller.viewWillAppear(false)
                slot.picker.controller.viewDidAppear(false)
            } else if slot.isReady, slot.appearance != .disappeared {
                Session.disappear(slot)
            }
        }

        private static func disappear(_ slot: QrStudioEmojiPickerSlot) {
            slot.appearance = .disappeared
            slot.picker.controller.viewWillDisappear(false)
            slot.picker.controller.viewDidDisappear(false)
        }

        private func pickEmoji(file: TelegramMediaFile?, unicode: String?) {
            if let text = unicode ?? file?.stickerText, let value = unicodeEmojiItem(text)?.unicode {
                sendEvent?("pickSymbol", [LoomShareStyle.Symbol.text(value).value, false])
            } else if unicode == nil, let file {
                customEmojiFiles[file.fileId.id] = file
                sendEvent?("pickSymbol", [LoomShareStyle.Symbol.custom(file.fileId.id).value, .bool(file.isPremiumEmoji)])
            }
        }

        func syncEmojiPickers() {
            let selection = QrStudioEmojiSelection(self.isEmojiPlaceholder ? [] : self.look.emoji.map { ($0.id, $0.unicode) })
            guard let slot = self.emojiPickers[self.panelIsDark], slot.control != nil, slot.applied != selection else { return }
            slot.applied = selection
            slot.picker.setSelected(selection.fileIds, selection.unicode)
        }

        func setScreen(_ screen: LoomScreenController?) {
            self.screen = screen
            let visible = screen != nil
            guard self.isVisible != visible else { return }
            self.isVisible = visible
            self.stage.setVisible(visible)
            if visible {
                self.installTiltMonitor()
                if temporary { sendEvent?("resumeLink", []) }
            } else {
                self.removeTiltMonitor()
                sendEvent?("saveArtwork", [])
            }
            self.updateDisplayLink()
        }

        public func bind(_ screen: inout LoomScreenConfiguration) {
            let libraries = LoomLibraries([LoomTelegramLibraries.app])
            for name in LoomCardCommand.actions {
                libraries.implementAction(name) { args, call in if let command = LoomCardCommand.decode(name, args) { self.apply(command, call) } }
            }
            libraries.implementSource("app.cardSurface") { _, call, emit in self.observe(call, emit) }
            libraries.implementSource("app.cardBadge") { _, _, emit in self.pillPromise.get().start(next: emit).dispose }
            (screen.libraries, screen.media, screen.layers, screen.images, screen.hostTextRegistry) = (libraries, makeMedia(), makeLayers(), QrStudioImageSource(session: self), hostText)
            let phone: String? = if case let .user(user) = peer { user.phone ?? "" } else { nil }
            let channel: String? = if case .channel = peer { String(peer.id.id._internalGetInt64Value()) } else { nil }
            screen.state.merge(["sharePeer": .string(String(peer.id.toInt64())), "ownCard": .bool(peer.id == context.peerId),
                "editable": .bool(canEdit), "address": .string(peer.addressName ?? ""),
                "phone": phone.map(Value.string) ?? .null, "channelNumber": channel.map(Value.string) ?? .null]) { $1 }
        }

        public func close() {
            self.pillEffects.close()
            setScreen(nil)
        }

        private func installTiltMonitor() {
            guard self.tiltMonitor == nil else { return }
            self.tiltMonitor = Platform.current.input.monitorLocal(mask: QrStudioTilt.eventMask) { [weak self] event in
                guard let self, let host: PlatformHost = self.screen?.loomView, let window = host.hostWindow, event.hostWindow === window else { return event }
                let point = host.point(event.locationInWindow, fromHost: nil), bounds = host.bounds
                self.tilt.point(at: event.kind == .mouseExited ? nil : CGPoint(x: point.x - bounds.minX, y: point.y - bounds.minY), in: bounds.size)
                return event
            }
        }

        private func removeTiltMonitor() {
            if let monitor = self.tiltMonitor { monitor.cancel(); self.tiltMonitor = nil }
            self.tilt.point(at: nil, in: .zero)
        }

        private func handlePan(dx: Double, dy: Double, ended: Bool) {
            self.drag.move(dx: dx, dy: dy, ended: ended, at: QrStudioClock.now, pan: self.pan)
            self.updateDisplayLink()
        }

        private func updateDisplayLink() {
            guard self.isVisible else {
                self.displayLink?.invalidate()
                self.displayLink = nil
                return
            }
            let isFullRate = self.pan.isActive(at: QrStudioClock.now) || self.stage.isRevealing || self.stage.wantsFullFrameRate
            guard self.displayLink == nil || self.displayLinkIsFullRate != isFullRate else { return }
            self.displayLink?.invalidate()
            self.displayLinkIsFullRate = isFullRate
            self.displayLink = LoomScreenFrames.shared.link(maxFps: isFullRate ? 60 : 30, { [weak self] _ in
                guard let self else { return }
                self.tilt.step()
                self.stage.tick(time: QrStudioClock.now, pan: self.pan, drift: self.drift, tilt: self.tilt.value)
                self.updateDisplayLink()
            })
        }

        private func unicodeEmojiItem(_ emoji: String) -> QrStudioEmojiItem? {
            guard let key = self.availableEmoji.with({ $0?[emoji] }), let file = self.unicodeEmojiFiles[key] else { return nil }
            return QrStudioEmojiItem(file: file, unicode: key)
        }

        private func showToast(_ kind: String) {
            if let send = self.sendEvent { send("showToast", [.string(kind)]) } else { self.pendingToast = kind }
        }

        private func performCodeAction(_ raw: String) {
            guard let parsed = QrStudioCodeAction(rawValue: raw) else { return }
            let action = parsed.constrained(toTemporary: self.temporary)
            let time = QrStudioClock.now
            let shatterLevel: Double? = QrStudioBurn.shatters(self.codeState, action: action) ? QrStudioBurn.level(self.codeState, at: time) : nil
            self.codeState.perform(action, at: time)
            if self.codeState.expires { self.codeState.issuedAt = time }
            if let level = shatterLevel { self.pillEffects.startShatter(at: time, level: level) }
            self.publish(animated: true)
        }

        private func makeExportScene(canvas: QrStudioExportCanvas, completion: @escaping (QrStudioExportScene?) -> Void) -> Disposable {
            let build: (LoomPixelImage?) -> Disposable = { [weak self] plane in
                guard let self, let state = self.cardState, let cardImage = qrStudioCardImage(state: state, code: self.codeView.code, plane: plane ?? self.codeView.planeImage, scale: canvas.scale * 1.5) else {
                    completion(nil)
                    return EmptyDisposable
                }
                let screenSize = self.modalSize
                let screenCard = QrStudioCardMetrics.cardRect(screen: screenSize, cardSize: state.size, showsUsername: state.username != nil)
                let backdrop = self.look.backdrop
                let isLight = backdrop.isLight
                let ink = self.look.ink.platformColor
                func finish(_ bg: QrStudioExportScene.Background) {
                    completion(QrStudioExportScene(background: bg, card: cardImage, screenSize: screenSize, screenCard: screenCard, isLight: isLight))
                }
                switch backdrop {
                case let .color(palette):
                    finish(.mesh(palette.colors))
                    return EmptyDisposable
                case .theme:
                    var snapshot: LoomPixelImage?
                    self.stage.forEachContent { if let view = $0 as? QrStudioThemeBackgroundView { snapshot = view.snapshotImage(scale: canvas.scale) } }
                    if let snapshot { finish(.image(snapshot)) } else { completion(nil) }
                    return EmptyDisposable
                case let .emoji(items, palette):
                    let side = Int(56.0 * canvas.scale)
                    let patternItems = QrStudioEmojiPatternView.canonicalExportItems(size: screenSize, fileCount: items.count)
                    let signals = items.map { qrStudioDecodeExportSticker(context: self.context, file: $0.file, pixelSide: side, tint: $0.isTemplate ? ink : nil, firstFrameOnly: true) }
                    return (combineLatest(signals) |> take(1) |> deliverOnMainQueue).start(next: { stickers in
                        finish(.emoji(colors: palette.colors, stickers: stickers.map { $0 ?? QrStudioExportSticker(frames: [], period: 0.0) }, items: patternItems))
                    })
                case let .gift(gift):
                    let symbol = qrStudioDecodeExportSticker(context: self.context, file: gift.pattern, pixelSide: Int(28.0 * canvas.scale), tint: gift.patternColor.platformColor.withAlphaComponent(0.42), firstFrameOnly: true)
                    let model = qrStudioDecodeExportSticker(context: self.context, file: gift.model, pixelSide: Int(94.0 * canvas.scale), tint: nil, firstFrameOnly: true)
                    let patternItems = QrStudioGiftPatternView.canonicalExportItems(size: screenSize)
                    return (combineLatest(symbol, model) |> take(1) |> deliverOnMainQueue).start(next: { symbol, model in
                        finish(.gift(inner: gift.inner, outer: gift.outer, symbol: symbol?.frames.first, model: model, items: patternItems))
                    })
                }
            }
            guard let pixelSide = self.codeView.exportPlanePixelSide(scale: canvas.scale * 1.5) else { return build(nil) }
            let scene = MetaDisposable()
            let plane = (qrStudioDecodeExportPlaneSignal(pixelSide: pixelSide) |> deliverOnMainQueue).start(next: { scene.set(build($0)) })
            return ActionDisposable { plane.dispose(); scene.dispose() }
        }

        private func exportImage(canvas: QrStudioExportCanvas, window: PlatformWindow? = nil, _ onImage: @escaping (Session, LoomPixelImage) -> Void) {
            let requiresWindow = window != nil
            let presentation = self.analyticsContext.beginPresentation()
            self.setTask(.export, self.makeExportScene(canvas: canvas, completion: { [weak self, weak window] scene in
                guard let scene else {
                    withExtendedLifetime(presentation) {
                        if let self, !requiresWindow || window != nil { self.showToast("somethingWentWrong") }
                    }
                    return
                }
                let signal = Signal<LoomPixelImage?, NoError> { subscriber in
                    subscriber.putNext(qrStudioExportImage(scene, canvas: canvas))
                    subscriber.putCompletion()
                    return EmptyDisposable
                } |> runOn(.concurrentDefaultQueue()) |> deliverOnMainQueue
                let _ = signal.start(next: { [weak self, weak window] image in
                    withExtendedLifetime(presentation) {
                        guard let self, !requiresWindow || window != nil else { return }
                        guard let image else { self.showToast("somethingWentWrong"); return }
                        onImage(self, image)
                    }
                })
            }))
        }

        private func resolvedWindow(_ window: PlatformWindow?) -> PlatformWindow {
            window ?? self.screen?.loomView?.hostWindow ?? self.context.hostWindow
        }

        private func shareImage(window: PlatformWindow?) {
            let targetWindow = self.resolvedWindow(window)
            let link = self.link
            let canvas = QrStudioExportCanvas.screen(size: self.modalSize, scale: max(1.0, targetWindow.backingScaleFactor))
            self.exportImage(canvas: canvas, window: targetWindow) { [weak targetWindow] session, image in
                guard let targetWindow else { return }
                guard let picture = qrStudioJPEG(image) else {
                    session.showToast("somethingWentWrong")
                    return
                }
                ShareImage.present(picture, link: link, context: session.context, window: targetWindow)
            }
        }

        private func saveImage(window: PlatformWindow?) {
            let targetWindow = self.resolvedWindow(window)
            let analyticsContext = self.analyticsContext
            self.exportImage(canvas: .story, window: targetWindow) { [weak targetWindow] session, image in
                guard let targetWindow else { return }
                qrStudioSaveImage(image, window: targetWindow, suggestedName: "qr-code", analyticsContext: analyticsContext, completion: { [weak session] success in
                    if !success { session?.showToast("somethingWentWrong") }
                })
            }
        }

        private func copyImage() {
            self.exportImage(canvas: .story) { session, image in
                qrStudioCopyImage(image)
                session.showToast("imageCopied")
            }
        }

        private func cachedHostText(cacheKey: String, hostId: String, identity: AnyHashable, text: String, layout: LoomHostTextLayout?, onChange: (() -> String)? = nil) -> Value {
            guard let layout else {
                self.hostText.unregister(hostId)
                self.spanCache[cacheKey] = nil
                return .list([])
            }
            if let cached = self.spanCache[cacheKey], cached.identity == identity { return cached.spans }
            let targetId = onChange?() ?? hostId
            let generation = self.hostText.register(targetId, layout.withFixedColors())
            let spans: Value = .list([.record(["text": .string(text), "host": .string(targetId), "gen": .int(Int(generation))])])
            self.spanCache[cacheKey] = (identity, spans)
            return spans
        }

        private func publishPill() {
            guard let price = self.paidPrice else {
                self.pillEffects.deactivate()
                return
            }
            struct Fee: Encodable {
                let price: Int64
                let removeFee, expires: Bool
                let remaining: Double
                let isLight: Bool
                let scale: CGFloat
            }
            self.pillEffects.update(state: self.codeState, ink: self.look.ink, isLight: self.look.backdrop.isLight)
            let fee = Fee(price: price, removeFee: self.codeState.removeFee, expires: self.codeState.expires,
                          remaining: self.codeState.remaining(at: QrStudioClock.now), isLight: self.look.backdrop.isLight, scale: self.pillEffects.scale)
            self.pillPromise.set((try? LoomValueEncoder.encode(fee)) ?? .null)
        }

        private func registerUsername(label: QrStudioUsernameLabel?, ink: QrStudioColor) -> (spans: Value, origin: CGPoint, size: CGSize) {
            let text = label?.hostText(color: ink.platformColor)
            guard let text, let layout = text.layout else {
                self.hostText.unregister("usernameA")
                self.hostText.unregister("usernameB")
                self.spanCache["username"] = nil
                return (.list([]), text?.origin ?? .zero, .zero)
            }
            let spans = self.cachedHostText(cacheKey: "username", hostId: "usernameA", identity: text.identity, text: text.string, layout: layout) {
                if self.spanCache["username"] != nil { self.usernameSlot = self.usernameSlot == 0 ? 1 : 0 }
                return self.usernameSlot == 0 ? "usernameA" : "usernameB"
            }
            return (spans, text.origin, layout.size)
        }

        private func publish(animated: Bool) {

            let size = self.modalSize
            let animates = animated && self.isRevealed
            let backdrop = self.look.backdrop
            let ink = self.look.ink
            var resolvedLink = self.link
            if resolvedLink.isEmpty && self.temporary { resolvedLink = self.placeholderContactLink }
            let username = self.peer.addressName.flatMap { $0.isEmpty ? nil : $0 }

            let cardCenter = QrStudioCardMetrics.cardCenter(screen: size, showsUsername: username != nil)
            if self.isLookLoaded {
                self.stage.update(backdrop: backdrop, size: size, revealCenter: cardCenter, animated: animated && self.isRevealed)
                let inkColor = ink.platformColor
                self.stage.forEachContent { ($0 as? QrStudioEmojiPatternView)?.templateTintColor = inkColor }
            }

            let fillColors: [QrStudioColor]? = if case let .theme(themeItem) = backdrop, !themeItem.colors.isEmpty { themeItem.colors } else { nil }
            let cardSize = QrStudioCardMetrics.cardSize(showsUsername: username != nil)
            let bounceToken = backdrop.signature + resolvedLink
            if let lastBounceToken = self.lastBounceToken, lastBounceToken != bounceToken, animates {
                self.cardBounce += 1
            }
            self.lastBounceToken = bounceToken
            self.codeView.apply(link: resolvedLink, ink: ink, fillColors: fillColors, cardSize: cardSize, animates: animates)
            let usernameLabel = username.map { QrStudioUsernameLabel.make(username: $0, cardSize: cardSize) }
            self.cardState = QrStudioCardState(size: cardSize, ink: ink, fillColors: fillColors, username: usernameLabel)
            let usernameText = self.registerUsername(label: usernameLabel, ink: ink)
            let fillHex = (fillColors.map(qrStudioCardGradientColors) ?? []).map(\.hex)

            self.publishPill()
            self.syncEmojiPickers()

            let glassBase = backdrop.glassBase
            let themes: [Value] = self.look.themes.map { item in
                .record(["id": .string(item.id), "colors": .list(item.colors.map { .string($0.hex) })])
            }
            let palettes: [Value] = self.look.backdrops.compactMap { palette in
                guard case let .backdrop(value) = palette.id else { return nil }
                return .record(["id": .int(Int(value)), "colors": .list(palette.colors.map { .string($0.hex) })])
            }
            let gifts: [Value] = self.look.gifts.map { gift in
                .record(["id": .string(String(gift.id)), "ringColor": .string(gift.outer.hex), "label": .string(gift.gift.title)])
            }

            var state: [String: Value] = [
                "ready": .bool(self.isRevealed),
                "canEdit": .bool(self.canEdit),
                "temporary": .bool(self.temporary),
                "username": .string(username ?? ""),
                "screenHeight": .double(Double(size.height)),
                "baseColor": .string(backdrop.baseColor.hex),
                "isLight": .bool(backdrop.isLight),
                "ink": .string(ink.hex),
                "glassBase": .list([.double(Double(glassBase.r)), .double(Double(glassBase.g)), .double(Double(glassBase.b))]),
                "panelIsDark": .bool(self.panelIsDark),
                "cardBounce": .int(self.cardBounce),
                "cardAnimates": .bool(animates),
                "scale": .double(Double(self.pillEffects.scale)),
                "usernameSpans": usernameText.spans,
                "usernameX": .double(Double(usernameText.origin.x)),
                "usernameY": .double(Double(usernameText.origin.y)),
                "usernameW": .double(Double(usernameText.size.width)),
                "usernameH": .double(Double(usernameText.size.height)),
                "usernameSlot": .int(self.usernameSlot),
                "fillColors": .list(fillHex.map(Value.string)),
                "hasPaidPrice": .bool(self.paidPrice != nil),
                "codeRemoveFee": .bool(self.codeState.removeFee),
                "codeExpires": .bool(self.codeState.expires),
            ]
            state["lookKind"] = .string(self.look.kind.name)
            state["selectedThemeId"] = .string(self.look.selectedTheme?.id ?? "")
            state["paletteKind"] = .string(self.look.palette.id.map { if case .backdrop = $0 { "b" } else { "c" } } ?? "")
            state["paletteId"] = self.look.palette.id.map { switch $0 { case let .backdrop(v), let .color(v): .int(Int(v)) } } ?? .null
            state["backdropId"] = self.look.backdropId.map { .int(Int($0)) } ?? .null
            state["hasThemeId"] = .bool(self.look.themeId != nil)
            state["giftId"] = .string(self.look.giftId.map(String.init) ?? "")
            state["themes"] = .list(themes)
            state["palettes"] = .list(palettes)
            state["giftsLoaded"] = .bool(self.areGiftsLoaded)
            state["gifts"] = .list(gifts)
            self.statePromise.set(.record(state))

            self.updateDisplayLink()
        }
    }

    private final class QrStudioImageSource: LoomImageSource {
        private weak var session: Session?
        private var cache: [String: LoomPixelImage] = [:]
        private lazy var giftImages = session.map { UniqueGiftLoomImages(context: $0.context) }

        init(session: Session) { self.session = session }
        func handles(_ name: String) -> Bool { name.hasPrefix("qrStudio:") }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (_ image: LoomPixelImage?, _ animated: Bool) -> Void) -> LoomImageRequest? {
            if let gift = session?.gift(for: name, prefix: "qrStudio:giftBg:"), let giftImages, let backdrop = UniqueGiftBackgroundContent(gift: gift.gift) {
                return giftImages.loadImage(giftImages.backdrop(backdrop, giftCenterY: size.height * 0.5, cornerRadius: 16), size: size, scale: scale, update: update)
            }
            let cacheKey = "\(name)@\(Int((scale * 10).rounded()))"
            if let cached = self.cache[cacheKey] {
                update(cached, false)
                return nil
            }
            let image = self.render(name: name, scale: max(1.0, scale))
            if let image { self.cache[cacheKey] = image }
            update(image, false)
            return nil
        }

        private func render(name: String, scale: CGFloat) -> LoomPixelImage? {
            let suffix = name.dropFirst("qrStudio:".count)
            guard suffix.hasPrefix("palette:") else { return nil }
            return self.session?.palette(for: String(suffix.dropFirst("palette:".count))).flatMap { palette in
                let side = Int(48.0 * scale)
                return qrStudioPixelsImage(qrStudioSwatchPixels(colors: palette.colors, side: side), width: side, height: side, premultipliedAlpha: true)
            }
        }
    }

    private final class QrStudioHostedLayer: LoomSlotLayer {
        let nativeContent: LoomHostLayer
        private let onUpdate: (CGSize, CGFloat, Value) -> Void

        init(_ nativeContent: LoomHostLayer, onUpdate: @escaping (CGSize, CGFloat, Value) -> Void) {
            self.nativeContent = nativeContent
            self.onUpdate = onUpdate
        }

        func updateSlot(_ slot: any LoomMediaSlot, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) { self.onUpdate(size, scale, slot.embedState) }
    }
}
