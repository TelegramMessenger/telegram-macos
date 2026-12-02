import AppAnalytics
import Cocoa
import ColorPalette
import CoreGraphics
import Foundation
import InlineStickerLayer
import InputDataUI
import LocalAnimations
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import QuartzCore
import SwiftSignalKit
import TelegramContext
import DiceCache
import TelegramCore
import TelegramMedia
import TelegramTheme
import TGUIKit
import UniqueGiftBackground

func qrStudioNormalizedEmoji(_ emoji: String, removingSkinTone: Bool = false) -> String {
    return String(String.UnicodeScalarView(emoji.unicodeScalars.filter { scalar in
        if scalar.value == 0xFE0F || scalar.value == 0xFE0E {
            return false
        }
        if removingSkinTone, (0x1F3FB ... 0x1F3FF).contains(scalar.value) {
            return false
        }
        return true
    }))
}

private func qrStudioLookDefaultsKey(accountPeerId: PeerId, peerId: PeerId) -> String {
    if accountPeerId == peerId {
        return "qrStudioLook_\(peerId.toInt64())"
    }
    return "qrStudioLook_\(accountPeerId.toInt64())_\(peerId.toInt64())"
}

private func qrStudioLoadSettings(accountPeerId: PeerId, peerId: PeerId) -> QrStudioLookSettings? {
    guard let data = UserDefaults.standard.data(forKey: qrStudioLookDefaultsKey(accountPeerId: accountPeerId, peerId: peerId)) else {
        return nil
    }
    return try? JSONDecoder().decode(QrStudioLookSettings.self, from: data)
}

private func qrStudioStoreSettings(_ settings: QrStudioLookSettings, accountPeerId: PeerId, peerId: PeerId) {
    if let data = try? JSONEncoder().encode(settings) {
        UserDefaults.standard.set(data, forKey: qrStudioLookDefaultsKey(accountPeerId: accountPeerId, peerId: peerId))
    }
}

private func qrStudioGift(_ gift: StarGift.UniqueGift, reference: StarGiftReference?) -> QrStudioGift? {
    var model: TelegramMediaFile?
    var pattern: TelegramMediaFile?
    var colors: (QrStudioColor, QrStudioColor, QrStudioColor, QrStudioColor)?
    for attribute in gift.attributes {
        switch attribute {
        case let .model(_, file, _, _):
            model = file
        case let .pattern(_, file, _):
            pattern = file
        case let .backdrop(_, _, innerColor, outerColor, patternColor, textColor, _):
            func color(_ value: Int32) -> QrStudioColor {
                return QrStudioColor(rgb: UInt32(bitPattern: value) & 0xffffff)
            }
            colors = (color(innerColor), color(outerColor), color(patternColor), color(textColor))
        default:
            break
        }
    }
    guard let model, let pattern, let colors else {
        return nil
    }
    return QrStudioGift(id: gift.id, gift: gift, reference: reference, model: model, pattern: pattern, inner: colors.0, outer: colors.1, patternColor: colors.2, text: colors.3)
}

private func qrStudioProfilePalettes(_ colors: PeerNameColors) -> [QrStudioPalette] {
    let ids = colors.profileDisplayOrder.isEmpty ? colors.profileColors.keys.sorted() : colors.profileDisplayOrder
    return ids.compactMap { id -> QrStudioPalette? in
        guard let value = colors.profileColors[id] else {
            return nil
        }
        return QrStudioPalette.profile(id: id, center: value.main.rgb, edge: (value.secondary ?? value.main).rgb)
    }
}

private func qrStudioHex(_ color: QrStudioColor) -> String {
    String(format: "#%06x", color.rgb)
}

private func qrStudioHex(_ color: NSColor) -> String {
    let c = color.usingColorSpace(.sRGB) ?? color
    let r = Int((min(max(c.redComponent, 0), 1) * 255).rounded())
    let g = Int((min(max(c.greenComponent, 0), 1) * 255).rounded())
    let b = Int((min(max(c.blueComponent, 0), 1) * 255).rounded())
    return String(format: "#%02x%02x%02x", r, g, b)
}

private func qrStudioHexRGBA(_ color: NSColor) -> String {
    let c = color.usingColorSpace(.sRGB) ?? color
    let r = Int((min(max(c.redComponent, 0), 1) * 255).rounded())
    let g = Int((min(max(c.greenComponent, 0), 1) * 255).rounded())
    let b = Int((min(max(c.blueComponent, 0), 1) * 255).rounded())
    let a = Int((min(max(c.alphaComponent, 0), 1) * 255).rounded())
    return String(format: "#%02x%02x%02x%02x", r, g, b, a)
}

private func qrStudioPaletteKey(_ id: QrStudioPaletteId) -> String {
    switch id {
    case let .backdrop(value):
        return "b:\(value)"
    case let .color(value):
        return "c:\(value)"
    }
}

private func qrStudioParsePaletteKey(_ key: String) -> QrStudioPaletteId? {
    if key.hasPrefix("b:"), let value = Int32(key.dropFirst(2)) {
        return .backdrop(value)
    }
    if key.hasPrefix("c:"), let value = Int32(key.dropFirst(2)) {
        return .color(value)
    }
    return nil
}

private func qrStudioChunk<T>(_ items: [T], size: Int) -> [[T]] {
    guard size > 0, !items.isEmpty else { return [] }
    var rows: [[T]] = []
    var index = 0
    while index < items.count {
        let end = min(index + size, items.count)
        rows.append(Array(items[index ..< end]))
        index = end
    }
    return rows
}

struct QrStudioScreen {
    let libraries: LoomLibraries
    let images: LoomImageSource
    let layers: LoomHostedLayerFactory
    let media: LoomNativeControlFactory
    let hostText: LoomHostText
    let meta: [String: Value]
    let onClose: () -> Void
}

enum QrStudioLoomLibrary {
    static func modalHeight(for context: any AccountContextProtocol) -> CGFloat {
        if let contentHeight = context.window.contentView?.frame.height, contentHeight > 0 {
            return min(760, max(560, contentHeight - 80))
        }
        return 740
    }

    static func isPresented(in window: Window) -> Bool {
        activeModalControllers(for: window).contains { ($0 as? LoomModalController)?.screen.screenId == "qr.studio" }
    }

    static func show(context: any AccountContextProtocol, peerId: PeerId, morphSource: (() -> NSView?)?, analyticsContext: AnalyticsContext) {
        let window = context.window
        guard !isPresented(in: window) else {
            return
        }
        let restricted = analyticsContext.restricting(peerId: peerId)
        let presentation = restricted.beginPresentation()
        let _ = (QrStudioPrefetch.shared.makeController(context: context, peerId: peerId, analyticsContext: restricted)
        |> deliverOnMainQueue).start(next: { controller in
            defer { withExtendedLifetime(presentation) {} }
            guard let controller, !isPresented(in: window) else {
                return
            }
            controller.analyticsContext = restricted
            let onDeinit = controller.onDeinit
            controller.onDeinit = {
                onDeinit?()
                presentation.end()
            }
            showModal(with: controller, for: window, morphSource: morphSource)
        })
    }

    static func make(context: any AccountContextProtocol, peer: EnginePeer, temporary: Bool, modalSize: NSSize? = nil, analyticsContext: AnalyticsContext? = nil) -> QrStudioScreen {
        let size = modalSize ?? CGSize(width: 400, height: modalHeight(for: context))
        let session = Session(context: context, peer: peer, temporary: temporary, modalSize: size, analyticsContext: analyticsContext ?? Analytics.shared.unresolvedContext())
        return QrStudioScreen(
            libraries: session.makeLibraries(),
            images: QrStudioImageSource(session: session),
            layers: session.makeLayers(),
            media: session.makeMedia(),
            hostText: session.hostText,
            meta: [
                "width": .double(Double(size.width)),
                "height": .double(Double(size.height)),
            ],
            onClose: {
                session.handleDisappear()
            }
        )
    }

    private struct ToastBanner: Equatable {
        let id: Int
        let icon: String
        let text: String
        let actionTitle: String
        let action: String
    }

    private final class Session {
        let context: any AccountContextProtocol
        let peer: EnginePeer
        let temporary: Bool
        let analyticsContext: AnalyticsContext

        var modalSize: CGSize
        let stage = QrStudioBackgroundStage()
        let codeView = QrStudioCodeView()
        let pillEffects = QrStudioPillEffects()
        let hostText = LoomHostText(limit: 8, keepsTextForRegistration: true)
        private var emojiTab: QrStudioEmojiTabView?
        private weak var hostView: NSView?

        private var look = QrStudioLook()
        private var codeState = QrStudioCodeState()
        private var paidPrice: Int64?
        private var didLoadPaidPrice = false

        private var noPaidToken: ExportedNoPaidMessagesToken?
        private var isRequestingNoPaidToken = false
        private var isRevokingNoPaidToken = false
        private var revokedNoPaidToken: ExportedNoPaidMessagesToken?
        private var temporaryNoPaidToken: ExportedNoPaidMessagesToken?
        private var isRequestingTemporaryNoPaidToken = false
        private var temporaryNoPaidTokenGeneration = 0
        private var lastTemporaryNoPaidTokenRequest: Double = -100.0
        private var didApplyCodeSettings = false

        private var contactToken: ExportedContactToken?
        private var contactTokenGeneration = 0
        private var contactTokenStaleAttempt = 0
        private lazy var placeholderContactLink: String = {
            let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
            return "https://t.me/contact/" + String((0 ..< 32).map { _ in alphabet.randomElement()! })
        }()
        private var didRequestContactToken = false

        private let pan = QrStudioPan()
        private let drift = QrStudioDrift()
        private var tilt = SIMD2<Double>(0.0, 0.0)
        private var tiltTarget = SIMD2<Double>(0.0, 0.0)
        private var displayLink: SharedDisplayLinkDriver.Link?
        private var displayLinkIsFullRate = false
        private var isVisible = false
        private var tiltMonitor: Any?

        private var dragActive = false
        private var dragLast: (dx: Double, dy: Double, time: Double)?
        private var dragVelocity = CGSize.zero

