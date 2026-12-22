import AppAnalytics
import Cocoa
import ColorPalette
import CoreGraphics
import InlineStickerLayer
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import QuartzCore
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import LoomAppKit; import Colors; import FoundationUtils
import ThemeSettings
import LoomTelegramAPI

public extension AppAction where Input == (String, String, NSWindow), Output == Void {
    static var qrStudioShareImage: Self { .init("qrStudio.shareImage") }
}

public extension AppAction where Input == TelegramMediaFile, Output == CGImage? {
    static var qrStudioCachedPatternGlyph: Self { .init("qrStudio.cachedPatternGlyph") }
}

public extension AppAction where Input == TelegramMediaFile, Output == Signal<CGImage, NoError> {
    static var qrStudioLoadPatternGlyph: Self { .init("qrStudio.loadPatternGlyph") }
}

public extension AppAction where Input == Void, Output == (images: LoomImageSource, backdrop: (StarGift.UniqueGift, CGFloat) -> String?) {
    static var qrStudioGiftImages: Self { .init("qrStudio.giftImages") }
}

public extension AppAction where Input == Wallpaper, Output == Signal<Wallpaper, NoError> {
    static var qrStudioMoveWallpaperToCache: Self { .init("qrStudio.moveWallpaperToCache") }
}

public extension AppAction where Input == PeerId, Output == Signal<(EnginePeer, Bool, Bool)?, NoError> {
    static var shareTarget: Self { .init("share.target") }
}

public extension AppAction where Input == TelegramMediaFile, Output == Signal<String?, NoError> {
    static var stickerResourcePath: Self { .init("media.stickerResourcePath") }
}

public func showQrStudio(context: any AccountContextProtocol, peerId: PeerId, morphSource: (() -> NSView?)? = nil, analyticsContext: AnalyticsContext? = nil) {
    let window = context.window
    guard !QrCard.isPresented(in: window) else { return }
    let restricted = (analyticsContext ?? Analytics.shared.unresolvedContext()).restricting(peerId: peerId)
    let presentation = restricted.beginPresentation()
    guard let target = AppActions.perform(.shareTarget, context, peerId) else { return }
    _ = (target |> deliverOnMainQueue).start(next: { target in
        defer { withExtendedLifetime(presentation) {} }
        guard let (peer, temporary, editable) = target, !QrCard.isPresented(in: window),
              let controller = LoomScreens.modal("qr.studio", context: context, state: ["contactOnly": .bool(temporary), "allowsEditing": .bool(editable)], native: ["peer": peer, "analyticsContext": restricted]) else { return }
        controller.modalLoad()
        controller.analyticsContext = restricted
        let onDeinit = controller.onDeinit
        controller.onDeinit = { onDeinit?(); presentation.end() }
        _ = LoomModalMorphContext.withSource(morphSource ?? LoomModalMorphContext.current) { LoomScreens.present(controller, for: window) }
    })
}

func qrStudioNormalizedEmoji(_ emoji: String, removingSkinTone: Bool = false) -> String {
    String(String.UnicodeScalarView(emoji.unicodeScalars.filter {
        $0.value != 0xFE0F && $0.value != 0xFE0E && (!removingSkinTone || !(0x1F3FB ... 0x1F3FF).contains($0.value))
    }))
}

private func qrStudioRGB(_ value: Int32) -> UInt32 { UInt32(bitPattern: value) & 0xffffff }
func qrStudioHex(_ color: QrStudioColor) -> String { String(format: "#%06x", color.rgb) }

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

public extension AppAction where Input == (TelegramPresentationTheme, (String) -> Bool, (TelegramMediaFile?, String?) -> Void), Output == QrStudioEmojiPicker? {
    static var qrStudioMakeEmojiPicker: Self { .init("qrStudio.makeEmojiPicker") }
}

private final class QrStudioEmojiPickerSlot {
    enum Appearance { case initial, appeared, disappeared }

