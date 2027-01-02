import Colors
import FeatureNavigation
import Foundation
import InputDataUI
import LoomCompilerXPC
import LoomApp
import LoomTelegram
import LoomTelegramAPI
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import PlatformServices

private final class DrawerStatus: LoomHostedArtwork {
    private let page: LoomLayerHost
    private let frames: EmojiFrameRegistration?

    init?(_ peer: TelegramUser, context: any AccountContextProtocol, size: CGSize) {
        guard let entry = LoomScreenRegistry.entry("peer.status.badge", trust: .app),
              let document = try? entry.source.bundledDocument(),
              let provider = context as? LoomUIContextProviding else { return nil }
        frames = peer.emojiStatus.flatMap { EmojiFrames.register(fileId: $0.fileId, context: context) }
        var fields = LoomPeerRecord.marks(peer)
        fields["statusKey"] = frames.map { .string($0.key) }
        fields["still"] = .bool(context.isLite(.emoji) || Platform.current.accessibility.reduceMotion)
        fields["selected"] = .bool(false)
        if case let .starGift(_, _, _, _, _, color, _, _, _)? = peer.emojiStatus?.content {
            fields["giftColor"] = .string(theme.contentFilter.apply(PlatformColor(UInt32(color))).loomSRGBHex(uppercase: true))
        }
        page = LoomLayerHost(document: document, context: provider.loomUI.context, size: size, images: provider.loomImages,
                             trust: .app, startsSources: false, rendersInitially: false)
        super.init(page.layer)
        page.handle("peerBadge", [.record(fields), .bool(false)])
        page.updateNow()
    }

    override func playbackChanged() { page.playsMedia = isPlayable }
}

final class SkinDrawer {
    private weak var context: (any AccountContextProtocol)?
    private let package: LoomSkinPackage
    private let avatars = SettingsRootImages(fallback: nil)
    private var avatarNames: [String: String] = [:]
    private var application: LoomApplicationPage?
    private weak var drawer: LoomDrawer?
    private var picker: SettingsRootAccountPicker?
    private var peer: TelegramUser?
    private var appliedTheme: ObjectIdentifier?
    private var skinObserver: NSObjectProtocol?

    static func present(_ id: String, package: LoomSkinPackage, context: any AccountContextProtocol) {
        guard !TelegramSkins.locked(id), let root = context.window.contentHost, let document = package.document(id) else { return }
        let skin = SkinDrawer(context, package: package)
        let width = Double(package.style?.tokens?["drawerWidth"] ?? 304)
        guard let page = skin.page(document, width: min(width, max(0, Double(root.bounds.width) - 36)), height: Double(root.bounds.height)) else { return }
        let motion = package.style?.motion
        let drawer = LoomDrawer(content: page, motion: .named(motion?.curve, milliseconds: motion?.duration.map(Double.init)))
        drawer.maximumPanelWidth = width
        if let dim = LoomSkinHost.dim(screen: id) { drawer.scrimOpacity = dim.alpha }
        drawer.onDismiss = { if let observer = skin.skinObserver { NotificationCenter.default.removeObserver(observer) } }
        skin.drawer = drawer
        drawer.present(in: root.native())
    }

    private init(_ context: any AccountContextProtocol, package: LoomSkinPackage) {
        self.context = context
        self.package = package
        skinObserver = NotificationCenter.default.addObserver(forName: LoomSkinHost.changed, object: nil, queue: .main) { [weak self] _ in self?.drawer?.removeImmediately() }
    }

