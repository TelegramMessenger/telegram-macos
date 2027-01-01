import AppAnalytics
import ColorPalette
import InputDataUI
import LoomApp; import LoomCore
import LoomTelegram
import LoomUI
import LottiePlayer
import SettingsState
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import Foundation
import PlatformServices; import Colors; import FoundationUtils
import ThemeSettings
import LoomTelegramAPI
import TelegramEngineBackend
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

private func qrStudioGift(_ gift: StarGift.UniqueGift, context: any AccountContextProtocol) -> QrStudioGift? {
    let backdrop = gift.attributes.compactMap { attribute -> [QrStudioColor]? in
        guard case let .backdrop(_, _, inner, outer, pattern, text, _) = attribute else { return nil }
        return [inner, outer, pattern, text].map { QrStudioColor(rgb: qrStudioRGB($0)) }
    }
    guard let model = gift.modelFile, let pattern = gift.patternFile, let colors = backdrop.last else { return nil }
    return QrStudioGift(id: gift.id, gift: gift, model: model, frame: EmojiFrames.register(file: model, context: context), pattern: pattern, inner: colors[0], outer: colors[1], patternColor: colors[2], text: colors[3], ink: QrStudioColor.ink(center: colors[0], edge: colors[1]))
}

public typealias QrStudioEmojiPicker = (controller: LoomScreenHost, select: ([LoomShareStyle.Symbol]) -> Void)

public extension AppAction {
    static var qrStudioMakeEmojiPicker: AppAction<(TelegramPresentationTheme, (String) -> Bool, (TelegramMediaFile?, String?) -> Void), QrStudioEmojiPicker?> { .init("qrStudio.makeEmojiPicker") }
}

private final class QrStudioEmojiPickerSlot {
    enum Appearance { case initial, appeared, disappeared }

    let picker: QrStudioEmojiPicker
    var appearance: Appearance = .initial
    var isReady = false
    var applied: [LoomShareStyle.Symbol]?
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
        private struct SharePreferences: Codable {
            let kind: Int32, colorId: Int32?, emojiUnicode: [String], emojiFileIds: [Int64], giftId: Int64?
            let codeRemoveFee: Bool?, codeExpires: Bool?, backdropId: Int32?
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

        let context: any AccountContextProtocol
        let peer: EnginePeer
        let temporary: Bool
        let analyticsContext: AnalyticsContext

        var modalSize = CGSize(width: 400, height: 740)
        private var stages: [(run: Int, content: QrStudioBackgroundContent)] = []
        private var backdrops: [String: QrStudioBackdrop] = [:]
        private var scene: (key: String, animates: Bool)?
        private let plane = FrameSource.shared?.register(FrameSourceDescriptor(contentId: "qr/plane", tintable: true)) { done in
            done(LoomAssets.data("PlaneLogoPlain").map { FrameSourceLoaded(data: $0) })
            return nil
        }
        private var emojiPickers: [Bool: QrStudioEmojiPickerSlot] = [:]
        private let unicodeEmoji = Atomic<[String: (file: TelegramMediaFile, unicode: String?)]>(value: [:])
        private weak var screen: LoomScreenController?

        private var profilePalettes: [QrStudioPalette] = []
        private var backdropPalettes: [QrStudioPalette] = []
        private var gifts: [QrStudioGift] = []
        private var giftRecords: [LoomApp.Value] = []
        private var giftFilter = ContentFilter.current
        private var resolvedEmoji: [(file: TelegramMediaFile, unicode: String?)] = []

        private let page = QrStudioPage()
        private var displayLink: LoomFrameLink?
        private var displayLinkIsFullRate = false
        private var isVisible = false
        private var tiltMonitor: PlatformObservation?

        private var customEmojiFiles: [Int64: TelegramMediaFile] = [:]
        private var shareInventory: ProfileGiftsContext?
        private var inventoryGifts: [Int64: Gift] = [:]
        private var localGift: Gift?, remoteGift: Gift?
        private var shareStyleKey: String?
        private var stagedStyle: LoomShareStyle?
        private var syncedShareTheme: Value = .null
        private let shareSaveTask = MetaDisposable()
        private var panelIsDark: Bool = theme.colors.isDark
        private lazy var giftImages = UniqueGiftLoomImages(context: context, fallback: QrStudioImageSource(session: self))

