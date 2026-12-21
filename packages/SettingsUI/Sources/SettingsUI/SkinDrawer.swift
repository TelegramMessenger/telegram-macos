import InlineStickerLayer
import QuartzCore
import InputDataUI
import LoomCompilerXPC
import LoomCore
import LoomTelegram
import LoomTelegramAPI
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import LoomAppKit; import FoundationUtils

private final class SkinImages: LoomImageSource {
    let source = SettingsRootImages(fallback: nil)
    var names: [String: String] = [:]

    func handles(_ name: String) -> Bool { names[name] != nil }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard let avatar = names[name], size.width > 0, size.height > 0, size.width <= 120, size.height <= 120 else { return nil }
        return source.loadImage(avatar, size: size, scale: scale, update: update)
    }
}

final class SkinDrawer {
    private weak var context: (any AccountContextProtocol)?
    private let package: LoomSkinPackage
    private let images = SkinImages()
    private weak var drawer: LoomDrawer?
    private var picker: SettingsRootAccountPicker?
    private var peer: TelegramUser?
    private var appliedTheme: ObjectIdentifier?
    private var skinObserver: NSObjectProtocol?

    static func present(_ id: String, package: LoomSkinPackage, context: any AccountContextProtocol) {
        guard !TelegramSkins.locked(id), let root = context.window.contentView, let document = package.document(id) else { return }
        let skin = SkinDrawer(context, package: package)
        let width = CGFloat(package.style?.tokens?["drawerWidth"] ?? 304)
        guard let page = skin.page(document, frame: CGRect(x: 0, y: 0, width: min(width, max(0, root.bounds.width - 36)), height: root.bounds.height)) else { return }
        let motion = package.style?.motion
        let drawer = LoomDrawer(content: page, motion: .named(motion?.curve, milliseconds: motion?.duration.map(Double.init)))
        drawer.maximumPanelWidth = width
        drawer.onDismiss = { if let observer = skin.skinObserver { NotificationCenter.default.removeObserver(observer) } }
        skin.drawer = drawer
        drawer.present(in: root)
    }

    private init(_ context: any AccountContextProtocol, package: LoomSkinPackage) {
        self.context = context
        self.package = package
        skinObserver = NotificationCenter.default.addObserver(forName: LoomSkinHost.changed, object: nil, queue: .main) { [weak self] _ in self?.drawer?.removeImmediately() }
    }