    let picker: QrStudioEmojiPicker
    var appearance: Appearance = .initial
    var isReady = false
    var appliedFileIds: [Int64: Int]?
    var appliedUnicode: [String: Int]?
    weak var control: LoomNativeControl?
    let readyDisposable = MetaDisposable()

    init(picker: QrStudioEmojiPicker) { self.picker = picker }
    deinit { self.readyDisposable.dispose() }
}

private func qrStudioParsePaletteKey(_ key: String) -> QrStudioPaletteId? {
    guard let value = Int32(key.dropFirst(2)) else { return nil }
    if key.hasPrefix("b:") { return .backdrop(value) }
    return key.hasPrefix("c:") ? .color(value) : nil
}

public enum QrCard {
    static func isPresented(in window: Window) -> Bool {
        LoomModals.controllers(in: window).contains { ($0 as? LoomScreenModal)?.screen.screenId == "qr.studio" }
    }

    public static func register() {
        LoomScreenRegistry.registerScreen("qr.studio", bundle: .module, requiresAccount: true, make: configuration)
    }

    static func configuration(_ environment: LoomUIEnvironment, _ args: LoomScreenArguments) -> LoomScreenConfiguration? {
        guard let context = args.context, let peer: EnginePeer = args.native("peer") else { return nil }
        let session = Session(context: context, peer: peer, temporary: args.state["contactOnly"]?.isTruthy == true,
            editable: args.state["allowsEditing"]?.isTruthy == true, analyticsContext: args.native("analyticsContext") ?? Analytics.shared.unresolvedContext())
        let libraries = LoomLibraries([LoomTelegramLibraries.app])
        LoomCardCommand.install(libraries, surface: session)
        let phone: String? = if case let .user(user) = peer { user.phone ?? "" } else { nil }
        let channel: String? = if case .channel = peer { String(peer.id.id._internalGetInt64Value()) } else { nil }
        return LoomScreenConfiguration(
            state: ["sharePeer": .string(String(peer.id.toInt64())), "ownCard": .bool(peer.id == context.peerId),
                    "editable": .bool(session.canEdit), "address": .string(peer.addressName ?? ""),
                    "phone": phone.map(Value.string) ?? .null, "channelNumber": channel.map(Value.string) ?? .null],
            libraries: libraries, media: session.makeMedia(), layers: session.makeLayers(), images: QrStudioImageSource(session: session),
            hostTextRegistry: session.hostText, onClose: session.handleDisappear,
            configure: { _ = ($0 as? LoomScreenModal)?.screen.hostObject("shareArtwork") { session } }
        )
    }

    public final class Session: LoomCardSurface {
        private enum TaskKey { case export, appearance }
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
        private let availableEmoji = Atomic<Set<String>?>(value: nil)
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
        private var tilt = SIMD2<Double>(0.0, 0.0)
        private var tiltTarget = SIMD2<Double>(0.0, 0.0)
        private var displayLink: LoomFrameLink?
        private var displayLinkIsFullRate = false
        private var isVisible = false
        private var tiltMonitor: PlatformObservation?

        private var dragLast: (dx: Double, dy: Double, time: Double)?
        private var dragVelocity = CGSize.zero

        private var isLookLoaded = false
        private var customEmojiFiles: [Int64: TelegramMediaFile] = [:]
        private var unicodeEmojiFiles: [String: TelegramMediaFile] = [:]
        private var unicodeEmojiKeys: [String: String] = [:]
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
            for task in self.tasks.values { task.dispose() }
        }

        let canEdit: Bool
        public typealias Gift = (StarGift.UniqueGift, StarGiftReference?)
        public var artwork: (PeerId, Bool, () -> Bool,
            (LoomShareStyle, [Gift], [TelegramShareThemeBackdrop], [Int64: TelegramMediaFile], [String: StickerPackItem]) -> Void) {
            (peer.id, canEdit, { self.context.isPremium }, render)
        }