        private var isLookLoaded = false
        private var isSetupComplete = false
        private var rawSettings: QrStudioLookSettings?
        private var customEmojiFiles: [Int64: TelegramMediaFile] = [:]
        private var unicodeEmojiFiles: [String: TelegramMediaFile] = [:]
        private var didLoadUnicodeEmoji = false
        private var resolvedCustomEmojiIds: Set<Int64> = []
        private var unicodeEmojiKeys: [String: String] = [:]
        private var isLookModified = false
        private var syncedServerLook: QrStudioServerLook?
        private var pendingServerLook: QrStudioServerLook?
        private var savedSettings: QrStudioLookSettings?
        private var giftsContext: ProfileGiftsContext?
        private var areGiftsLoaded = false
        private var didReceiveServerLook = false
        private var serverGift: QrStudioGift?
        private var localGift: QrStudioGift?
        private var loadedGifts: [QrStudioGift]?
        private var pinnedGiftId: Int64?
        private var didDecideGiftPin = false
        private var areBackdropsLoaded = false
        private var didPickEmoji = false
        private var isRevealed = false
        private var sheetOpen = false
        private var currentTab: QrStudioLook.Kind?
        private var panelIsDark: Bool = theme.colors.isDark
        private var toast: ToastBanner?
        private var toastSerial = 0
        private var toastDismissItem: DispatchWorkItem?
        private var cardState: QrStudioCardState?
        private var cardBounce = 0
        private var lastBounceToken: String?
        private var usernameSlot = 0
        private var usernameSpanCache: (attributed: NSAttributedString, spans: Value)?
        private var pillSpanCache: [String: (NSAttributedString, Value)] = [:]
        private var pillLastKind = -1
        private var pillLastIsLight = false
        private var pillBump = 0
        private var pillInk = QrStudioColor(0.5, 0.5, 0.5)
        private var pillIsLight = false
        private var emojiPickerRevision = 0
        private var cardRestCenter = CGPoint.zero
        private var cardSize = CGSize.zero

        private let statePromise = ValuePromise<Value>(ignoreRepeated: true)
        private let pillPromise = ValuePromise<Value>(ignoreRepeated: true)
        private var subscribers = 0

        private let lookDisposable = MetaDisposable()
        private let backdropsDisposable = MetaDisposable()
        private let emojiFilesDisposable = MetaDisposable()
        private let customEmojiDisposable = MetaDisposable()
        private let giftsDisposable = MetaDisposable()
        private let privacyDisposable = MetaDisposable()
        private let shareThemeDisposable = MetaDisposable()
        private let noPaidTokenDisposable = MetaDisposable()
        private let temporaryNoPaidTokenDisposable = MetaDisposable()
        private let contactTokenDisposable = MetaDisposable()
        private let saveDisposable = MetaDisposable()
        private let kindDisposable = MetaDisposable()
        private let exportDisposable = MetaDisposable()
        private let appearanceDisposable = MetaDisposable()

        private static let defaultEmoji: [String] = ["❤", "🔥", "🎉"]
        private static let unpinnedGiftCount = 6
        private static let giftsFirstPageSize = 30

        init(context: any AccountContextProtocol, peer: EnginePeer, temporary: Bool, modalSize: CGSize, analyticsContext: AnalyticsContext) {
            self.context = context
            self.peer = peer
            self.temporary = temporary
            self.modalSize = modalSize
            self.analyticsContext = analyticsContext

            self.stage.makeContent = { [weak self] backdrop in
                guard let self else {
                    return QrStudioMeshBackgroundView(palette: QrStudioPalette.fallback)
                }
                switch backdrop {
                case let .color(palette):
                    return QrStudioMeshBackgroundView(palette: palette)
                case let .emoji(items, palette):
                    return QrStudioEmojiPatternView(context: self.context, files: items.map { $0.file }, palette: palette)
                case let .gift(gift):
                    return QrStudioGiftPatternView(context: self.context, gift: gift)
                case let .theme(theme):
                    return QrStudioThemeBackgroundView(context: self.context, theme: theme)
                }
            }
            self.stage.updateContent = { content, backdrop in
                if case let .emoji(items, _) = backdrop, let content = content as? QrStudioEmojiPatternView {
                    content.updateFiles(items.map { $0.file }, at: QrStudioClock.now)
                }
            }
            self.pillEffects.needsNextCode = { [weak self] in
                self?.requestTemporaryNoPaidToken(revoke: false)
            }
            self.pillEffects.clockChanged = { [weak self] in
                self?.publishPill()
            }
            self.pillEffects.scaleChanged = { [weak self] in
                DispatchQueue.main.async {
                    self?.publishPill()
                    self?.publish(animated: false)
                }
            }

            self.setupLive()

            self.appearanceDisposable.set((appearanceSignal |> deliverOnMainQueue).start(next: { [weak self] appearance in
                guard let self else { return }
                let isDark = appearance.presentation.colors.isDark
                if self.panelIsDark != isDark {
                    self.panelIsDark = isDark
                    self.emojiPickerRevision += 1
                    self.publish(animated: true)
                }
            }))
        }

        deinit {
            self.removeTiltMonitor()
            self.displayLink?.invalidate()
            self.toastDismissItem?.cancel()
            self.lookDisposable.dispose()
            self.backdropsDisposable.dispose()
            self.emojiFilesDisposable.dispose()
            self.customEmojiDisposable.dispose()
            self.giftsDisposable.dispose()
            self.privacyDisposable.dispose()
            self.shareThemeDisposable.dispose()
            self.noPaidTokenDisposable.dispose()
            self.temporaryNoPaidTokenDisposable.dispose()
            self.contactTokenDisposable.dispose()
            self.saveDisposable.dispose()
            self.kindDisposable.dispose()
            self.exportDisposable.dispose()
            self.appearanceDisposable.dispose()
        }

        var canEdit: Bool {
            if self.peer.id == self.context.peerId {
                return true
            }
            guard case let .channel(channel) = self.peer, let addressName = channel.addressName, !addressName.isEmpty else {
                return false
            }
            return channel.flags.contains(.isCreator) || channel.hasPermission(.changeInfo)
        }

        private func setupLive() {
            self.loadLook()
            self.loadShareTheme()
            self.loadGifts()
            self.loadPaidPrice()
            if self.temporary && !self.didRequestContactToken {
                self.didRequestContactToken = true
                self.requestContactToken()
            }
            self.isSetupComplete = true
            self.publish(animated: false)
            self.revealIfReady()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.reveal()
            }
        }

        func makeLibraries() -> LoomLibraries {
            let libraries = LoomLibraries([LoomTelegramLibraries.qrStudio])
            libraries.implementSource("qrStudio.state") { [weak self] _, _, update in
                guard let self else { return {} }
                self.subscribers += 1
                let disposable = self.statePromise.get().start(next: update)
                return { [weak self] in
                    disposable.dispose()
                    self?.subscribers -= 1
                }
            }
            libraries.implementSource("qrStudio.pill") { [weak self] _, _, update in
                guard let self else { return {} }
                let disposable = self.pillPromise.get().start(next: update)
                return {
                    disposable.dispose()
                }
            }
            libraries.implementAction("qrStudio.setSheet") { [weak self] args, _ in
                guard let self else { return }
                let open = args.first?.isTruthy ?? false
                let tab = args.count > 1 ? args[1].text : ""
                self.setSheet(open: open, tab: tab)
            }
            libraries.implementAction("qrStudio.selectPalette") { [weak self] args, _ in
                guard let self, let key = args.first?.asString, let id = qrStudioParsePaletteKey(key) else { return }
                self.isLookModified = true
                self.look.selectPalette(id: id)
                self.publish(animated: true)
            }
            libraries.implementAction("qrStudio.selectTheme") { [weak self] args, _ in
                guard let self, let id = args.first?.asString, !id.isEmpty else { return }
                self.isLookModified = true
                self.look.selectTheme(id: id)
                self.publish(animated: true)
            }
            libraries.implementAction("qrStudio.selectGift") { [weak self] args, _ in
                guard let self, let raw = args.first?.asString, let id = Int64(raw) else { return }
                self.isLookModified = true
                self.look.selectGift(id: id)
                self.publish(animated: true)
            }
            libraries.implementAction("qrStudio.loadMoreGifts") { [weak self] _, _ in
                self?.giftsContext?.loadMore()
            }
            libraries.implementAction("qrStudio.codeAction") { [weak self] args, _ in
                guard let self, let raw = args.first?.asString else { return }
                let fromPill = args.count > 1 && args[1].isTruthy
                self.performCodeAction(raw, fromPill: fromPill)
            }
            libraries.implementAction("qrStudio.shareImage") { [weak self] _, call in
                self?.shareImage(window: (call.origin as? NSView)?.window)
            }
            libraries.implementAction("qrStudio.copyLink") { [weak self] _, _ in
                self?.copyLink()
            }
            libraries.implementAction("qrStudio.saveImage") { [weak self] _, call in
                self?.saveImage(window: (call.origin as? NSView)?.window)
            }
            libraries.implementAction("qrStudio.copyImage") { [weak self] _, _ in
                self?.copyImage()
            }
            libraries.implementAction("qrStudio.openPremium") { [weak self] _, _ in
                guard let self else { return }
                AppActions.perform(.qrStudioOpenPremium, self.context)
            }
            libraries.implementAction("qrStudio.openGiftShop") { [weak self] _, _ in
                guard let self else { return }
                AppActions.perform(.qrStudioOpenGiftShop, self.context)
            }
            libraries.implementAction("qrStudio.dismissToast") { [weak self] _, _ in
                self?.clearToast()
            }
            libraries.implementAction("qrStudio.pan") { [weak self] args, _ in
                guard let self, args.count >= 3 else { return }
                let dx = args[0].asDouble ?? 0
                let dy = args[1].asDouble ?? 0
                let ended = args[2].isTruthy
                self.handlePan(dx: dx, dy: dy, ended: ended)
            }
            libraries.implementAction("qrStudio.flush") { [weak self] _, _ in
                self?.pushShareThemeIfNeeded()
            }
            return libraries
        }

        func makeLayers() -> LoomHostedLayerFactory {
            { [weak self] element in
                guard let self else { return nil }
                let key = element.style.image
                if key == "qrStudio.stage" {
                    return QrStudioStageHostedLayer(session: self)
                }
                if key == "qrStudio.code" {
                    return QrStudioCodeHostedLayer(session: self)
                }
                if key == "qrStudio.noGifts" {
                    return QrStudioNoGiftsLayer()
                }
                if key == "qrStudio.pillEffects" {
                    return QrStudioPillHostedLayer(session: self)
                }
                if key.hasPrefix("qrStudio.giftBg:") {
                    let parts = key.split(separator: ":")
                    if parts.count >= 2, let id = Int64(parts[1]), let gift = self.look.gifts.first(where: { $0.id == id }), let content = UniqueGiftBackgroundContent(gift: gift.gift) {
                        return QrStudioGiftBackdropLayer(context: self.context, content: content)
                    }
                }
                if key.hasPrefix("qrStudio.giftSticker:") {
                    let parts = key.split(separator: ":")
                    if parts.count >= 2, let id = Int64(parts[1]), let gift = self.look.gifts.first(where: { $0.id == id }) {
                        return QrStudioGiftStickerLayer(account: self.context.account, file: gift.model)
                    }
                }
                return nil
            }
        }

        func makeMedia() -> LoomNativeControlFactory {
            { [weak self] element, _ in
                guard let self else { return nil }
                let key = element.style.image
                if key.hasPrefix("qrStudio.emojiPicker:") {
                    return QrStudioEmojiPickerControl(session: self)
                }
                return nil
            }
        }

        func palette(for key: String) -> QrStudioPalette? {
            guard let id = qrStudioParsePaletteKey(key) else { return nil }
            if let backdrop = self.look.backdrops.first(where: { $0.id == id }) {
                return backdrop
            }
            return self.look.palettes.first(where: { $0.id == id })
        }

