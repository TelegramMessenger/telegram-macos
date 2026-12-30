import AppWiring
import Foundation
import ImageDecodeXPC
import LoomStore
import LoomTelegramAPI
import TelegramCoreBackend
import LoomTools
import SettingsUI

enum LoomDemoBrowser {
    private static let store = LoomStore(backend: LoomStoreMemoryBackend())

    static func install() {
        LoomDemoCatalog.parsesInServices = true
        LoomDemoCatalog.decodeImage = { data in
            ImageDecodeClient.shared.decodeSynchronously(data, options: ImageDecodeOptions(thumbnail: false, transform: false))?.image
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