        private let statePromise = ValuePromise<Value>(ignoreRepeated: true)
        private var sendEvent: ((String, [Value]) -> Void)?
        private var pendingToast: String?
        private let exportTask = MetaDisposable(), appearanceTask = MetaDisposable()

        private var isRevealed: Bool { stagedStyle?.ready == true }

        private var activePalette: QrStudioPalette {
            if let id = stagedStyle?.backdropId, let p = backdropPalettes.first(where: { $0.id == id }) { return p }
            if let id = stagedStyle?.colorId, let p = profilePalettes.first(where: { $0.id == id }) { return p }
            return backdropPalettes.first(where: { $0.id == QrStudioPalette.fallback.id }) ?? .fallback
        }

        private var activeBackdrop: QrStudioBackdrop {
            let palette = activePalette
            switch stagedStyle?.kind {
            case "emoji": return resolvedEmoji.isEmpty ? .color(palette) : .emoji(resolvedEmoji.map(\.file), palette: palette)
            case "gift": return stagedStyle?.giftId.flatMap { id in gifts.first { $0.id == id } }.map(QrStudioBackdrop.gift) ?? .color(palette)
            default: return .color(palette)
            }
        }

        private var activeInk: QrStudioColor {
            if case let .gift(gift) = activeBackdrop { return gift.ink }
            return activePalette.ink
        }

