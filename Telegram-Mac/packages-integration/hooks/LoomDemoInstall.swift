import Cocoa
import TGUIKit
import ChatListUI
import ChatUI
import HiddenChats
import ImageDecodeXPC
import InputDataUI
import LoomCore
import LoomStore
import LoomTelegram
import LoomTelegramAPI
import LoomTelegramEngineReads
import LoomTools
import LoomUI
import Postbox
import SettingsUI
import SwiftSignalKit
import TelegramCore
import TelegramTheme

enum LoomDemoBrowser {
    static var extendConfiguration: ((inout LoomEditorConfiguration) -> Void)?
    static var checkoutSource: ((String) -> String?)?

    private static let store = LoomStore(backend: LoomStoreMemoryBackend())

    static func install() {
        LoomDemoCatalog.parsesInServices = true
        LoomDemoCatalog.decodeImage = { data in
            ImageDecodeClient.shared.decodeSynchronously(data, options: ImageDecodeOptions(thumbnail: false, transform: false))?.image
        }
        LoomEditorView.openDemo = {
            guard let account = appDelegate?.activeContext(for: nil) else { return }
            LoomDeveloperWindow.openDemos(context: account)
        }
    }

    static func previewConfiguration(_ page: LoomGalleryPage) -> LoomEditorConfiguration? {
        telegramLoomUI.refresh()
        let account = appDelegate?.activeContext(for: nil)
        let sourceID = URL(fileURLWithPath: page.path ?? page.id).deletingPathExtension().lastPathComponent
        let source = checkoutSource?(sourceID) ?? page.source
        let current = LoomGalleryPage(id: page.id, section: page.section, title: page.title, summary: page.summary, source: source, modules: page.modules, images: page.images, path: page.path)
        return configuration(current, account: account)
    }

    static func attach(_ config: inout LoomEditorConfiguration, account: AccountContext?) {
        let scope = account.map { "demo-\($0.account.id.int64)" } ?? "demo"
        let namespace = LoomStoreNamespace.document(id: "gallery", publisher: .content(hash: "demo", scope: scope))
        store.prepare(namespace)
        let session = store.session(namespace)
        config.context.libraries = config.context.libraries.merged(with: LoomStoreLibrary.make(session))
        config.demoTools?.store = LoomDemoStore(read: {
            Dictionary(uniqueKeysWithValues: session.keys(prefix: "").compactMap { key in session.get(key).map { (key, $0) } })
        }, write: { key, value in
            let operation = value.map { LoomStoreOp.set(key, $0) } ?? .remove(key)
            if let error = session.store.apply(session.namespace, [operation], generation: session.generation) { throw error }
        })
        config.demoTools?.sourceLimits = { name in
            guard name.hasPrefix("telegram.") else { return nil }
            let limits = TelegramReadLimits()
            return "Telegram reads · \(limits.concurrent) concurrent · \(limits.burst) burst · \(limits.startsPerSecond) starts/s"
        }
        let demoStrings = config.demoTools?.localized
        config.demoTools?.localized = { key, locale in
            if let value = demoStrings?(key, locale) { return value }
            let language = String(locale.identifier.prefix(2))
            guard let path = Bundle.main.path(forResource: language, ofType: "lproj"), let bundle = Bundle(path: path) else { return nil }
            let value = bundle.localizedString(forKey: key, value: nil, table: nil)
            return value == key ? nil : value
        }
        extendConfiguration?(&config)
        guard let account else { return }
        LoomEditorTools.attachAccountMedia(&config, account: account)
        if config.trust == .app {
            config.context.libraries = config.context.libraries.merged(with: account.telegramReadLibraries())
        }
    }

    private static func configuration(_ page: LoomGalleryPage, account: AccountContext?) -> LoomEditorConfiguration {
        var config = LoomGallery.configuration(page, context: telegramLoomUI.refresh(), prelude: telegramLoomUI.resolver.effectivePrelude, completion: LoomEditorTools.completion, themes: LoomEditorTools.themes)
        config.consentKey = "demo:" + (page.path ?? page.id)
        attach(&config, account: account)
        if page.isMessageFinder, let account {
            config.initialState["liveSearch"] = .bool(true)
            config.context.libraries.implement("finder.avatarColor") { args in
                let index = TelegramReadPeerID(args[0].text).map { Int($0.id % 7) } ?? 0
                return .string(theme.colors.peerColors(index).bottom.hexString)
            }
            config.context.libraries.implementAction("finder.open") { [weak account] args, _ in
                guard let account, let id = TelegramReadMessageID(args[0].text) else { return }
                openFinderMessage(messageID(id), threadId: args.last.flatMap { Int64($0.text) }, account: account)
            }
        }
        return config
    }

    private static func openFinderMessage(_ id: MessageId, threadId: Int64?, account: AccountContext) {
        let hidden = HiddenChatsContext.context(for: account.account)
        let show: (Bool) -> Void = { [weak account] isForum in
            guard let account, let visibility = hidden.currentIfLoaded, !visibility.isPrivate, visibility.isVisible(id.peerId) else { return }
            if isForum, let threadId {
                account.window.makeKeyAndOrderFront(nil)
                _ = (ForumUI.openTopic(threadId, peerId: id.peerId, context: account, messageId: id) |> take(1)).start()
            } else {
                ChatUIHooks.shared.navigateToChatWithFocus(account.bindings.rootNavigation(), account, .peer(id.peerId), .init(messageId: id), nil)
            }
        }
        if threadId != nil, id.peerId.namespace == Namespaces.Peer.CloudChannel {
            _ = (account.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: id.peerId)) |> take(1) |> deliverOnMainQueue).start(next: { peer in
                if case let .channel(channel)? = peer { show(channel.flags.contains(.isForum)) }
                else { show(false) }
            })
        } else {
            show(false)
        }
    }
}