        private func render(_ style: LoomShareStyle, _ gifts: [Gift], _ colors: [TelegramShareThemeBackdrop],
                            _ files: [Int64: TelegramMediaFile], _ unicode: [String: StickerPackItem]) {
            if !didApplyCodeSettings {
                didApplyCodeSettings = true
                codeState.removeFee = style.removeFee
                codeState.expires = style.expires
                if style.removeFee {
                    codeState.issuedAt = QrStudioClock.now
                    codeState.pourFrom = 0
                }
            }
            if unicodeEmojiFiles.isEmpty && !unicode.isEmpty {
                unicodeEmojiFiles = unicode.mapValues { $0.file._parse() }
                unicodeEmojiKeys = Dictionary(unicode.keys.map { (qrStudioNormalizedEmoji($0), $0) }, uniquingKeysWith: { _, latest in latest })
                _ = availableEmoji.swap(Set(unicodeEmojiKeys.keys))
            }
            look.backdrops = colors.map {
                .backdrop(id: $0.id, center: qrStudioRGB($0.centerColor), edge: qrStudioRGB($0.edgeColor), pattern: qrStudioRGB($0.patternColor), text: qrStudioRGB($0.textColor))
            }
            look.gifts = gifts.compactMap { qrStudioGift($0.0, reference: $0.1) }
            look.giftId = style.giftId
            look.colorId = style.colorId
            look.backdropId = style.backdropId
            look.themeId = style.themeId
            look.kind = .init(name: style.kind)
            look.emoji = style.emoji.compactMap { symbol in
                switch symbol {
                case let .text(text): return unicodeEmojiItem(text)
                case let .custom(id):
                    guard let file = customEmojiFiles[id] ?? files[id], !canEdit || context.isPremium || !file.isPremiumEmoji else { return nil }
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

        public func observe(_ call: LoomCall, _ emit: @escaping (Value) -> Void) -> () -> Void {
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

        public func badge(_ emit: @escaping (Value) -> Void) -> () -> Void {
            pillPromise.get().start(next: emit).dispose
        }

        public func apply(_ command: LoomCardCommand, _ call: LoomCall) {
            switch command {
            case let .export(target):
                let window = (call.origin as? LoomView)?.window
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
                    return QrStudioHostedLayer(layer: self.stage.layer) { [weak self] layer, size, scale, _ in
                        guard let self, size.width > 0, size.height > 0 else { return }
                        qrStudioEnsureTopDown(layer)
                        layer.contentsScale = scale
                        if self.modalSize != size {
                            self.modalSize = size
                            self.publish(animated: false)
                        }
                    }
                case "qrStudio.code":
                    return QrStudioHostedLayer(layer: self.codeView.layer) { layer, _, scale, _ in
                        qrStudioEnsureTopDown(layer)
                        layer.contentsScale = scale
                    }
                case "qrStudio.noGifts":
                    return QrStudioNoGiftsLayer()
                case "qrStudio.pillEffects":
                    let root = qrStudioMakeRootLayer(masksToBounds: false)
                    self.pillEffects.attach(to: root)
                    return QrStudioHostedLayer(layer: root) { [weak self] layer, size, scale, content in
                        guard let self else { return }
                        self.pillEffects.attach(to: layer)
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
            guard let id = qrStudioParsePaletteKey(key) else { return nil }
            return self.look.backdrops.first { $0.id == id } ?? self.look.palettes.first { $0.id == id }
        }

        private static func emojiPresentation(isDark: Bool) -> TelegramPresentationTheme {
            if theme.colors.isDark == isDark { return theme }
            return isDark ? TelegramThemeHooks.shared.darkAppearance() : theme.withUpdatedColors(dayClassicPalette)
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
                availableEmoji.with { keys in
                    guard let keys else { return true }
                    return keys.contains(qrStudioNormalizedEmoji(emoji)) || keys.contains(qrStudioNormalizedEmoji(emoji, removingSkinTone: true))
                }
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
            let selected = self.isEmojiPlaceholder ? [] : self.look.emoji
            var fileIds: [Int64: Int] = [:]
            var unicode: [String: Int] = [:]
            for (i, item) in selected.enumerated() {
                if let value = item.unicode {
                    let stripped = String(String.UnicodeScalarView(value.unicodeScalars.filter { $0.value != 0xFE0F }))
                    for variant in [value, stripped, stripped + "\u{FE0F}"] where unicode[variant] == nil { unicode[variant] = i + 1 }
                } else {
                    fileIds[item.id] = i + 1
                }
            }
            guard let slot = self.emojiPickers[self.panelIsDark], slot.control != nil else { return }
            if slot.appliedFileIds != fileIds || slot.appliedUnicode != unicode {
                slot.appliedFileIds = fileIds
                slot.appliedUnicode = unicode
                slot.picker.setSelected(fileIds, unicode)
            }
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

        func handleDisappear() {
            self.pillEffects.close()
            setScreen(nil)
        }

        private func installTiltMonitor() {
            guard self.tiltMonitor == nil else { return }
            self.tiltMonitor = Platform.current.input.monitorLocal(matching: [.mouseMoved, .mouseExited]) { [weak self] event in
                guard let self, let view = self.screen?.loomView, let window = view.window, event.window === window else { return event }
                let point = event.type == .mouseExited ? CGPoint(x: -1, y: -1) : view.convert(event.locationInWindow, from: nil)
                if event.type != .mouseExited, view.bounds.contains(point) {
                    let x = Double(max(-1.0, min(1.0, (point.x - view.bounds.midX) / max(1.0, view.bounds.width * 0.5))))
                    let y = Double(max(-1.0, min(1.0, (point.y - view.bounds.midY) / max(1.0, view.bounds.height * 0.5))))
                    self.tiltTarget = SIMD2(y * 0.35, x * 0.35)
                } else {
                    self.tiltTarget = SIMD2(0.0, 0.0)
                }
                return event
            }
        }

        private func removeTiltMonitor() {
            if let monitor = self.tiltMonitor { monitor.cancel(); self.tiltMonitor = nil }
            self.tiltTarget = SIMD2(0.0, 0.0)
        }

        private func handlePan(dx: Double, dy: Double, ended: Bool) {
            let time = QrStudioClock.now, translation = CGSize(width: dx, height: dy)
            if let last = self.dragLast {
                if time > last.time {
                    let dt = CGFloat(time - last.time)
                    self.dragVelocity = CGSize(width: CGFloat(dx - last.dx) / dt, height: CGFloat(dy - last.dy) / dt)
                }
            } else {
                self.dragVelocity = .zero
                self.pan.begin(at: time)
            }
            if ended {
                self.pan.end(translation: translation, velocity: self.dragVelocity, at: time)
                self.dragLast = nil
            } else {
                self.dragLast = (dx, dy, time)
                self.pan.update(translation: translation)
            }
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
                self.tilt += (self.tiltTarget - self.tilt) * 0.08
                self.stage.tick(time: QrStudioClock.now, pan: self.pan, drift: self.drift, tilt: self.tilt)
                self.updateDisplayLink()
            })
        }

        private func unicodeEmojiItem(_ emoji: String) -> QrStudioEmojiItem? {
            for candidate in [qrStudioNormalizedEmoji(emoji), qrStudioNormalizedEmoji(emoji, removingSkinTone: true)] {
                if let key = self.unicodeEmojiKeys[candidate], let file = self.unicodeEmojiFiles[key] {
                    return QrStudioEmojiItem(file: file, unicode: key)
                }
            }
            return nil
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
            let build: (CGImage?) -> Disposable = { [weak self] plane in
                guard let self, let state = self.cardState, let cardImage = qrStudioCardImage(state: state, code: self.codeView.code, plane: plane ?? self.codeView.planeImage, scale: canvas.scale * 1.5) else {
                    completion(nil)
                    return EmptyDisposable
                }
                let screenSize = self.modalSize
                let centerY = QrStudioCardMetrics.cardCenterY(screenHeight: screenSize.height, showsUsername: state.username != nil)
                let screenCard = CGRect(x: (screenSize.width - state.size.width) * 0.5, y: centerY - state.size.height * 0.5, width: state.size.width, height: state.size.height)
                let backdrop = self.look.backdrop
                let isLight = backdrop.isLight
                let ink = self.look.ink.nsColor
                func finish(_ bg: QrStudioExportScene.Background) {
                    completion(QrStudioExportScene(background: bg, card: cardImage, screenSize: screenSize, screenCard: screenCard, isLight: isLight))
                }
                switch backdrop {
                case let .color(palette):
                    finish(.mesh(palette.colors))
                    return EmptyDisposable
                case .theme:
                    var snapshot: CGImage?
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
                    let symbol = qrStudioDecodeExportSticker(context: self.context, file: gift.pattern, pixelSide: Int(28.0 * canvas.scale), tint: gift.patternColor.nsColor.withAlphaComponent(0.42), firstFrameOnly: true)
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

        private func exportImage(canvas: QrStudioExportCanvas, window: NSWindow? = nil, _ onImage: @escaping (Session, CGImage) -> Void) {
            let requiresWindow = window != nil
            let presentation = self.analyticsContext.beginPresentation()
            self.setTask(.export, self.makeExportScene(canvas: canvas, completion: { [weak self, weak window] scene in
                guard let scene else {
                    withExtendedLifetime(presentation) {
                        if let self, !requiresWindow || window != nil { self.showToast("somethingWentWrong") }
                    }
                    return
                }
                let signal = Signal<CGImage?, NoError> { subscriber in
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

        private func resolvedWindow(_ window: NSWindow?) -> NSWindow {
            window ?? self.screen?.loomView?.window ?? self.context.window
        }

        private func shareImage(window: NSWindow?) {
            let targetWindow = self.resolvedWindow(window)
            let link = self.link
            let canvas = QrStudioExportCanvas.screen(size: self.modalSize, scale: max(1.0, targetWindow.backingScaleFactor))
            self.exportImage(canvas: canvas, window: targetWindow) { [weak targetWindow] session, image in
                guard let targetWindow else { return }
                guard let url = qrStudioWriteTemporaryImage(image, name: "qr-code-\(UInt32.random(in: 0 ... UInt32.max)).jpg") else {
                    session.showToast("somethingWentWrong")
                    return
                }
                AppActions.perform(.qrStudioShareImage, session.context, (url.path, link, targetWindow))
            }
        }

        private func saveImage(window: NSWindow?) {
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
            let text = label?.hostText(color: ink.nsColor)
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
            let transition: ContainedViewLayoutTransition = (animated && self.isRevealed) ? .animated(duration: 0.45, curve: .easeInEaseOut) : .immediate
            let backdrop = self.look.backdrop
            let ink = self.look.ink
            var resolvedLink = self.link
            if resolvedLink.isEmpty && self.temporary { resolvedLink = self.placeholderContactLink }
            let username = self.peer.addressName.flatMap { $0.isEmpty ? nil : $0 }

            let cardCenter = CGPoint(x: size.width * 0.5, y: QrStudioCardMetrics.cardCenterY(screenHeight: size.height, showsUsername: username != nil))
            if self.isLookLoaded {
                self.stage.update(backdrop: backdrop, size: size, revealCenter: cardCenter, animated: animated && self.isRevealed)
                let inkColor = ink.nsColor
                self.stage.forEachContent { ($0 as? QrStudioEmojiPatternView)?.templateTintColor = inkColor }
            }

            let fillColors: [QrStudioColor]? = if case let .theme(themeItem) = backdrop, !themeItem.colors.isEmpty { themeItem.colors } else { nil }
            let cardSize = CGSize(width: QrStudioCardMetrics.width, height: QrStudioCardMetrics.height(showsUsername: username != nil))
            let bounceToken = backdrop.signature + resolvedLink
            if let lastBounceToken = self.lastBounceToken, lastBounceToken != bounceToken, transition.isAnimated {
                self.cardBounce += 1
            }
            self.lastBounceToken = bounceToken
            self.codeView.apply(link: resolvedLink, ink: ink, fillColors: fillColors, cardSize: cardSize, transition: transition)
            let usernameLabel = username.map { QrStudioUsernameLabel.make(username: $0, cardSize: cardSize) }
            self.cardState = QrStudioCardState(size: cardSize, ink: ink, fillColors: fillColors, username: usernameLabel)
            let usernameText = self.registerUsername(label: usernameLabel, ink: ink)
            let fillHex = (fillColors.map(qrStudioCardGradientColors) ?? []).map(qrStudioHex)

            self.publishPill()
            self.syncEmojiPickers()

            let glassBase = backdrop.glassBase
            let themes: [Value] = self.look.themes.map { item in
                .record(["id": .string(item.id), "colors": .list(item.colors.map { .string(qrStudioHex($0)) })])
            }
            let palettes: [Value] = self.look.backdrops.compactMap { palette in
                guard case let .backdrop(value) = palette.id else { return nil }
                return .record(["id": .int(Int(value)), "colors": .list(palette.colors.map { .string(qrStudioHex($0)) })])
            }
            let gifts: [Value] = self.look.gifts.map { gift in
                .record(["id": .string(String(gift.id)), "ringColor": .string(qrStudioHex(gift.outer)), "label": .string(gift.gift.title)])
            }

            var state: [String: Value] = [
                "ready": .bool(self.isRevealed),
                "canEdit": .bool(self.canEdit),
                "temporary": .bool(self.temporary),
                "username": .string(username ?? ""),
                "screenHeight": .double(Double(size.height)),
                "baseColor": .string(qrStudioHex(backdrop.baseColor)),
                "isLight": .bool(backdrop.isLight),
                "ink": .string(qrStudioHex(ink)),
                "glassBase": .list([.double(Double(glassBase.r)), .double(Double(glassBase.g)), .double(Double(glassBase.b))]),
                "panelIsDark": .bool(self.panelIsDark),
                "cardBounce": .int(self.cardBounce),
                "cardAnimates": .bool(transition.isAnimated),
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
        private var cache: [String: CGImage] = [:]
        private lazy var giftImages = session.flatMap { AppActions.perform(.qrStudioGiftImages, $0.context) }

        init(session: Session) { self.session = session }
        func handles(_ name: String) -> Bool { name.hasPrefix("qrStudio:") }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (_ image: CGImage?, _ animated: Bool) -> Void) -> LoomImageRequest? {
            if let gift = session?.gift(for: name, prefix: "qrStudio:giftBg:"), let giftImages, let backdrop = giftImages.backdrop(gift.gift, size.height) {
                return giftImages.images.loadImage(backdrop, size: size, scale: scale, update: update)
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

        private func render(name: String, scale: CGFloat) -> CGImage? {
            let suffix = name.dropFirst("qrStudio:".count)
            guard suffix.hasPrefix("palette:") else { return nil }
            return self.session?.palette(for: String(suffix.dropFirst("palette:".count))).flatMap { palette in
                let side = Int(48.0 * scale)
                return qrStudioPixelsImage(qrStudioSwatchPixels(colors: palette.colors, side: side), width: side, height: side, premultipliedAlpha: true)
            }
        }
    }

    private final class QrStudioHostedLayer: LoomHostedLayer {
        let layer: CALayer
        private let onUpdate: (CALayer, CGSize, CGFloat, Value) -> Void

        init(layer: CALayer, onUpdate: @escaping (CALayer, CGSize, CGFloat, Value) -> Void) {
            self.layer = layer
            self.onUpdate = onUpdate
        }

        func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) { self.onUpdate(self.layer, size, scale, element.style.embedState) }
    }
}