        func themeItem(for id: String) -> QrStudioTheme? {
            self.look.themes.first(where: { $0.id == id })
        }

        func makeOrGetEmojiTab() -> QrStudioEmojiTabView {
            if let existing = self.emojiTab {
                return existing
            }
            let tab = QrStudioEmojiTabView(context: self.context)
            if !self.unicodeEmojiKeys.isEmpty {
                tab.updateAvailableEmoji(Set(self.unicodeEmojiKeys.keys))
            }
            tab.resolveUnicode = { [weak self] emoji in
                self?.unicodeEmojiItem(emoji)
            }
            tab.premiumRequired = { [weak self] in
                self?.presentPremiumEmojiToast()
            }
            tab.toggle = { [weak self] item in
                guard let self else { return false }
                if self.isEmojiPlaceholder {
                    self.look.emoji = [item]
                    self.look.kind = .emoji
                } else {
                    guard self.look.toggleEmoji(item) else {
                        return false
                    }
                }
                self.didPickEmoji = true
                self.isLookModified = true
                self.publish(animated: true)
                return true
            }
            self.emojiTab = tab
            return tab
        }

        func syncEmojiTab(size: CGSize) {
            guard let tab = self.emojiTab, size.width > 0, size.height > 0 else { return }
            tab.update(size: size, selected: self.isEmojiPlaceholder ? [] : self.look.emoji, isDark: self.panelIsDark)
        }

        func setHostedView(_ view: NSView?) {
            self.hostView = view
            let visible = view != nil
            if self.isVisible != visible {
                self.isVisible = visible
                self.stage.setVisible(visible)
                if visible {
                    self.installTiltMonitor()
                    if self.temporary, let token = self.contactToken, qrStudioTokenIsExpired(expires: Double(token.expires), now: Double(self.context.account.network.getApproximateRemoteTimestamp())) {
                        self.requestContactToken()
                    }
                } else {
                    self.removeTiltMonitor()
                    self.pushShareThemeIfNeeded()
                }
                self.updateDisplayLink()
            }
        }

        func handleDisappear() {
            self.pillEffects.close()
            self.pushShareThemeIfNeeded()
            self.setHostedView(nil)
        }

