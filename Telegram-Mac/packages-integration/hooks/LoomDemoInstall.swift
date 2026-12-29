import AppWiring
import Foundation
import ImageDecodeXPC
import LoomStore
import LoomTelegramAPI
import TelegramCoreBackend
import LoomTools
import LoomUI
import SettingsUI

enum LoomDemoBrowser {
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
        #if DEBUG
        var page = page
        let sourceID = URL(fileURLWithPath: page.path ?? page.id).deletingPathExtension().lastPathComponent
        if LoomDebugEditor.installed, let source = LoomLiveRegistry.shared?.checkoutSource(for: sourceID) {
            page = LoomGalleryPage(id: page.id, section: page.section, title: page.title, summary: page.summary, source: source, modules: page.modules, images: page.images, path: page.path)
        }
        #endif
        var config = LoomGallery.configuration(page, context: telegramLoomUI.refresh(), prelude: telegramLoomUI.resolver.effectivePrelude, completion: LoomEditorTools.completion, themes: LoomEditorTools.themes)
        config.consentKey = "demo:" + (page.path ?? page.id)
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
        #if DEBUG
        if LoomDebugEditor.installed { config.demoTools?.agent = { LoomDebugEditor.agentTools } }
        #endif
        guard let account else { return config }
        LoomEditorTools.attachAccountMedia(&config, account: account)
        if config.trust == .app {
            config.context.libraries = config.context.libraries.merged(with: account.telegramReadLibraries())
        }
        if page.isMessageFinder {
            config.initialState["liveSearch"] = .bool(true)
            AppLibrary.installMessageFinder(config.context.libraries, account: account)
        }
        return config
    }
}