    private func page(_ document: Document, width: Double, height: Double) -> (any LoomPageView)? {
        guard let context, let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        appliedTheme = ObjectIdentifier(theme)
        var base = TelegramSkins.shared.drawerContext(environment.refreshTheme(), package: package)
        let libraries = LoomLibraries([LoomTelegramLibraries.library("skin")])
        LoomAppData.installDrawer(libraries, observe: { [weak self, weak context] update in
            guard let context else { return {} }
            let peer = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.peerId))
            let currentId = context.account.id
            let unread = context.sharedContext.activeAccountsWithInfo |> mapToSignal { [weak context] accounts -> Signal<Int32, NoError> in
                guard let context else { return .single(0) }
                return combineLatest(accounts.accounts.filter { $0.account.id != currentId }.map { AppActions.perform(.featureAccountUnreadCount, context, $0.account) ?? .single(0) })
                    |> map { $0.reduce(0, +) }
            } |> distinctUntilChanged
            let disposable = (combineLatest(peer, context.sharedContext.activeAccountsWithInfo, appearanceSignal, unread) |> deliverOnMainQueue).start(next: { [weak self, weak context] current, accounts, appearance, unread in
                guard let self, let context else { return }
                let themeID = ObjectIdentifier(appearance.presentation)
                let changedTheme = self.appliedTheme != themeID
                if changedTheme {
                    self.appliedTheme = themeID
                    self.drawer?.content.update(theme: TelegramSkins.shared.drawerContext(environment.refreshTheme(), package: self.package))
                }
                let picker = SettingsRootAccountPicker(accounts: accounts.accounts, current: context.account.id, support: context.isSupport,
                                                       hiddenChatsPrivate: false, premiumBlocked: context.premiumIsBlocked)
                self.picker = picker
                let previous = self.peer
                self.peer = current?._asPeer() as? TelegramUser
                if let page = self.drawer?.content, changedTheme || self.peer.map({ previous?.isEqual($0) != true }) ?? (previous != nil) {
                    page.hostedLayers = page.hostedLayers
                }
                self.avatarNames = ["skin.avatar": SettingsRootImages.avatarName(account: context.account.id.int64, peerId: context.peerId)]
                if let peer = self.peer { self.avatars.avatars(for: context.account).update([peer]) }
                let choices: [Value] = accounts.accounts.map { info in
                    let id = info.account.id.int64
                    self.avatars.avatars(for: info.account).update([info.peer])
                    let avatar = "skin.avatar.\(id)"
                    self.avatarNames[avatar] = SettingsRootImages.avatarName(account: id, peerId: info.peer.id)
                    return ["avatar": .string(avatar), "id": .string(String(id)), "name": .string(info.peer.displayTitle)]
                }
                update(["canAdd": .bool(picker.canAdd), "accounts": .list(choices), "current": .string(String(context.account.id.int64)),
                        "unread": .int(Int(unread)), "name": .string(self.peer?.displayTitle ?? ""), "username": .string(self.peer?.username ?? ""),
                        "hasPhoto": .bool(self.peer?.photo.isEmpty == false),
                        "premium": .bool(self.peer?.isPremium == true), "status": .bool(self.peer?.emojiStatus != nil),
                        "night": .bool(appearance.presentation.colors.isDark), "news": .bool(TelegramSkins.hasNews?(context) == true),
                        "wallet": .bool(AppActions.perform(.featureHasWallet, context) == true),
                        "version": .string(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")])
            })
            return { disposable.dispose() }
        }, perform: { [weak self] action, value in
            guard let self, let drawer = self.drawer, !drawer.isClosing, drawer.view.window != nil, drawer.content.isHandlingDirectInput else { return }
            self.perform(action, value: value)
        })
        base.libraries = libraries
        base.maximumElements = 2048
        base.sandboxHost = .skinDrawer
        base.measureNativeControl = nil
        base.makeNativeControl = nil
        base.nativeControls = []
        let images = LoomChainedImageSource(.matching { [weak self] in self?.avatarNames[$0] != nil }, fallback: nil) { [weak self] name, size, scale, _, update in
            guard let self, let avatar = self.avatarNames[name], size.width > 0, size.height > 0, size.width <= 120, size.height <= 120 else { return nil }
            return self.avatars.loadImage(avatar, size: size, scale: scale, update: update)
        }
        let page = LoomApplicationPage(id: "skin.drawer", document: document, context: base, initialState: [:], frame: .init(x: 0, y: 0, width: width, height: height), images: images, layers: { [weak self, weak context] element in
            guard element.style.image == "skin.status", let context, let peer = self?.peer else { return nil }
            return DrawerStatus(peer, context: context, size: element.frame.size)
        }, trust: .user)
        application = page
        page.startSources()
        return page.platformView
    }

    private func perform(_ action: String, value: String) {
        guard let context else { return }
        switch action {
        case "night":
            toggleDarkMode(context: context) { [weak drawer] in drawer?.dismiss() }
        case "show":
            if !TelegramSkins.locked(value), let document = package.document(value), let drawer, let page = page(document, width: Double(drawer.panelFrame.width), height: Double(drawer.panelFrame.height)) { drawer.replaceContent(page) }
        case "switchAccount":
            guard let info = picker?.accounts.first(where: { String($0.account.id.int64) == value }) else { return }
            drawer?.dismiss()
            if info.account.id != context.account.id { context.sharedContext.switchToAccount(id: info.account.id, action: nil) }
        case "status":
            guard peer?.isPremium == true else {
                drawer?.dismiss()
                return context.showPremium(.emoji_status)
            }
            guard let anchor = drawer?.content.popoverAnchor(id: "status") else { return }
            LoomScreens.popover("premium.status", for: anchor, context: context, state: ["mode": "status"])
        case "open":
            if value == "saved" || value.hasPrefix("news") { drawer?.dismiss() } else { Queue.mainQueue().after(1) { [weak drawer] in drawer?.dismiss() } }
            defer { if let box = LoomModals.controllers(in: context.window).last { _ = box.modalWhenReady { [weak drawer] in drawer?.dismiss() }; drawer = nil } else { drawer?.dismiss() } }
            switch value {
            case "addAccount":
                guard LoomSkinHost.official, let picker, picker.canAdd else { return }
                if picker.requiresPremium { AppActions.perform(.featureShowPremiumLimit, context, (.accounts(picker.accounts.count), nil)) }
                else { context.sharedContext.beginNewAuth(testingEnvironment: false) }
            case "profile": context.openProfile(context.peerId, animated: false)
            case "wallet":
                if #available(macOS 10.15, *) {
                    AppActions.perform(.settingsWithWalletAvailability, context, { [weak context] available in
                        guard let context else { return }
                        if available { AppActions.perform(.settingsShowWallet, context, (context.window, nil)) }
                        else { SettingsNotices.show("toast", ["walletUnavailable"], context: context) }
                    })
                }
            case "about": LoomScreens.present("settings.about", context: context)
            case "site", "changelog": LinkHooks.openExternalLink("https://desktop.telegram.org" + (value == "site" ? "" : "/changelog"), false)
            default: TelegramSkins.navigate?(context, value)
            }
        default: break
        }
    }
}