        private func installTiltMonitor() {
            guard self.tiltMonitor == nil else { return }
            self.tiltMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .mouseExited]) { [weak self] event in
                guard let self, let view = self.hostView, let window = view.window, event.window === window else {
                    return event
                }
                if event.type == .mouseExited {
                    self.tiltTarget = SIMD2<Double>(0.0, 0.0)
                    return event
                }
                let point = view.convert(event.locationInWindow, from: nil)
                if view.bounds.contains(point) {
                    let halfWidth = max(1.0, view.bounds.width * 0.5)
                    let halfHeight = max(1.0, view.bounds.height * 0.5)
                    let x = Double(max(-1.0, min(1.0, (point.x - view.bounds.midX) / halfWidth)))
                    let y = Double(max(-1.0, min(1.0, (point.y - view.bounds.midY) / halfHeight)))
                    self.tiltTarget = SIMD2<Double>(y * 0.35, x * 0.35)
                } else {
                    self.tiltTarget = SIMD2<Double>(0.0, 0.0)
                }
                return event
            }
        }

        private func removeTiltMonitor() {
            if let monitor = self.tiltMonitor {
                NSEvent.removeMonitor(monitor)
                self.tiltMonitor = nil
            }
            self.tiltTarget = SIMD2<Double>(0.0, 0.0)
        }

        private func handlePan(dx: Double, dy: Double, ended: Bool) {
            let time = QrStudioClock.now
            let translation = CGSize(width: dx, height: dy)
            if !self.dragActive {
                self.dragActive = true
                self.dragVelocity = .zero
                self.dragLast = (dx, dy, time)
                self.pan.begin(at: time)
            }
            if let last = self.dragLast, time > last.time {
                let dt = CGFloat(time - last.time)
                self.dragVelocity = CGSize(width: (CGFloat(dx - last.dx)) / dt, height: (CGFloat(dy - last.dy)) / dt)
            }
            self.dragLast = (dx, dy, time)
            if ended {
                self.pan.end(translation: translation, velocity: self.dragVelocity, at: time)
                self.dragActive = false
                self.dragLast = nil
            } else {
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
            if self.displayLink != nil && self.displayLinkIsFullRate == isFullRate {
                return
            }
            self.displayLink?.invalidate()
            self.displayLinkIsFullRate = isFullRate
            self.displayLink = SharedDisplayLinkDriver.shared.add(framesPerSecond: isFullRate ? .fps(60) : .fps(30), { [weak self] _ in
                self?.tick()
            })
        }

        private func tick() {
            let time = QrStudioClock.now
            self.tilt += (self.tiltTarget - self.tilt) * 0.08
            self.stage.tick(time: time, pan: self.pan, drift: self.drift, tilt: self.tilt)
            self.updateDisplayLink()
        }

        private func setSheet(open: Bool, tab: String) {
            let wasOpen = self.sheetOpen
            self.sheetOpen = open
            self.kindDisposable.set(nil)
            guard open else {
                self.currentTab = nil
                self.publish(animated: true)
                return
            }
            let kind: QrStudioLook.Kind
            switch tab {
            case "emoji":
                kind = .emoji
            case "gift":
                kind = .gift
            default:
                kind = .color
            }
            self.currentTab = kind
            self.publish(animated: false)
            guard self.look.kind != kind else {
                return
            }
            let delaySeconds = wasOpen ? 0.16 : 0.45
            self.kindDisposable.set((Signal<Void, NoError>.single(Void()) |> delay(delaySeconds, queue: .mainQueue())).start(next: { [weak self] in
                guard let self, self.sheetOpen, self.currentTab == kind else {
                    return
                }
                self.isLookModified = true
                self.look.select(kind)
                if kind == .emoji {
                    self.ensureEmojiSelection()
                }
                self.publish(animated: true)
            }))
        }

        private func storeLookSettings(_ settings: QrStudioLookSettings) {
            guard self.canEdit else {
                return
            }
            qrStudioStoreSettings(settings, accountPeerId: self.context.peerId, peerId: self.peer.id)
        }

        private var rememberedGiftId: Int64? {
            if case let .gift(giftId) = self.pendingServerLook {
                return giftId
            }
            return self.rawSettings?.giftId ?? self.look.giftId
        }

        private func mergedGifts(_ loadedGifts: [QrStudioGift], isComplete: Bool) -> [QrStudioGift] {
            var gifts = loadedGifts
            for extra in isComplete ? [] : [self.localGift, self.serverGift] {
                if let extra, !gifts.contains(where: { $0.id == extra.id }) {
                    gifts.append(extra)
                }
            }
            if let pinnedGiftId = self.pinnedGiftId, let index = gifts.firstIndex(where: { $0.id == pinnedGiftId }), index != 0 {
                gifts.insert(gifts.remove(at: index), at: 0)
            }
            return gifts
        }

        private func pinGiftIfNeeded(_ giftId: Int64?) {
            guard !self.didDecideGiftPin, self.isLookLoaded, let giftId, let loadedGifts = self.loadedGifts else {
                return
            }
            self.didDecideGiftPin = true
            if let index = loadedGifts.firstIndex(where: { $0.id == giftId }), index < Session.unpinnedGiftCount {
                return
            }
            self.pinnedGiftId = giftId
        }

        private func applyExtraGifts() {
            if self.loadedGifts != nil {
                self.applyLoadedGifts()
                return
            }
            let gifts = self.mergedGifts([], isComplete: false)
            if !gifts.isEmpty, self.look.gifts != gifts {
                self.look.gifts = gifts
            }
        }

        private func applyLoadedGifts() {
            guard let loadedGifts = self.loadedGifts else {
                return
            }
            self.pinGiftIfNeeded(self.rememberedGiftId)
            let gifts = self.mergedGifts(loadedGifts, isComplete: self.canEdit && loadedGifts.count < Session.giftsFirstPageSize)
            let wasLoaded = self.areGiftsLoaded
            self.areGiftsLoaded = true
            if self.look.gifts != gifts {
                let previousBackdrop = self.look.backdrop
                self.look.gifts(gifts)
                let backdropChanged = previousBackdrop != self.look.backdrop
                self.publish(animated: !((backdropChanged && !self.isLookModified) || !self.isRevealed))
            } else if !wasLoaded {
                self.publish(animated: self.isRevealed)
            }
            if !wasLoaded {
                self.revealIfReady()
                self.applyServerLookIfNeeded()
            }
        }

        private var isEmojiPlaceholder: Bool {
            return !self.didPickEmoji && self.look.emoji.map { qrStudioNormalizedEmoji($0.unicode ?? "") } == Session.defaultEmoji.map { qrStudioNormalizedEmoji($0) }
        }

        private func unicodeEmojiItem(_ emoji: String) -> QrStudioEmojiItem? {
            for candidate in [qrStudioNormalizedEmoji(emoji), qrStudioNormalizedEmoji(emoji, removingSkinTone: true)] {
                if let key = self.unicodeEmojiKeys[candidate], let file = self.unicodeEmojiFiles[key] {
                    return QrStudioEmojiItem(file: file, unicode: key)
                }
            }
            return nil
        }

        private func ensureEmojiSelection() {
            guard self.look.emoji.isEmpty else {
                return
            }
            self.look.emoji = Session.defaultEmoji.compactMap { self.unicodeEmojiItem($0) }
        }

        private func applyRawSettings() {
            guard let settings = self.rawSettings, !self.isLookModified else {
                return
            }
            let hasPremium = self.context.isPremium || !self.canEdit
            let allowedCustomFiles = self.customEmojiFiles.filter { hasPremium || !$0.value.isPremiumEmoji }
            var unicodeFiles = self.unicodeEmojiFiles
            for value in settings.emojiUnicode where !value.isEmpty && unicodeFiles[value] == nil {
                if let item = self.unicodeEmojiItem(value) {
                    unicodeFiles[value] = item.file
                }
            }
            let resolved = settings.resolve(unicodeFiles: unicodeFiles, customFiles: allowedCustomFiles, giftIds: nil, hasPremium: true)
            var look = self.look
            look.colorId = settings.colorId
            look.backdropId = settings.backdropId
            look.emoji = resolved.emoji.map { setting, file -> QrStudioEmojiItem in
                if case let .unicode(unicode) = setting {
                    return QrStudioEmojiItem(file: file, unicode: unicode)
                }
                return QrStudioEmojiItem(file: file, unicode: nil)
            }
            look.giftId = resolved.giftId
            look.themeId = nil
            look.kind = QrStudioLook.Kind(rawValue: resolved.kind) ?? .color
            if look.kind == .gift, !look.gifts.isEmpty, look.selectedGift == nil {
                look.giftId = nil
                look.kind = .color
            }
            self.look = look
            if self.look.kind == .emoji {
                self.ensureEmojiSelection()
            }
            if !self.didApplyCodeSettings, let codeRemoveFee = settings.codeRemoveFee, codeRemoveFee {
                self.codeState.removeFee = true
                self.codeState.expires = self.temporary || (settings.codeExpires ?? false)
                self.codeState.issuedAt = QrStudioClock.now
                self.codeState.pourFrom = 0.0
            }
            self.didApplyCodeSettings = true
            self.savedSettings = self.currentSettings()
        }

        private func loadLook() {
            self.look.palettes = qrStudioProfilePalettes(self.context.peerNameColors)

            self.backdropsDisposable.set((self.context.engine.peers.shareThemeBackdrops()
            |> deliverOnMainQueue).start(next: { [weak self] backdrops in
                guard let self else { return }
                func rgb(_ value: Int32) -> UInt32 {
                    UInt32(bitPattern: value) & 0xffffff
                }
                let palettes = backdrops.map { QrStudioPalette.backdrop(id: $0.id, center: rgb($0.centerColor), edge: rgb($0.edgeColor), pattern: rgb($0.patternColor), text: rgb($0.textColor)) }
                let wasLoaded = self.areBackdropsLoaded
                self.areBackdropsLoaded = true
                if self.look.backdrops != palettes {
                    self.look.backdrops = palettes
                    self.publish(animated: self.isRevealed)
                }
                if !wasLoaded {
                    self.applyServerLookIfNeeded()
                    self.revealIfReady()
                }
            }))

            let settings: QrStudioLookSettings? = self.canEdit ? qrStudioLoadSettings(accountPeerId: self.context.peerId, peerId: self.peer.id) : nil
            let localCustomFiles: Signal<[Int64: TelegramMediaFile], NoError>
            if let settings, !settings.customFileIds.isEmpty {
                localCustomFiles = self.context.engine.stickers.resolveInlineStickersLocal(fileIds: settings.customFileIds) |> take(1)
            } else {
                localCustomFiles = .single([:])
            }
            self.lookDisposable.set((localCustomFiles |> deliverOnMainQueue).start(next: { [weak self] customFiles in
                guard let self else { return }
                self.rawSettings = settings
                self.customEmojiFiles = customFiles
                if let settings, let gift = settings.gift, gift.id == settings.giftId {
                    self.localGift = qrStudioGift(gift, reference: settings.giftReference)
                    self.applyExtraGifts()
                }
                self.applyRawSettings()
                self.isLookLoaded = true
                self.applyExtraGifts()
                self.publish(animated: false)
                self.revealIfReady()
                self.resolveMissingCustomEmoji()
                self.applyServerLookIfNeeded()
            }))

            let animatedEmoji = self.context.diceCache.animatedEmojies
            |> filter { !$0.isEmpty }
            |> map { stickers in
                stickers.mapValues { $0.file._parse() }
            }
            self.emojiFilesDisposable.set((animatedEmoji |> deliverOnMainQueue).start(next: { [weak self] files in
                guard let self else { return }
                self.didLoadUnicodeEmoji = true
                let wasEmpty = self.unicodeEmojiFiles.isEmpty
                self.unicodeEmojiFiles = files
                var keys: [String: String] = [:]
                for key in files.keys {
                    keys[qrStudioNormalizedEmoji(key)] = key
                }
                self.unicodeEmojiKeys = keys
                self.emojiTab?.updateAvailableEmoji(Set(keys.keys))
                if wasEmpty && self.isLookLoaded {
                    self.applyRawSettings()
                    if self.look.kind == .emoji {
                        self.ensureEmojiSelection()
                    }
                    self.publish(animated: self.isRevealed)
                }
                self.revealIfReady()
            }))
        }

        private func loadShareTheme() {
            let isReadOnly = !self.canEdit
            self.shareThemeDisposable.set((self.context.engine.peers.getShareTheme(peerId: self.peer.id)
            |> deliverOnMainQueue).start(next: { [weak self] theme in
                guard let self else { return }
                guard let theme else {
                    if isReadOnly {
                        self.didReceiveServerLook = true
                        self.revealIfReady()
                    }
                    return
                }
                let serverLook: QrStudioServerLook
                switch theme {
                case .default:
                    serverLook = .default
                case let .emojiBackdrop(reactions, backdropId):
                    let emoji = (reactions ?? []).compactMap { reaction -> QrStudioLookSettings.Emoji? in
                        switch reaction {
                        case let .builtin(value):
                            return .unicode(value)
                        case let .custom(fileId):
                            return .custom(fileId)
                        case .stars:
                            return nil
                        }
                    }
                    if emoji.isEmpty && backdropId == nil {
                        serverLook = .default
                    } else {
                        serverLook = .emojiBackdrop(emoji: emoji.isEmpty ? nil : emoji, backdropId: backdropId)
                    }
                case let .gift(gift):
                    if case let .unique(uniqueGift) = gift {
                        serverLook = .gift(uniqueGift.id)
                        self.serverGift = qrStudioGift(uniqueGift, reference: nil)
                        if isReadOnly {
                            self.loadedGifts = []
                        } else if !self.isLookModified {
                            self.pinGiftIfNeeded(uniqueGift.id)
                        }
                        self.applyExtraGifts()
                    } else {
                        serverLook = .default
                    }
                }
                self.didReceiveServerLook = true
                self.syncedServerLook = serverLook
                self.pendingServerLook = serverLook
                self.applyLoadedGifts()
                self.applyServerLookIfNeeded()
            }))
        }

        private func applyServerLookIfNeeded() {
            guard let serverLook = self.pendingServerLook, self.isLookLoaded else {
                return
            }
            defer {
                self.revealIfReady()
            }
            if case let .gift(giftId) = serverLook, !self.areGiftsLoaded, !self.look.gifts.contains(where: { $0.id == giftId }) {
                return
            }
            if case .emojiBackdrop(_, .some) = serverLook, !self.areBackdropsLoaded {
                return
            }
            self.pendingServerLook = nil
            guard !self.isLookModified else {
                return
            }
            let current = self.currentSettings()
            guard current.serverLook(hasPremium: self.context.isPremium) != serverLook else {
                return
            }
            let settings = current.applying(serverLook)
            self.rawSettings = settings
            self.applyRawSettings()
            if self.look.kind == .emoji {
                self.ensureEmojiSelection()
            }
            self.resolveMissingCustomEmoji()
            let storedSettings = self.currentSettings()
            self.savedSettings = storedSettings
            self.storeLookSettings(storedSettings)
            self.publish(animated: self.isRevealed)
        }

        private func resolveMissingCustomEmoji() {
            guard let settings = self.rawSettings else {
                return
            }
            let missingFileIds = settings.customFileIds.filter { self.customEmojiFiles[$0] == nil && !self.resolvedCustomEmojiIds.contains($0) }
            guard !missingFileIds.isEmpty else {
                return
            }
            self.customEmojiDisposable.set((self.context.engine.stickers.resolveInlineStickers(fileIds: missingFileIds)
            |> take(1)
            |> deliverOnMainQueue).start(next: { [weak self] files in
                guard let self else { return }
                self.resolvedCustomEmojiIds.formUnion(missingFileIds)
                for (id, file) in files {
                    self.customEmojiFiles[id] = file
                }
                self.applyRawSettings()
                self.publish(animated: self.isRevealed)
                self.revealIfReady()
            }))
        }

        func pushShareThemeIfNeeded() {
            guard self.canEdit, self.isLookLoaded, self.isRevealed else {
                return
            }
            let settings = self.currentSettings()
            let local = settings.serverLook(hasPremium: self.context.isPremium)
            guard local != self.syncedServerLook else {
                self.flushSave()
                return
            }
            let update: TelegramShareThemeUpdate
            switch local {
            case .default:
                update = .default
            case let .emojiBackdrop(emoji, backdropId):
                update = .emojiBackdrop(emojis: emoji?.map { item -> MessageReaction.Reaction in
                    switch item {
                    case let .unicode(value):
                        return .builtin(value)
                    case let .custom(fileId):
                        return .custom(fileId)
                    }
                }, backdropId: backdropId)
            case let .gift(giftId):
                guard let gift = self.look.gifts.first(where: { $0.id == giftId }) else {
                    return
                }
                update = .gift(gift: gift.gift, reference: gift.reference ?? .slug(slug: gift.gift.slug))
            }
            self.syncedServerLook = local
            self.pendingServerLook = nil
            let _ = (self.context.engine.peers.setShareTheme(peerId: self.peer.id, theme: update)
            |> deliverOnMainQueue).start(error: { [weak self] _ in
                guard let self, self.syncedServerLook == local else { return }
                self.syncedServerLook = nil
            })
            self.flushSave()
        }

        private func loadGifts() {
            guard self.giftsContext == nil, self.canEdit else {
                return
            }
            let giftsContext = QrStudioPrefetch.shared.giftsContext(context: self.context, peerId: self.peer.id)
            self.giftsContext = giftsContext
            self.giftsDisposable.set((giftsContext.state
            |> deliverOnMainQueue).start(next: { [weak self] state in
                guard let self else { return }
                var gifts: [QrStudioGift] = []
                for item in state.filteredGifts {
                    guard case let .unique(gift) = item.gift, let studioGift = qrStudioGift(gift, reference: item.reference) else {
                        continue
                    }
                    gifts.append(studioGift)
                }
                guard case .ready = state.dataState else {
                    return
                }
                self.loadedGifts = gifts
                self.applyLoadedGifts()
            }))
        }

        private func currentSettings() -> QrStudioLookSettings {
            var settings = self.look.settings
            settings.codeRemoveFee = self.codeState.removeFee
            settings.codeExpires = self.codeState.expires
            return settings
        }

        private func scheduleSaveLook() {
            guard self.isLookLoaded else {
                return
            }
            let settings = self.currentSettings()
            guard settings != self.savedSettings else {
                return
            }
            self.savedSettings = settings
            self.rawSettings = settings
            self.saveDisposable.set((Signal<Void, NoError>.single(Void()) |> delay(0.5, queue: .mainQueue())).start(next: { [weak self] in
                self?.storeLookSettings(settings)
            }))
        }

        private func flushSave() {
            guard let settings = self.savedSettings else {
                return
            }
            self.saveDisposable.set(nil)
            self.storeLookSettings(settings)
        }

        private func loadPaidPrice() {
            guard self.peer.id == self.context.peerId else {
                return
            }
            let _ = self.context.engine.privacy.updateGlobalPrivacySettings().start()
            self.privacyDisposable.set((self.context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.GlobalPrivacy())
            |> deliverOnMainQueue).start(next: { [weak self] settings in
                guard let self else { return }
                var price: Int64?
                if case let .paidMessages(amount) = settings.nonContactChatsPrivacy, amount.value > 0 {
                    price = amount.value
                }
                let wasLoaded = self.didLoadPaidPrice
                self.didLoadPaidPrice = true
                if self.paidPrice != price {
                    self.paidPrice = price
                    self.publish(animated: self.isRevealed)
                }
                if !wasLoaded {
                    self.revealIfReady()
                }
            }))
        }

        private func syncNoPaidToken() {
            guard self.codeState.removeFee, self.paidPrice != nil else {
                return
            }
            if self.codeState.expires {
                if self.temporaryNoPaidToken == nil {
                    self.requestTemporaryNoPaidToken(revoke: false)
                }
                return
            }
            guard self.noPaidToken == nil, !self.isRequestingNoPaidToken, !self.isRevokingNoPaidToken else {
                return
            }
            if let token = self.revokedNoPaidToken {
                self.revokedNoPaidToken = nil
                self.noPaidToken = token
                return
            }
            self.requestNoPaidToken(revoke: false)
        }

        private func requestNoPaidToken(revoke: Bool) {
            guard !self.temporary else {
                self.requestTemporaryNoPaidToken(revoke: revoke)
                return
            }
            self.isRequestingNoPaidToken = true
            self.noPaidTokenDisposable.set((self.context.engine.peers.exportNoPaidMessagesToken(revoke: revoke, temporary: false)
            |> deliverOnMainQueue).start(next: { [weak self] token in
                guard let self else { return }
                self.isRequestingNoPaidToken = false
                if let token {
                    self.noPaidToken = token
                } else if self.noPaidToken == nil {
                    self.codeState.perform(.restore, at: QrStudioClock.now)
                    self.presentNoPaidTokenError()
                }
                self.publish(animated: self.isRevealed)
                self.revealIfReady()
            }))
        }

        func requestTemporaryNoPaidToken(revoke: Bool) {
            guard !self.isRevokingNoPaidToken else { return }
            let time = QrStudioClock.now
            guard revoke || (!self.isRequestingTemporaryNoPaidToken && time - self.lastTemporaryNoPaidTokenRequest >= 2.0) else {
                return
            }
            self.isRequestingTemporaryNoPaidToken = true
            self.lastTemporaryNoPaidTokenRequest = time
            self.temporaryNoPaidTokenGeneration += 1
            let generation = self.temporaryNoPaidTokenGeneration
            let network = self.context.account.network
            self.temporaryNoPaidTokenDisposable.set((self.context.engine.peers.exportNoPaidMessagesToken(revoke: revoke, temporary: true)
            |> deliverOnMainQueue).start(next: { [weak self] token in
                guard let self, self.temporaryNoPaidTokenGeneration == generation else { return }
                self.isRequestingTemporaryNoPaidToken = false
                guard self.codeState.removeFee, self.codeState.expires else { return }
                guard let token, let expires = token.expires else {
                    if self.temporaryNoPaidToken == nil {
                        self.codeState.perform(.restore, at: QrStudioClock.now)
                        self.presentNoPaidTokenError()
                        self.publish(animated: true)
                        self.revealIfReady()
                    }
                    return
                }
                let now = QrStudioClock.now
                let remaining = Double(expires) - Double(network.getApproximateRemoteTimestamp())
                if let current = self.temporaryNoPaidToken, current.token == token.token, current.expires == token.expires {
                    return
                }
                self.temporaryNoPaidToken = token
                self.codeState.adopt(deadline: now + max(1.0, remaining), at: now)
                self.publish(animated: self.isRevealed)
                self.revealIfReady()
            }))
        }

        private func revokeNoPaidToken() {
            self.isRevokingNoPaidToken = true
            self.revokedNoPaidToken = nil
            let _ = (self.context.engine.peers.exportNoPaidMessagesToken(revoke: true, temporary: self.temporary)
            |> deliverOnMainQueue).start(next: { [weak self] token in
                guard let self else { return }
                self.isRevokingNoPaidToken = false
                self.revokedNoPaidToken = token
                if token == nil {
                    self.presentNoPaidTokenError()
                }
                self.publish(animated: true)
            })
        }

        private func requestContactToken() {
            self.contactTokenGeneration += 1
            let generation = self.contactTokenGeneration
            self.contactTokenDisposable.set((self.context.engine.peers.exportContactToken()
            |> deliverOnMainQueue).start(next: { [weak self] token in
                guard let self, self.contactTokenGeneration == generation else { return }
                let now = Double(self.context.account.network.getApproximateRemoteTimestamp())
                let delay: Double
                if let token, !qrStudioTokenIsExpired(expires: Double(token.expires), now: now) {
                    self.contactTokenStaleAttempt = 0
                    if self.contactToken?.url != token.url || self.contactToken?.expires != token.expires {
                        self.contactToken = token
                        self.publish(animated: true)
                    }
                    delay = qrStudioTokenRefreshDelay(expires: Double(token.expires), now: now, staleAttempt: 0)
                } else {
                    if self.contactToken == nil, let token {
                        self.contactToken = token
                        self.publish(animated: true)
                    }
                    delay = qrStudioTokenRefreshDelay(expires: Double(token?.expires ?? 0), now: now, staleAttempt: self.contactTokenStaleAttempt)
                    self.contactTokenStaleAttempt += 1
                }
                Queue.mainQueue().after(delay, { [weak self] in
                    guard let self, self.contactTokenGeneration == generation else { return }
                    self.requestContactToken()
                })
            }))
        }

        private func showToast(_ icon: String, _ text: String, actionTitle: String = "", action: String = "") {
            self.toastDismissItem?.cancel()
            self.toastSerial += 1
            let serial = self.toastSerial
            self.toast = ToastBanner(id: serial, icon: icon, text: text, actionTitle: actionTitle, action: action)
            self.publish(animated: true)
            let dismiss = DispatchWorkItem { [weak self] in
                guard let self, self.toast?.id == serial else { return }
                self.toast = nil
                self.publish(animated: true)
            }
            self.toastDismissItem = dismiss
            DispatchQueue.main.asyncAfter(deadline: .now() + QrStudioLens.holdDuration + QrStudioLens.openDuration, execute: dismiss)
        }

        private func clearToast() {
            self.toastDismissItem?.cancel()
            self.toastDismissItem = nil
            guard self.toast != nil else { return }
            self.toast = nil
            self.publish(animated: true)
        }

        private func presentNoPaidTokenError() {
            self.showToast("info", L.qrStudio.controllerSomethingWentWrong)
        }

        private func presentPremiumEmojiToast() {
            self.showToast("stars", L.qrStudio.controllerPremiumEmoji, actionTitle: L.qrStudio.controllerSubscribe, action: "subscribe")
        }

        private func performCodeAction(_ raw: String, fromPill: Bool) {
            let parsed: QrStudioCodeAction
            switch raw {
            case "expire":
                parsed = .expire
            case "permanent":
                parsed = .permanent
            case "renew":
                parsed = .renew
            case "restore":
                parsed = .restore
            default:
                return
            }
            let action = parsed.constrained(toTemporary: self.temporary)
            let time = QrStudioClock.now
            let shatterLevel: Double? = QrStudioBurn.shatters(self.codeState, action: action) ? QrStudioBurn.level(self.codeState, at: time) : nil
            let wasFree = self.codeState.removeFee
            if fromPill {
                self.pillBump += 1
            }
            self.codeState.perform(action, at: time)
            if self.codeState.expires {
                self.codeState.issuedAt = time
            }
            if let level = shatterLevel {
                self.pillEffects.startShatter(at: time, level: level)
            }
            switch action {
            case .expire:
                if wasFree {
                    self.showToast("timer", L.qrStudio.controllerCodeExpiresInMinute)
                } else {
                    self.showToast("stars", L.qrStudio.controllerCodeFree)
                }
            case .permanent:
                self.showToast("timer", L.qrStudio.controllerCodePermanent)
            case .renew:
                self.showToast("reload", L.qrStudio.controllerCodeReset)
            case .restore:
                self.showToast("stars", L.qrStudio.controllerFeeRestored)
            }
            switch action {
            case .expire:
                self.temporaryNoPaidToken = nil
                self.requestTemporaryNoPaidToken(revoke: false)
            case .permanent:
                self.temporaryNoPaidToken = nil
                self.temporaryNoPaidTokenDisposable.set(nil)
                self.isRequestingTemporaryNoPaidToken = false
                self.syncNoPaidToken()
            case .renew:
                if self.codeState.expires {
                    self.requestTemporaryNoPaidToken(revoke: true)
                } else if !self.isRevokingNoPaidToken {
                    self.requestNoPaidToken(revoke: true)
                }
            case .restore:
                self.temporaryNoPaidToken = nil
                self.temporaryNoPaidTokenDisposable.set(nil)
                self.isRequestingTemporaryNoPaidToken = false
                self.noPaidToken = nil
                self.isRequestingNoPaidToken = false
                self.noPaidTokenDisposable.set(nil)
                self.revokeNoPaidToken()
            }
            self.publish(animated: true)
        }

        private func link() -> String {
            if self.codeState.removeFee && self.paidPrice != nil {
                let token: ExportedNoPaidMessagesToken?
                if self.temporary {
                    token = self.temporaryNoPaidToken
                } else if self.codeState.expires {
                    token = self.temporaryNoPaidToken ?? self.noPaidToken
                } else {
                    token = self.noPaidToken
                }
                if let token {
                    if !token.url.isEmpty {
                        return token.url
                    }
                    if !self.temporary {
                        if let addressName = self.peer.addressName, !addressName.isEmpty {
                            return "https://t.me/\(addressName)?free=\(token.token)"
                        }
                        if case let .user(user) = self.peer, let phone = user.phone, !phone.isEmpty {
                            return "https://t.me/+\(phone)?free=\(token.token)"
                        }
                    }
                }
            }
            if self.temporary {
                return self.contactToken?.url ?? ""
            }
            if let addressName = self.peer.addressName, !addressName.isEmpty {
                return "https://t.me/\(addressName)"
            } else if case let .user(user) = self.peer {
                return "https://t.me/+\(user.phone ?? "")"
            } else if case .channel = self.peer {
                return "https://t.me/c/\(self.peer.id.id._internalGetInt64Value())"
            }
            return ""
        }

        private func copyLink() {
            let link = self.link()
            guard !link.isEmpty else { return }
            copyToClipboard(link)
            self.showToast("link", L.qrStudio.controllerLinkCopied)
        }

        private func exportCardImage(scale: CGFloat, plane: CGImage?) -> (image: CGImage, screenCard: CGRect)? {
            guard let state = self.cardState, let image = QrStudioCardExport.image(state: state, code: self.codeView, scale: scale, plane: plane) else {
                return nil
            }
            let size = self.cardSize
            let center = self.cardRestCenter
            return (image, CGRect(x: center.x - size.width * 0.5, y: center.y - size.height * 0.5, width: size.width, height: size.height))
        }

        private func makeExportScene(canvas: QrStudioExportCanvas, completion: @escaping (QrStudioExportScene?) -> Void) -> Disposable {
            let scale = canvas.scale * 1.5
            guard let pixelSide = self.codeView.exportPlanePixelSide(scale: scale) else {
                return self.makeExportScene(canvas: canvas, plane: nil, completion: completion)
            }
            let scene = MetaDisposable()
            let plane = (qrStudioDecodeExportPlaneSignal(pixelSide: pixelSide) |> deliverOnMainQueue).start(next: { [weak self] plane in
                guard let self else {
                    completion(nil)
                    return
                }
                scene.set(self.makeExportScene(canvas: canvas, plane: plane, completion: completion))
            })
            return ActionDisposable {
                plane.dispose()
                scene.dispose()
            }
        }

        private func makeExportScene(canvas: QrStudioExportCanvas, plane: CGImage?, completion: @escaping (QrStudioExportScene?) -> Void) -> Disposable {
            guard let (cardImage, screenCard) = self.exportCardImage(scale: canvas.scale * 1.5, plane: plane) else {
                completion(nil)
                return EmptyDisposable
            }
            let screenSize = self.modalSize
            let backdrop = self.look.backdrop
            let isLight = backdrop.isLight
            let ink = self.look.ink.nsColor
            switch backdrop {
            case let .color(palette):
                completion(QrStudioExportScene(background: .mesh(palette.colors), card: cardImage, screenSize: screenSize, screenCard: screenCard, isLight: isLight))
                return EmptyDisposable
            case .theme:
                var snapshot: CGImage?
                self.stage.forEachContent { content in
                    if let view = content as? QrStudioThemeBackgroundView {
                        snapshot = view.snapshotImage(scale: canvas.scale)
                    }
                }
                guard let snapshot else {
                    completion(nil)
                    return EmptyDisposable
                }
                completion(QrStudioExportScene(background: .image(snapshot), card: cardImage, screenSize: screenSize, screenCard: screenCard, isLight: isLight))
                return EmptyDisposable
            case let .emoji(items, palette):
                let side = Int(56.0 * canvas.scale)
                let patternItems = QrStudioEmojiPatternView.canonicalExportItems(size: screenSize, fileCount: items.count)
                let signals = items.map { qrStudioDecodeExportSticker(context: self.context, file: $0.file, pixelSide: side, tint: $0.isTemplate ? ink : nil, firstFrameOnly: true) }
                return (combineLatest(signals)
                |> take(1)
                |> deliverOnMainQueue).start(next: { stickers in
                    let loaded = stickers.map { $0 ?? QrStudioExportSticker(frames: [], period: 0.0) }
                    completion(QrStudioExportScene(background: .emoji(colors: palette.colors, stickers: loaded, items: patternItems), card: cardImage, screenSize: screenSize, screenCard: screenCard, isLight: isLight))
                })
            case let .gift(gift):
                let symbol = qrStudioDecodeExportSticker(context: self.context, file: gift.pattern, pixelSide: Int(28.0 * canvas.scale), tint: gift.patternColor.nsColor.withAlphaComponent(0.42), firstFrameOnly: true)
                let model = qrStudioDecodeExportSticker(context: self.context, file: gift.model, pixelSide: Int(94.0 * canvas.scale), tint: nil, firstFrameOnly: true)
                let patternItems = QrStudioGiftPatternView.canonicalExportItems(size: screenSize)
                return (combineLatest(symbol, model)
                |> take(1)
                |> deliverOnMainQueue).start(next: { symbol, model in
                    completion(QrStudioExportScene(background: .gift(inner: gift.inner, outer: gift.outer, symbol: symbol?.frames.first, model: model, items: patternItems), card: cardImage, screenSize: screenSize, screenCard: screenCard, isLight: isLight))
                })
            }
        }

        private func renderExportImage(canvas: QrStudioExportCanvas, completion: @escaping (CGImage?) -> Void) {
            let presentation = self.analyticsContext.beginPresentation()
            self.exportDisposable.set(self.makeExportScene(canvas: canvas, completion: { scene in
                guard let scene else {
                    withExtendedLifetime(presentation) {
                        completion(nil)
                    }
                    return
                }
                let signal = Signal<CGImage?, NoError> { subscriber in
                    subscriber.putNext(qrStudioExportImage(scene, canvas: canvas))
                    subscriber.putCompletion()
                    return EmptyDisposable
                }
                |> runOn(.concurrentDefaultQueue())
                |> deliverOnMainQueue
                let _ = signal.start(next: { image in
                    withExtendedLifetime(presentation) {
                        completion(image)
                    }
                })
            }))
        }

        private func shareImage(window: NSWindow?) {
            let targetWindow = window ?? self.hostView?.window ?? self.context.window
            let link = self.link()
            let canvas = QrStudioExportCanvas.screen(size: self.modalSize, scale: max(1.0, targetWindow.backingScaleFactor))
            self.renderExportImage(canvas: canvas, completion: { [weak self, weak targetWindow] image in
                guard let self, let targetWindow else { return }
                guard let image, let url = qrStudioWriteTemporaryImage(image, name: "qr-code-\(UInt32.random(in: 0 ... UInt32.max)).jpg") else {
                    self.showToast("info", L.qrStudio.controllerSomethingWentWrong)
                    return
                }
                AppActions.perform(.qrStudioShareImage, self.context, (url.path, link, targetWindow))
            })
        }

        private func saveImage(window: NSWindow?) {
            let targetWindow = window ?? self.hostView?.window ?? self.context.window
            let analyticsContext = self.analyticsContext
            self.renderExportImage(canvas: .story, completion: { [weak self, weak targetWindow] image in
                guard let self, let targetWindow else { return }
                guard let image else {
                    self.showToast("info", L.qrStudio.controllerSomethingWentWrong)
                    return
                }
                qrStudioSaveImage(image, window: targetWindow, suggestedName: "qr-code", analyticsContext: analyticsContext, completion: { [weak self] success in
                    if !success {
                        self?.showToast("info", L.qrStudio.controllerSomethingWentWrong)
                    }
                })
            })
        }

        private func copyImage() {
            self.renderExportImage(canvas: .story, completion: { [weak self] image in
                guard let self else { return }
                guard let image else {
                    self.showToast("info", L.qrStudio.controllerSomethingWentWrong)
                    return
                }
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.writeObjects([NSImage(cgImage: image, size: NSMakeSize(CGFloat(image.width), CGFloat(image.height)))])
                self.showToast("image", L.qrStudio.controllerImageCopied)
            })
        }

        private var isLookReady: Bool {
            guard self.isSetupComplete, self.isLookLoaded else {
                return false
            }
            if !self.canEdit, !self.didReceiveServerLook || self.pendingServerLook != nil {
                return false
            }
            if !self.canEdit, self.look.kind == .emoji {
                if !self.didLoadUnicodeEmoji {
                    return false
                }
                if let settings = self.rawSettings, settings.customFileIds.contains(where: { self.customEmojiFiles[$0] == nil && !self.resolvedCustomEmojiIds.contains($0) }) {
                    return false
                }
            }
            if self.look.themeId != nil && self.look.selectedTheme == nil && self.look.kind == .color {
                return false
            }
            if self.look.kind == .gift, self.look.selectedGift == nil, !self.areGiftsLoaded {
                return false
            }
            if self.rawSettings?.kind == QrStudioLook.Kind.gift.rawValue, !self.areGiftsLoaded, self.look.selectedGift == nil, self.canEdit {
                return false
            }
            if self.look.kind != .gift, self.look.backdropId != nil, !self.areBackdropsLoaded {
                return false
            }
            if self.peer.id == self.context.peerId, self.codeState.removeFee {
                if !self.didLoadPaidPrice {
                    return false
                }
                if self.paidPrice != nil {
                    let hasToken: Bool
                    if self.temporary {
                        hasToken = self.temporaryNoPaidToken != nil
                    } else if self.codeState.expires {
                        hasToken = self.temporaryNoPaidToken != nil || self.noPaidToken != nil
                    } else {
                        hasToken = self.noPaidToken != nil
                    }
                    if !hasToken {
                        return false
                    }
                }
            }
            return true
        }

        private func revealIfReady() {
            guard !self.isRevealed, self.isLookReady else {
                return
            }
            self.reveal()
        }

        private func reveal() {
            guard !self.isRevealed else {
                return
            }
            self.isRevealed = true
            self.publish(animated: false)
        }

        func updateHostedSizes(_ size: CGSize) {
            guard size.width > 0, size.height > 0, self.modalSize != size else { return }
            self.modalSize = size
            self.publish(animated: false)
        }

        private func publishPill() {
            guard let price = self.paidPrice else {
                self.pillEffects.deactivate()
                return
            }
            let time = QrStudioClock.now
            let texts = QrStudioPillTexts(
                free: L.qrStudio.controllerPillFree,
                removeFee: L.qrStudio.controllerPillRemoveFee("%@"),
                permanent: L.qrStudio.controllerPillPermanent,
                expiresIn: { value in
                    L.qrStudio.controllerPillExpiresIn(value)
                }
            )
            let content = QrStudioPillLabel.Content(state: self.codeState, price: price, texts: texts, time: time)
            let glyphColor = self.pillIsLight ? QrStudioColor(0.1, 0.1, 0.1).nsColor : QrStudioColor(0.96, 0.96, 0.96).nsColor
            let glyph = QrStudioPillLabel(content: content, color: glyphColor)
            let inkLabel = QrStudioPillLabel(content: content, color: nil)
            self.pillEffects.update(state: self.codeState, ink: self.pillInk, isLight: self.pillIsLight, label: inkLabel)

            let accessibility: String
            if !self.codeState.removeFee {
                accessibility = L.qrStudio.controllerPillRemoveFee("\(price)")
            } else if self.codeState.expires {
                let clock: String = QrStudioBurn.clock(self.codeState.remaining(at: time))
                let expires: String = L.qrStudio.controllerPillExpiresIn(clock)
                accessibility = L.qrStudio.controllerPillFree + ", " + expires
            } else {
                accessibility = "\(L.qrStudio.controllerPillFree), \(L.qrStudio.controllerPillPermanent)"
            }
            let kind: Int
            if !content.slashed {
                kind = 0
            } else {
                kind = self.codeState.expires ? 2 : 1
            }
            var fade: Double = 0.2
            if kind == self.pillLastKind && self.pillIsLight != self.pillLastIsLight {
                fade = 0.35
            }
            self.pillLastKind = kind
            self.pillLastIsLight = self.pillIsLight
            let titleSpans = self.pillSpans(glyph.title, id: "pillTitle")
            let detailSpans = self.pillSpans(glyph.detail, id: "pillDetail")
            var fields: [String: Value] = [:]
            fields["width"] = .double(Double(glyph.width))
            fields["kind"] = .int(kind)
            fields["slashed"] = .bool(content.slashed)
            fields["isLight"] = .bool(self.pillIsLight)
            fields["glyphColor"] = .string(qrStudioHex(glyphColor))
            fields["dotColor"] = .string(qrStudioHexRGBA(glyphColor.withAlphaComponent(0.5)))
            fields["star"] = .string(QrStudioStarGlyph.loomPath(slashed: content.slashed))
            fields["starX"] = .double(Double(glyph.starOrigin.x))
            fields["starY"] = .double(Double(glyph.starOrigin.y))
            fields["title"] = titleSpans
            fields["titleX"] = .double(Double(glyph.titleOrigin.x))
            fields["titleY"] = .double(Double(glyph.titleOrigin.y))
            fields["titleW"] = .double(Double(glyph.title.size.width))
            fields["titleH"] = .double(Double(glyph.title.size.height))
            fields["detail"] = detailSpans
            fields["detailX"] = .double(Double(glyph.detailOrigin.x))
            fields["detailY"] = .double(Double(glyph.detailOrigin.y))
            fields["detailW"] = .double(Double(glyph.detail.size.width))
            fields["detailH"] = .double(Double(glyph.detail.size.height))
            fields["dotX"] = .double(Double(glyph.dotOrigin.x))
            fields["dotY"] = .double(Double(glyph.dotOrigin.y))
            fields["accessibility"] = .string(accessibility)
            fields["bump"] = .int(self.pillBump)
            fields["fade"] = .double(fade)
            fields["smooth"] = .bool(self.pillEffects.scale == 1.0)
            self.pillPromise.set(.record(fields))
        }

        private func pillSpans(_ text: QrStudioPillText, id: String) -> Value {
            guard let layout = text.layout else {
                self.hostText.unregister(id)
                self.pillSpanCache[id] = nil
                return .list([])
            }
            if let cached = self.pillSpanCache[id], cached.0.isEqual(to: text.attributed) {
                return cached.1
            }
            let generation = self.hostText.register(id, layout.withFixedColors())
            let spans: Value = .list([.record(["text": .string(text.attributed.string), "host": .string(id), "gen": .int(Int(generation))])])
            self.pillSpanCache[id] = (text.attributed, spans)
            return spans
        }

        private func registerUsername(label: QrStudioUsernameLabel?, ink: QrStudioColor) -> (spans: Value, origin: CGPoint, size: CGSize) {
            guard let label else {
                self.hostText.unregister("usernameA")
                self.hostText.unregister("usernameB")
                self.usernameSpanCache = nil
                return (.list([]), .zero, .zero)
            }
            let text = label.hostText(color: ink.nsColor)
            guard let layout = text.layout else {
                self.hostText.unregister("usernameA")
                self.hostText.unregister("usernameB")
                self.usernameSpanCache = nil
                return (.list([]), text.origin, .zero)
            }
            if let cached = self.usernameSpanCache, cached.attributed.isEqual(to: text.attributed) {
                return (cached.spans, text.origin, layout.size)
            }
            if self.usernameSpanCache != nil {
                self.usernameSlot = self.usernameSlot == 0 ? 1 : 0
            }
            let id = self.usernameSlot == 0 ? "usernameA" : "usernameB"
            let generation = self.hostText.register(id, layout.withFixedColors())
            let spans: Value = .list([.record(["text": .string(text.attributed.string), "host": .string(id), "gen": .int(Int(generation))])])
            self.usernameSpanCache = (text.attributed, spans)
            return (spans, text.origin, layout.size)
        }

        private func publish(animated: Bool) {
            self.syncNoPaidToken()

            let size = self.modalSize
            let transition: ContainedViewLayoutTransition = (animated && self.isRevealed) ? .animated(duration: 0.45, curve: .easeInOut) : .immediate
            let backdrop = self.look.backdrop
            let controlAppearance = QrStudioGlass.appearance(for: backdrop)
            let ink = self.look.ink
            var resolvedLink = self.link()
            if resolvedLink.isEmpty && self.temporary {
                resolvedLink = self.placeholderContactLink
            }

            let username: String?
            if let addressName = self.peer.addressName, !addressName.isEmpty {
                username = addressName
            } else {
                username = nil
            }

            let cardCenter = CGPoint(x: size.width * 0.5, y: QrStudioCardMetrics.cardCenterY(screenHeight: size.height, showsUsername: username != nil))
            self.cardRestCenter = cardCenter

            if self.isLookLoaded {
                let _ = self.stage.update(backdrop: backdrop, size: size, revealCenter: cardCenter, animated: animated && self.isRevealed)
                self.scheduleSaveLook()
                let inkColor = ink.nsColor
                self.stage.forEachContent { content in
                    (content as? QrStudioEmojiPatternView)?.templateTintColor = inkColor
                }
            }

            var fillColors: [QrStudioColor]?
            if case let .theme(themeItem) = backdrop, !themeItem.colors.isEmpty {
                fillColors = themeItem.colors
            }
            let cardSize = CGSize(width: QrStudioCardMetrics.width, height: QrStudioCardMetrics.height(showsUsername: username != nil))
            self.cardSize = cardSize
            let bounceToken = backdrop.cardSignature + resolvedLink
            if let lastBounceToken = self.lastBounceToken, lastBounceToken != bounceToken, transition.isAnimated {
                self.cardBounce += 1
            }
            self.lastBounceToken = bounceToken
            self.codeView.apply(link: resolvedLink, ink: ink, fillColors: fillColors, cardSize: cardSize, transition: transition)
            let usernameLabel = username.map { QrStudioUsernameLabel.make(username: $0, cardSize: cardSize) }
            self.cardState = QrStudioCardState(size: cardSize, ink: ink, fillColors: fillColors, username: usernameLabel)
            let usernameText = self.registerUsername(label: usernameLabel, ink: ink)
            let fillGradient: [QrStudioColor] = fillColors.map(qrStudioCardGradientColors) ?? []
            let fillHex: [String] = fillGradient.map { (color: QrStudioColor) -> String in qrStudioHex(color) }
            let fillColorValues: [Value] = fillHex.map { Value.string($0) }
            let fillKey: String = fillHex.joined(separator: ",")
            let usernameX: Double = Double(usernameText.origin.x)
            let usernameY: Double = Double(usernameText.origin.y)
            let usernameW: Double = Double(usernameText.size.width)
            let usernameH: Double = Double(usernameText.size.height)
            let usernameSpans: Value = usernameText.spans
            let cardBounce: Int = self.cardBounce
            let cardAnimates: Bool = transition.isAnimated
            let usernameSmooth: Bool = self.pillEffects.scale == 1.0
            let usernameSlot: Int = self.usernameSlot

            self.pillInk = ink
            self.pillIsLight = backdrop.isLight
            self.publishPill()

            if let emojiTab = self.emojiTab, emojiTab.bounds.width > 0, emojiTab.bounds.height > 0 {
                emojiTab.update(size: emojiTab.bounds.size, selected: self.isEmojiPlaceholder ? [] : self.look.emoji, isDark: self.panelIsDark)
            }

            let sheetGeometry = QrStudioSheetGeometry(screen: size, safeBottom: 24.0, capsuleWidth: QrStudioSheetMetrics.capsuleWidth(count: self.look.availableKinds.count), bottomCornerRadius: 20.0)
            let groupY = cardCenter.y - cardSize.height * 0.5 + (cardSize.height + QrStudioCardMetrics.pillReserve) * 0.5
            let raised = QrStudioSheetGeometry.raise(card: cardSize.height, groupY: groupY, panelTop: sheetGeometry.sheet.minY, gap: 35.0)
            let cardRestY = cardCenter.y - cardSize.height * 0.5
            let cardOpenCenterY = cardCenter.y + raised.lift + cardSize.height * (1.0 - raised.fit) * 0.5
            let cardOpenY = cardOpenCenterY - cardSize.height * 0.5
            let pillRestY = cardCenter.y + cardSize.height * 0.5 + 16.0
            let pillOpenY = cardOpenCenterY + cardSize.height * raised.fit * 0.5 + 16.0

            let sheetPalette = qrStudioSheetPalette(isDark: self.panelIsDark)
            let shownTab: QrStudioLook.Kind? = self.sheetOpen ? self.currentTab : nil
            let selectedColors: QrStudioColorsSelection?
            if self.look.kind == .color {
                if let selectedTheme = self.look.selectedTheme {
                    selectedColors = .theme(selectedTheme.id)
                } else {
                    selectedColors = self.look.palette.id.map { .palette($0) }
                }
            } else if shownTab == .color, let backdropId = self.look.backdropId, self.look.backdrops.contains(where: { $0.id == .backdrop(backdropId) }) {
                selectedColors = .palette(.backdrop(backdropId))
            } else if shownTab == .color, self.look.themeId == nil, let paletteId = self.look.palette.id {
                selectedColors = .palette(paletteId)
            } else {
                selectedColors = nil
            }

            let themeItems: [Value] = self.look.themes.map { item in
                let ring = item.colors.last ?? item.colors.first ?? QrStudioColor(0.5, 0.5, 0.5)
                let isSelected: Bool
                if case let .theme(selectedId) = selectedColors, selectedId == item.id {
                    isSelected = true
                } else {
                    isSelected = false
                }
                return .record([
                    "id": .string(item.id),
                    "image": .string("qrStudio:theme:\(item.id)"),
                    "ringColor": .string(qrStudioHex(ring)),
                    "selected": .bool(isSelected),
                    "label": .string(item.id),
                ])
            }

            let paletteItems: [Value] = self.look.backdrops.compactMap { palette in
                guard let id = palette.id else { return nil }
                let key = qrStudioPaletteKey(id)
                let ring = palette.colors.count > 4 ? palette.colors[4] : (palette.colors.first ?? QrStudioColor(0.5, 0.5, 0.5))
                let isSelected: Bool
                if case let .palette(selectedId) = selectedColors, selectedId == id {
                    isSelected = true
                } else {
                    isSelected = false
                }
                return .record([
                    "id": .string(key),
                    "image": .string("qrStudio:palette:\(key)"),
                    "ringColor": .string(qrStudioHex(ring)),
                    "selected": .bool(isSelected),
                    "label": .string(L.voiceOver.commonColor),
                ])
            }

            let selectedGiftId: Int64? = (self.look.kind == .gift || shownTab == .gift) ? self.look.giftId : nil
            let giftItems: [Value] = self.look.gifts.map { gift in
                let idString = String(gift.id)
                return .record([
                    "id": .string(idString),
                    "bgKey": .string("qrStudio.giftBg:\(idString)"),
                    "stickerKey": .string("qrStudio.giftSticker:\(idString)"),
                    "ringColor": .string(qrStudioHex(gift.outer)),
                    "selected": .bool(gift.id == selectedGiftId),
                    "label": .string(gift.gift.title),
                ])
            }

            let cardAccessibility: String
            if let username, !username.isEmpty {
                cardAccessibility = "\(L.voiceOver.commonQRCode), @\(username)"
            } else {
                cardAccessibility = L.voiceOver.commonQRCode
            }

            let toastValue: Value
            if let toast = self.toast {
                toastValue = .record([
                    "id": .int(toast.id),
                    "icon": .string(toast.icon),
                    "text": .string(toast.text),
                    "actionTitle": .string(toast.actionTitle),
                    "action": .string(toast.action),
                ])
            } else {
                toastValue = .null
            }

            let toastBaseColor = backdrop.isLight ? QrStudioColor(0.0, 0.0, 0.0) : ink
            let panelPill = sheetPalette.text.withAlphaComponent(self.panelIsDark ? 0.12 : 0.08)
            let cardHeight: Int = Int(cardSize.height)
            let cardRest: Double = Double(cardRestY)
            let cardOpen: Double = Double(cardOpenY)
            let cardOpenScale: Double = Double(raised.fit)
            let pillRest: Double = Double(pillRestY)
            let pillOpen: Double = Double(pillOpenY)
            let sheetHeight: Double = Double(sheetGeometry.sheet.height)
            let emojiPickerKey: String = "\(self.emojiPickerRevision)"
            let paidPrice: Int = Int(self.paidPrice ?? 0)
            let themeRows: [Value] = qrStudioChunk(themeItems, size: 6).map(Value.list)
            let paletteRows: [Value] = qrStudioChunk(paletteItems, size: 6).map(Value.list)
            let giftRows: [Value] = qrStudioChunk(giftItems, size: 3).map(Value.list)

            self.statePromise.set(.record([
                "ready": .bool(self.isRevealed),
                "canEdit": .bool(self.canEdit),
                "temporary": .bool(self.temporary),
                "username": .string(username ?? ""),
                "baseColor": .string(qrStudioHex(backdrop.baseColor)),
                "isLight": .bool(backdrop.isLight),
                "glassTint": .string(qrStudioHex(controlAppearance.tintColor)),
                "glassIsDark": .bool(controlAppearance.isDark),
                "panelIsDark": .bool(self.panelIsDark),
                "panelTint": .string(qrStudioHex(sheetPalette.background)),
                "panelText": .string(qrStudioHex(sheetPalette.text)),
                "panelSecondary": .string(qrStudioHex(sheetPalette.grayText)),
                "panelAccent": .string(qrStudioHex(sheetPalette.accent)),
                "panelPillColor": .string(qrStudioHexRGBA(panelPill)),
                "toastTint": .string(qrStudioHex(toastBaseColor)),
                "cardHeight": .int(cardHeight),
                "cardRestY": .double(cardRest),
                "cardOpenY": .double(cardOpen),
                "cardOpenScale": .double(cardOpenScale),
                "pillRestY": .double(pillRest),
                "pillOpenY": .double(pillOpen),
                "sheetHeight": .double(sheetHeight),
                "cardBounce": .int(cardBounce),
                "cardAnimates": .bool(cardAnimates),
                "usernameSmooth": .bool(usernameSmooth),
                "usernameSpans": usernameSpans,
                "usernameX": .double(usernameX),
                "usernameY": .double(usernameY),
                "usernameW": .double(usernameW),
                "usernameH": .double(usernameH),
                "usernameSlot": .int(usernameSlot),
                "fillColors": .list(fillColorValues),
                "fillKey": .string(fillKey),
                "emojiPickerKey": .string(emojiPickerKey),
                "cardAccessibility": .string(cardAccessibility),
                "hasPaidPrice": .bool(self.paidPrice != nil),
                "paidPrice": .int(paidPrice),
                "codeRemoveFee": .bool(self.codeState.removeFee),
                "codeExpires": .bool(self.codeState.expires),
                "colorsTitle": .string(L.qrStudio.colorsTabViewTitle.uppercased()),
                "giftsTitle": .string(L.qrStudio.giftsTabViewTitle.uppercased()),
                "themeRows": .list(themeRows),
                "paletteRows": .list(paletteRows),
                "giftsLoaded": .bool(self.areGiftsLoaded),
                "giftCount": .int(self.look.gifts.count),
                "giftRows": .list(giftRows),
                "toast": toastValue,
            ]))

            self.updateDisplayLink()
        }
    }

    private final class QrStudioImageSource: LoomImageSource {
        private weak var session: Session?
        private var cache: [String: CGImage] = [:]

        init(session: Session) {
            self.session = session
        }

        func handles(_ name: String) -> Bool {
            name.hasPrefix("qrStudio:")
        }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (_ image: CGImage?, _ animated: Bool) -> Void) -> LoomImageRequest? {
            let cacheKey = "\(name)@\(Int((scale * 10).rounded()))"
            if let cached = self.cache[cacheKey] {
                update(cached, false)
                return nil
            }
            let image = self.render(name: name, scale: max(1.0, scale))
            if let image {
                self.cache[cacheKey] = image
            }
            update(image, false)
            return nil
        }

        private func render(name: String, scale: CGFloat) -> CGImage? {
            let suffix = String(name.dropFirst("qrStudio:".count))
            if suffix.hasPrefix("close:") {
                let isDark = suffix.hasSuffix(":dark")
                guard let base = NSImage(named: "qr_studio_close")?.precomposed() else { return nil }
                return qrStudioTinted(base, color: isDark ? .white : .black)
            }
            if suffix.hasPrefix("share:") {
                let isDark = suffix.hasSuffix(":dark")
                guard let base = NSImage(named: "qr_studio_share")?.precomposed() else { return nil }
                return qrStudioTinted(base, color: isDark ? .white : .black)
            }
            if suffix.hasPrefix("tab-") {
                let parts = suffix.split(separator: ":")
                guard parts.count == 2 else { return nil }
                let assetName: String
                switch parts[0] {
                case "tab-color":
                    assetName = "qr_studio_tab_color"
                case "tab-emoji":
                    assetName = "qr_studio_tab_emoji"
                case "tab-gift":
                    assetName = "qr_studio_tab_gift"
                default:
                    return nil
                }
                let color: NSColor = parts[1] == "dark" ? QrStudioColor(0.96, 0.96, 0.96).nsColor : QrStudioColor(0.1, 0.1, 0.1).nsColor
                return NSImage(named: assetName)?.precomposed(color)
            }
            if suffix.hasPrefix("palette:") {
                let key = String(suffix.dropFirst("palette:".count))
                guard let palette = self.session?.palette(for: key) else { return nil }
                return qrStudioSwatchImage(colors: palette.colors, side: Int(48.0 * scale))
            }
            if suffix.hasPrefix("theme:") {
                let id = String(suffix.dropFirst("theme:".count))
                guard let themeItem = self.session?.themeItem(for: id) else { return nil }
                return Self.themeSwatch(themeItem, side: 48.0)
            }
            if suffix.hasPrefix("toast:") {
                let key = String(suffix.dropFirst("toast:".count))
                return NSImage(named: Self.toastIconName(key))?.precomposed(.white)
            }
            return nil
        }

        private static func toastIconName(_ key: String) -> String {
            switch (key as NSString).lastPathComponent.lowercased() {
            case "timer":
                return "menu_schedule_message"
            case "stars":
                return "menu_folder_star"
            case "reload":
                return "menu_reload"
            case "link":
                return "menu_copy_link"
            case "download":
                return "menu_save_as"
            case "image":
                return "menu_copy_media"
            case "check":
                return "menu_check_selected"
            default:
                return "menu_show_info"
            }
        }

        private static func themeSwatch(_ themeItem: QrStudioTheme, side: CGFloat) -> CGImage? {
            let colors = themeItem.colors.map { $0.nsColor }
            let fallback = QrStudioColor(0.85, 0.85, 0.85).nsColor
            return generateImage(CGSize(width: side, height: side), contextGenerator: { size, context in
                let rect = CGRect(origin: .zero, size: size)
                context.clear(rect)
                context.addEllipse(in: rect)
                context.clip()
                if colors.count > 2 {
                    let preview = AnimatedGradientBackgroundView.generatePreview(size: CGSize(width: 32.0, height: 32.0), colors: colors)
                    context.draw(preview, in: rect)
                } else if colors.count == 2, let gradient = CGGradient.evenlySpaced([colors[1], colors[0]] as [NSColor]) {
                    context.drawLinearGradient(gradient, start: CGPoint(x: 0.0, y: 0.0), end: CGPoint(x: 0.0, y: size.height), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                } else {
                    context.setFillColor((colors.first ?? fallback).cgColor)
                    context.fill(rect)
                }
            })
        }
    }

    private final class QrStudioStageHostedLayer: LoomHostedLayer {
        let layer: CALayer
        private weak var session: Session?

        init(session: Session) {
            self.session = session
            self.layer = session.stage.layer
        }

        func hosted(in view: NSView?) {
            self.session?.setHostedView(view)
        }

        func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
            guard let session = self.session, size.width > 0, size.height > 0 else { return }
            qrStudioEnsureTopDown(self.layer)
            self.layer.contentsScale = scale
            session.updateHostedSizes(size)
        }
    }

    private final class QrStudioCodeHostedLayer: LoomHostedLayer {
        let layer: CALayer

        init(session: Session) {
            self.layer = session.codeView.layer
        }

        func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
            qrStudioEnsureTopDown(self.layer)
            self.layer.contentsScale = scale
        }
    }

    private final class QrStudioGiftBackdropLayer: LoomHostedLayer {
        private let background = UniqueGiftBackgroundLayer()
        var layer: CALayer { background }
        private weak var context: (any AccountContextProtocol)?
        private let content: UniqueGiftBackgroundContent

        init(context: any AccountContextProtocol, content: UniqueGiftBackgroundContent) {
            self.context = context
            self.content = content
        }

        func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
            guard let context = self.context, size.width > 0, size.height > 0 else { return }
            self.background.renderScale = scale
            self.background.renderColorSpace = space
            self.background.update(context: context, content: self.content, style: .item(giftCenterY: size.height * 0.5, cornerRadius: 16.0, patternOnly: false))
        }
    }

    private final class QrStudioGiftStickerLayer: LoomHostedLayer {
        let layer = CALayer()
        private let account: Account
        private let file: TelegramMediaFile
        private var sticker: InlineStickerItemLayer?
        private weak var view: NSView?

        init(account: Account, file: TelegramMediaFile) {
            self.account = account
            self.file = file
        }

        func hosted(in view: NSView?) {
            self.view = view
            self.sticker?.superview = view
        }

        func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
            guard size.width > 0, size.height > 0, self.sticker?.frame.size != size else { return }
            self.sticker?.removeFromSuperlayer()
            let current = InlineStickerItemLayer(account: self.account, file: self.file, size: size, playPolicy: .onceEnd)
            current.superview = self.view
            current.frame = CGRect(origin: .zero, size: size)
            current.isPlayable = true
            self.layer.addSublayer(current)
            self.sticker = current
        }
    }

    private final class QrStudioPillHostedLayer: LoomHostedLayer {
        let layer: CALayer = {
            let root = CALayer()
            root.masksToBounds = false
            root.actions = ["bounds": NSNull(), "position": NSNull(), "sublayers": NSNull()]
            return root
        }()
        private weak var session: Session?

        init(session: Session) {
            self.session = session
            session.pillEffects.attach(to: self.layer)
        }

        func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
            guard let session = self.session else { return }
            session.pillEffects.attach(to: self.layer)
            session.pillEffects.layout(scale: scale)
        }
    }

    private final class QrStudioEmojiPickerControl: LoomNativeControl {
        let view: NSView
        private weak var session: Session?

        init(session: Session) {
            self.session = session
            self.view = session.makeOrGetEmojiTab()
        }

        func update(_ element: Element, theme: LoomTheme, animated: Bool) {
            guard let session = self.session else { return }
            session.syncEmojiTab(size: self.view.bounds.size)
        }
    }
}