    private func page(_ document: Document, frame: CGRect) -> LoomView? {
        guard let context, let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        appliedTheme = ObjectIdentifier(theme)
        var base = TelegramSkins.shared.drawerContext(environment.refreshTheme(), package: package)
        let libraries = LoomLibraries([LoomTelegramLibraries.library("skin")])
        LoomAppData.installDrawer(libraries, observe: { [weak self, weak context] update in
            guard let context else { return {} }
            let peer = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.peerId))
            let disposable = (combineLatest(peer, context.sharedContext.activeAccountsWithInfo, appearanceSignal) |> deliverOnMainQueue).start(next: { [weak self, weak context] current, accounts, appearance in
                guard let self, let context else { return }
                let themeID = ObjectIdentifier(appearance.presentation)
                if self.appliedTheme != themeID {
                    self.appliedTheme = themeID
                    self.drawer?.content.update(theme: TelegramSkins.shared.drawerContext(environment.refreshTheme(), package: self.package))
                }
                let picker = SettingsRootAccountPicker(accounts: accounts.accounts, current: context.account.id, support: context.isSupport,
                                                       hiddenChatsPrivate: false, premiumBlocked: context.premiumIsBlocked)
                self.picker = picker
                self.peer = current?._asPeer() as? TelegramUser
                self.images.names = ["skin.avatar": SettingsRootImages.avatarName(account: context.account.id.int64, peerId: context.peerId)]
                if let peer = self.peer { self.images.source.avatars(for: context.account).update([peer]) }
                let choices: [Value] = accounts.accounts.map { info in
                    let id = info.account.id.int64
                    self.images.source.avatars(for: info.account).update([info.peer])
                    let avatar = "skin.avatar.\(id)"
                    self.images.names[avatar] = SettingsRootImages.avatarName(account: id, peerId: info.peer.id)
                    return ["avatar": .string(avatar), "id": .string(String(id)), "name": .string(info.peer.displayTitle)]
                }
                update(["canAdd": .bool(picker.canAdd), "accounts": .list(choices), "current": .string(String(context.account.id.int64)),
                        "name": .string(self.peer?.displayTitle ?? ""), "username": .string(self.peer?.username ?? ""),
                        "hasPhoto": .bool(self.peer?.photo.isEmpty == false),
                        "premium": .bool(self.peer?.isPremium == true), "status": .bool(self.peer?.emojiStatus != nil),
                        "night": .bool(appearance.presentation.colors.isDark), "news": .bool(TelegramSkins.hasNews?(context) == true),
                        "version": .string(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")])
            })
            return { disposable.dispose() }
        }, perform: { [weak self] action, value in
            guard let self, let drawer = self.drawer, !drawer.isClosing, drawer.view.window != nil, drawer.content.runtime.isHandlingDirectInput else { return }
            self.perform(action, value: value)
        })
        base.libraries = libraries
        base.maximumElements = 2048
        base.makeNativeControl = nil
        base.nativeControls = []
        return LoomView(document: document, context: base, frame: frame, images: images, layers: { [weak self, weak context] element in
            guard element.style.image == "skin.status", let peer = self?.peer, let context else { return nil }
            return LoomEmojiStatusLayer(peer: peer, account: context.account, context: context, isBig: false, selected: false)
        }, trust: .user)
    }

    private func perform(_ action: String, value: String) {
        guard let context else { return }
        switch action {
        case "night": drawer?.dismiss(); toggleDarkMode(context: context)
        case "show":
            if !TelegramSkins.locked(value), let document = package.document(value), let drawer, let page = page(document, frame: drawer.panelFrame) { drawer.replaceContent(page) }
        case "switchAccount":
            guard let info = picker?.accounts.first(where: { String($0.account.id.int64) == value }) else { return }
            drawer?.dismiss()
            if info.account.id != context.account.id { context.sharedContext.switchToAccount(id: info.account.id, action: nil) }
        case "status":
            guard let peer, peer.isPremium, let anchor = drawer?.content.popoverAnchor(id: "status") else { return }
            let callback: (TelegramMediaFile, StarGift.UniqueGift?, Int32?, CGRect?) -> Void = { [weak context] file, gift, timeout, rect in
                guard let context else { return }
                context.reactions.setStatus(file, peer: peer, timestamp: context.timestamp, timeout: timeout, fromRect: rect, starGift: gift)
            }
            LoomScreens.popover("premium.status", for: anchor, context: context, state: ["mode": "status"], native: ["peer": peer, "callback": callback])
        case "open":
            drawer?.dismiss()
            switch value {
            case "addAccount":
                guard LoomSkinHost.official, let picker, picker.canAdd else { return }
                if picker.requiresPremium { AppActions.perform(.featureShowPremiumLimit, context, (.accounts(picker.accounts.count), nil)) }
                else { context.sharedContext.beginNewAuth(testingEnvironment: false) }
            case "profile":
                AppActions.perform(.settingsPushPeerInfo, context, (context.bindings.rootNavigation(), context.peerId, false))
            case "wallet":
                if #available(macOS 10.15, *) {
                    AppActions.perform(.settingsWithWalletAvailability, context, { [weak context] available in
                        guard let context else { return }
                        if available { AppActions.perform(.settingsShowWallet, context, (context.window, nil)) }
                        else { SettingsNotices.show("toast", ["walletUnavailable"], context: context) }
                    })
                }
            case "story", "secret", "group", "channel", "saved", "contacts", "calls", "settings", "news", "newsFeed":
                TelegramSkins.navigate?(context, value)
            default: break
            }
        default: break
        }
    }
}