        init(context: any AccountContextProtocol, peer: EnginePeer, temporary: Bool, editable: Bool, analyticsContext: AnalyticsContext) {
            self.context = context
            self.peer = peer
            self.temporary = temporary
            self.canEdit = editable
            self.analyticsContext = analyticsContext

            let colors = context.peerNameColors
            let ids = colors.profileDisplayOrder.isEmpty ? colors.profileColors.keys.sorted() : colors.profileDisplayOrder
            profilePalettes = ids.compactMap { id in
                colors.profileColors[id].map { .profile(id: id, center: $0.main.rgb, edge: ($0.secondary ?? $0.main).rgb) }
            }
            self.publish(animated: false)

            self.appearanceTask.set((appearanceSignal |> deliverOnMainQueue).start(next: { [weak self] appearance in
                guard let self, self.panelIsDark != appearance.presentation.colors.isDark || self.giftFilter != ContentFilter.current else { return }
                if self.giftFilter != ContentFilter.current { self.refreshGiftRecords() }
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
            self.exportTask.dispose()
            self.appearanceTask.dispose()
        }

        let canEdit: Bool
        public typealias Gift = (StarGift.UniqueGift, StarGiftReference?)

        private func shareGift(_ id: Int64) -> Gift? {
            inventoryGifts[id] ?? (localGift?.0.id == id ? localGift : remoteGift?.0.id == id ? remoteGift : nil)
        }

        private func stageShareStyle(_ style: LoomShareStyle) {
            guard shareStyleKey != nil else { return }
            let wasRevealed = isRevealed
            stagedStyle = style
            if !gifts.elementsEqual(style.gifts, by: { $0.id == $1 }) {
                gifts = style.gifts.compactMap { shareGift($0).flatMap { qrStudioGift($0.0, context: context) } }
                refreshGiftRecords()
            }
            resolvedEmoji = style.emoji.compactMap { symbol in
                switch symbol {
                case let .text(text): return unicodeEmojiItem(text)
                case let .custom(id):
                    guard let file = customEmojiFiles[id], !canEdit || context.isPremium || !file.isPremiumEmoji else { return nil }
                    return (file, nil)
                }
            }
            publish(animated: wasRevealed && style.animated)
            if canEdit {
                shareSaveTask.set((Signal<Void, NoError>.single(()) |> delay(0.5, queue: .mainQueue())).start(next: { [weak self] in self?.persistShareStyle() }))
            }
        }

        private func refreshGiftRecords() {
            giftFilter = ContentFilter.current
            giftRecords = gifts.map { gift in
                .record(["id": .string(String(gift.id)), "ringColor": .string(gift.outer.hex), "inner": .string(gift.inner.hex),
                         "backdrop": .string(CollectibleContent(gift: gift.gift).map { giftImages.backdrop($0) } ?? ""),
                         "ink": .string(gift.ink.hex), "label": .string(gift.gift.title), "model": .string(gift.frame?.key ?? "")])
            }
        }

        private func persistShareStyle() {
            guard let key = shareStyleKey, let style = stagedStyle, canEdit else { return }
            let selected = style.giftId.flatMap(shareGift)
            let record = SharePreferences(kind: style.kind == "emoji" ? 1 : style.kind == "gift" ? 2 : 0, colorId: style.colorId,
                emojiUnicode: style.emoji.map { if case let .text(text) = $0 { return text }; return "" },
                emojiFileIds: style.emoji.map { if case let .custom(id) = $0 { return id }; return 0 },
                giftId: style.giftId, codeRemoveFee: style.removeFee, codeExpires: style.expires,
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
                let backdrop = style.backdropId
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
                        "unicodeReady": .bool(!unicodeEmoji.with(\.isEmpty)), "pending": .bool(pending), "revision": .int(revision)]))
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
                let unicode = engine.stickers.loadedStickerPack(reference: .animatedEmoji, forceActualized: false) |> map { result -> [String: (file: TelegramMediaFile, unicode: String?)] in
                    guard case let .result(_, items, _) = result else { return [:] }
                    return Dictionary(items.compactMap { item -> (String, (file: TelegramMediaFile, unicode: String?))? in
                        guard let key = item.getStringRepresentationsOfIndexKeys().first?.withoutColorizer else { return nil }
                        return (qrStudioNormalizedEmoji(key), (item.file._parse(), key))
                    }, uniquingKeysWith: { _, new in new })
                } |> filter { !$0.isEmpty } |> take(1) |> deliverOnMainQueue
                jobs.add(unicode.start(next: { [weak self] items in
                    guard let self else { return }
                    _ = self.unicodeEmoji.modify { $0.isEmpty ? items : $0 }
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
                    self?.backdropPalettes = items.map {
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
            case let .export(target, link, card):
                export(target, link: link, card: card, window: (call.origin as? PlatformHost)?.hostWindow)
            case let .pan(dx, dy, end): handlePan(dx: dx, dy: dy, ended: end)
            case .refreshPicker:
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.emojiPickers.values.forEach(self.updateAppearance)
                }
            }
        }

        func makeLayers() -> LoomHostedLayerFactory {
            { [weak self] element in
                guard let self else { return nil }
                let name = element.style.image.split(separator: ":", maxSplits: 3)
                switch name.first {
                case "qrStudio.backdrop":
                    guard name.count == 4, let run = Int(name[1]), let content = self.backdropContent(run: run, reveals: name[2] == "1", key: String(name[3])) else { return nil }
                    let layer = SimpleLayer()
                    layer.masksToBounds = true
                    layer.addSublayer(content.layer)
                    return QrStudioHostedLayer(layer) { [weak self] size, scale in
                        guard let self, size.width > 0, size.height > 0 else { return }
                        qrStudioEnsureTopDown(layer)
                        layer.contentsScale = scale
                        if self.modalSize != size {
                            self.modalSize = size
                            self.publish(animated: false)
                        }
                    }
                default: return nil
                }
            }
        }

        private func backdropContent(run: Int, reveals: Bool, key: String) -> QrStudioBackgroundContent? {
            if !reveals {
                for stage in self.stages where stage.run < run { stage.content.setVisible(false) }
                self.stages.removeAll { $0.run < run }
            }
            if let stage = self.stages.first(where: { $0.run == run }) { return stage.content }
            let content: QrStudioBackgroundContent
            switch self.backdrops[key] {
            case let .color(palette): content = QrStudioMeshBackgroundView(palette: palette)
            case let .emoji(files, palette): content = QrStudioEmojiPatternView(context: self.context, files: files, palette: palette)
            case let .gift(gift): content = QrStudioGiftPatternView(context: self.context, gift: gift)
            case nil: return nil
            }
            self.stages.append((run, content))
            self.updateStages()
            content.setVisible(self.isVisible)
            if reveals { content.beginReveal(at: QrStudioClock.now) }
            return content
        }

        private var cardFrame: CGRect { QrStudioPage.card(on: self.modalSize, showsUsername: !(self.peer.addressName ?? "").isEmpty) }

        private func updateStages() {
            let size = self.modalSize, card = self.cardFrame, ink = self.activeInk.platformColor
            qrStudioNoActions {
                for stage in self.stages { stage.content.layer.frame = CGRect(origin: .zero, size: size) }
            }
            for stage in self.stages {
                stage.content.update(size: size, revealCenter: CGPoint(x: card.midX, y: card.midY))
                (stage.content as? QrStudioEmojiPatternView)?.templateTintColor = ink
            }
        }

        func makeMedia() -> LoomNativeControlFactory {
            { [weak self] element, _ in
                let prefix = "qrStudio.emojiPicker:"
                guard let self, element.style.image.hasPrefix(prefix) else { return nil }
                return self.emojiPickerControl(isDark: element.style.image.dropFirst(prefix.count) == "true")
            }
        }

        func swatch(_ id: Int32?, side: Int) -> LoomPixelImage? {
            guard let palette = self.backdropPalettes.first(where: { $0.id == id }) else { return nil }
            var pixels = qrStudioSwatchPixels(colors: palette.colors, side: side)
            for start in stride(from: 0, to: pixels.count, by: 4) { pixels.swapAt(start, start + 2) }
            return LoomBitmap.image(pixels, width: side, height: side, bytesPerRow: side * 4, space: LoomRasterSpace.sRGB)
        }

        private static func emojiPresentation(isDark: Bool) -> TelegramPresentationTheme {
            if theme.colors.isDark == isDark { return theme }
            return isDark ? darkAppearance : theme.withUpdatedColors(dayClassicPalette)
        }

        private func emojiPickerControl(isDark: Bool) -> LoomNativeControl? {
            guard let slot = self.emojiPicker(isDark: isDark) else { return nil }
            let control = LoomHostedControl(slot.picker.controller.view)
            slot.control = control
            syncEmojiPickers()
            DispatchQueue.main.async { [weak self, weak slot] in
                if let self, let slot { self.updateAppearance(slot) }
            }
            return control
        }

        private func emojiPicker(isDark: Bool) -> QrStudioEmojiPickerSlot? {
            if let existing = self.emojiPickers[isDark] { return existing }
            let emojiFilter: (String) -> Bool = { [unicodeEmoji] emoji in unicodeEmoji.with { $0.isEmpty || qrStudioEmoji(emoji, in: $0) != nil } }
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
            let selection = stagedStyle?.placeholder == true ? [] : resolvedEmoji.map { $0.unicode.map(LoomShareStyle.Symbol.text) ?? .custom($0.file.fileId.id) }
            guard let slot = self.emojiPickers[self.panelIsDark], slot.control != nil, slot.applied != selection else { return }
            slot.applied = selection
            slot.picker.select(selection)
        }

        func setScreen(_ screen: LoomScreenController?) {
            self.screen = screen
            let visible = screen != nil
            guard self.isVisible != visible else { return }
            self.isVisible = visible
            for stage in self.stages { stage.content.setVisible(visible) }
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
            (screen.libraries, screen.media, screen.layers, screen.images) = (libraries, makeMedia(), makeLayers(), giftImages)
            let phone: String? = if case let .user(user) = peer { user.phone ?? "" } else { nil }
            let channel: String? = if case .channel = peer { String(peer.id.id._internalGetInt64Value()) } else { nil }
            screen.state.merge(["sharePeer": .string(String(peer.id.toInt64())), "ownCard": .bool(peer.id == context.peerId),
                "editable": .bool(canEdit), "address": .string(peer.addressName ?? ""),
                "phone": phone.map(Value.string) ?? .null, "channelNumber": channel.map(Value.string) ?? .null]) { $1 }
        }

        public func close() {
            setScreen(nil)
        }

        private func installTiltMonitor() {
            guard self.tiltMonitor == nil else { return }
            self.tiltMonitor = Platform.current.input.monitorLocal(mask: QrStudioPage.pointerEvents) { [weak self] event in
                guard let self, let host: PlatformHost = self.screen?.platformView, let window = host.hostWindow, event.hostWindow === window else { return event }
                let point = host.point(event.locationInWindow, fromHost: nil), bounds = host.bounds
                self.page.point(at: event.kind == .mouseExited ? nil : CGPoint(x: point.x - bounds.minX, y: point.y - bounds.minY), in: bounds.size)
                return event
            }
        }

        private func removeTiltMonitor() {
            if let monitor = self.tiltMonitor { monitor.cancel(); self.tiltMonitor = nil }
            self.page.point(at: nil, in: .zero)
        }

        private func handlePan(dx: Double, dy: Double, ended: Bool) {
            self.page.drag(dx: dx, dy: dy, ended: ended, at: QrStudioClock.now)
            self.updateDisplayLink()
        }

        private func updateDisplayLink() {
            guard self.isVisible else {
                self.displayLink?.invalidate()
                self.displayLink = nil
                return
            }
            let isFullRate = self.page.isActive || self.stages.last?.content.wantsFullFrameRate == true
            guard self.displayLink == nil || self.displayLinkIsFullRate != isFullRate else { return }
            self.displayLink?.invalidate()
            self.displayLinkIsFullRate = isFullRate
            self.displayLink = LoomScreenFrames.shared.link(maxFps: isFullRate ? 60 : 30, { [weak self] _ in
                guard let self else { return }
                let time = QrStudioClock.now
                self.page.frame(at: time, in: self.modalSize)
                for stage in self.stages { stage.content.tick(time: time, page: self.page) }
                self.updateDisplayLink()
            })
        }

        private func unicodeEmojiItem(_ emoji: String) -> (file: TelegramMediaFile, unicode: String?)? {
            self.unicodeEmoji.with { qrStudioEmoji(emoji, in: $0) }
        }

        private func showToast(_ kind: String) {
            if let send = self.sendEvent { send("showToast", [.string(kind)]) } else { self.pendingToast = kind }
        }

        private func exportScene(_ card: LoomRecord, scale: CGFloat, completion: @escaping (QrStudioExportScene?) -> Void) -> Disposable {
            let screenSize = self.modalSize, screenCard = self.cardFrame
            let backdrop = self.activeBackdrop, ink = self.activeInk.platformColor
            let logo = CGFloat(card["logo"]?.asDouble ?? 0.0), scene = MetaDisposable()
            let plane: Signal<LoomPixelImage?, NoError> = logo > 0.0 ? qrStudioDecodeExportPlaneSignal(pixelSide: Int(ceil((logo + 8.0) * scale * 1.5))) |> deliverOnMainQueue : .single(nil)
            let decode = plane.start(next: { [weak self] plane in
                guard let self, let picture = qrStudioCardImage(card, height: screenCard.height, plane: plane, scale: scale * 1.5) else { return completion(nil) }
                func frame(_ file: TelegramMediaFile, _ side: CGFloat, _ tint: PlatformColor? = nil) -> Signal<LoomPixelImage?, NoError> {
                    qrStudioDecodeExportSticker(context: self.context, file: file, pixelSide: Int(side * scale), tint: tint, firstFrameOnly: true) |> map { $0?.frames.first }
                }
                let (colors, isGift, stickers): ([QrStudioColor], Bool, [Signal<LoomPixelImage?, NoError>]) = switch backdrop {
                case let .color(palette): (palette.colors, false, [])
                case let .emoji(files, palette): (palette.colors, false, files.map { frame($0, 56.0, $0.isCustomTemplateEmoji ? ink : nil) })
                case let .gift(gift): ([gift.inner, gift.outer], true, [frame(gift.pattern, 28.0, gift.patternColor.platformColor.withAlphaComponent(0.42)), frame(gift.model, 94.0)])
                }
                scene.set((combineLatest(stickers) |> take(1) |> deliverOnMainQueue).start(next: {
                    completion(QrStudioExportScene(colors: colors, isGift: isGift, stickers: $0, card: picture, screenSize: screenSize, screenCard: screenCard))
                }))
            })
            return ActionDisposable { decode.dispose(); scene.dispose() }
        }

        private func export(_ target: LoomCardCommand.Destination, link: String, card: LoomRecord, window: PlatformWindow?) {
            let window = window ?? self.screen?.platformView?.hostWindow ?? self.context.hostWindow
            let (size, scale) = target == .share ? (self.modalSize, max(1.0, window.backingScaleFactor)) : QrStudioExport.story
            guard LoomRuntimeLimits.bitmap(width: size.width, height: size.height, scale: scale, rounding: .toNearestOrAwayFromZero) != nil,
                  LoomRuntimeLimits.bitmap(width: 300, height: self.cardFrame.height, scale: scale * 1.5) != nil else { return self.showToast("somethingWentWrong") }
            let presentation = self.analyticsContext.beginPresentation()
            let finish: (LoomPixelImage?) -> Void = { [weak self, weak window] image in
                withExtendedLifetime(presentation) {
                    guard let self, target == .copy || window != nil else { return }
                    self.deliver(image, to: target, link: link, window: window)
                }
            }
            self.exportTask.set(self.exportScene(card, scale: scale) { scene in
                guard let scene else { return finish(nil) }
                let picture = deferred { Signal<LoomPixelImage?, NoError>.single(qrStudioExportImage(scene, size: size, scale: scale)) }
                _ = (picture |> runOn(.concurrentDefaultQueue()) |> deliverOnMainQueue).start(next: finish)
            })
        }

        private func deliver(_ image: LoomPixelImage?, to target: LoomCardCommand.Destination, link: String, window: PlatformWindow?) {
            if target == .copy, let image {
                Platform.current.pasteboard.write(fileURLs: [], images: [PlatformImage(image)])
                return self.showToast("imageCopied")
            }
            guard let window, let picture = image.flatMap({ Platform.current.jpegData($0, quality: 0.92) }) else { return self.showToast("somethingWentWrong") }
            if target == .share { return ShareImage.present(picture, link: link, context: self.context, window: window) }
            FeatureFilePanelsHooks.savePanel(.data(picture), as: "qr-code.jpg", for: window, analyticsContext: self.analyticsContext, completion: { [weak self] path in
                if let path, !FileManager.default.fileExists(atPath: path) { self?.showToast("somethingWentWrong") }
            })
        }

        private static func paletteRecords(_ items: [QrStudioPalette]) -> LoomApp.Value {
            .list(items.map { ["id": .int(Int($0.id)), "colors": .list($0.colors.map { .string($0.hex) }), "ink": .string($0.ink.hex)] })
        }

        private func publish(animated: Bool) {
            let size = self.modalSize
            let backdrop = self.activeBackdrop
            if self.stagedStyle != nil {
                if self.scene?.key != backdrop.key {
                    self.scene = (backdrop.key, animated && self.isRevealed)
                } else if case let .emoji(files, _) = backdrop, let content = self.stages.last?.content as? QrStudioEmojiPatternView {
                    content.updateFiles(files, at: QrStudioClock.now)
                }
                self.backdrops[backdrop.key] = backdrop
                self.updateStages()
            }

            self.syncEmojiPickers()

            self.statePromise.set(.record([
                "screenHeight": .double(Double(size.height)),
                "panelIsDark": .bool(self.panelIsDark),
                "palettes": Self.paletteRecords(self.backdropPalettes),
                "profilePalettes": Self.paletteRecords(self.profilePalettes),
                "gifts": .list(giftRecords),
                "stillGifts": .bool(context.isLite(.stickers)),
                "plane": .string(self.plane?.key ?? ""),
                "backdrop": self.scene.map { .record(["key": .string($0.key), "animated": .bool($0.animates)]) } ?? .null,
                "revealTime": .double(Double(LoomSkinHost.token("qrReveal", screen: "qr.motion") ?? 900) / 1000.0),
            ]))
            self.updateDisplayLink()
        }
    }

    private final class QrStudioImageSource: LoomImageSource {
        private static let prefix = "qrStudio:palette:b:"
        private weak var session: Session?
        private var cache: [String: LoomPixelImage] = [:]

        init(session: Session) { self.session = session }
        func handles(_ name: String) -> Bool { name.hasPrefix(Self.prefix) }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (_ image: LoomPixelImage?, _ animated: Bool) -> Void) -> LoomImageRequest? {
            let cacheKey = "\(name)@\(Int((scale * 10).rounded()))"
            if let cached = self.cache[cacheKey] {
                update(cached, false)
                return nil
            }
            let image = self.session?.swatch(Int32(name.dropFirst(Self.prefix.count)), side: Int(48.0 * max(1.0, scale)))
            if let image { self.cache[cacheKey] = image }
            update(image, false)
            return nil
        }
    }

    private final class QrStudioHostedLayer: LoomSlotLayer {
        let nativeContent: LoomHostLayer
        private let onUpdate: (CGSize, CGFloat) -> Void

        init(_ nativeContent: LoomHostLayer, onUpdate: @escaping (CGSize, CGFloat) -> Void) {
            self.nativeContent = nativeContent
            self.onUpdate = onUpdate
        }

        func updateSlot(_ slot: any LoomMediaSlot, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) { self.onUpdate(size, scale) }
    }
}
