import QuartzCore
import AppWiring
import AssistantStudio
import ColorPalette
import ImageDecodeXPC
import InputDataUI
import LoomApp
import LoomPlugins
import LoomStore
import LoomTelegram
import LoomTelegramAPI
import LoomTools
import LoomUpdates
import SettingsUI
import SwiftSignalKit

enum LoomEditorTools {
    private static let images = DispatchQueue(label: "loom-editor-images", qos: .userInitiated)
    private static let demoStore = LoomStore(backend: LoomStoreMemoryBackend())

    static func install() {
        TelegramLoomPlugins.installDeveloperHooks()
        #if !APP_STORE
        DeveloperLoomTools.showsInGeneralSettings = true
        #endif
        LoomDeveloperHooks.screens = { screenHost }
        LoomDeveloperHooks.screenCompletion = { completion }
        LoomDeveloperHooks.fetchScreens = fetchScreens
        LoomDeveloperHooks.previewConfiguration = previewConfiguration
        LoomDemoCatalog.parsesInServices = true
        LoomDemoCatalog.decodeImage = { data in
            ImageDecodeClient.shared.decodeSynchronously(data, options: ImageDecodeOptions(thumbnail: false, transform: false))?.image
        }
        DeveloperLoomTools.installPermissions(present: LoomEditorPermissions.review)
        #if DEBUG
        bundledSourcesQueue.async {
            let empty = LoomScreenCatalog.bundledSources.isEmpty
            DispatchQueue.main.async {
                if empty {
                    loomScreenUpdates.baseline?.cached { catalog in baseline = catalog }
                }
            }
        }
        #else
        if LoomScreenCatalog.bundledSources.isEmpty {
            loomScreenUpdates.baseline?.cached { catalog in baseline = catalog }
        }
        #endif
    }

    static var imageNames: [String] {
        (["next"] + TelegramLoomImages.names).sorted()
    }

    private static var baseline: LoomBaselineSources.Catalog?

    private static let bundledSourcesQueue = DispatchQueue(label: "loom-editor-catalog", qos: .utility)
    static var screenSources: [String: URL] {
        guard LoomScreenCatalog.bundledSources.isEmpty else {
            #if DEBUG
            if let registry = LoomLiveRegistry.shared {
                return LoomScreenCatalog.bundledSources.reduce(into: [:]) { out, entry in out[entry.key] = registry.sourceURL(for: entry.key) ?? entry.value }
            }
            #endif
            return LoomScreenCatalog.bundledSources
        }
        return Dictionary((baseline?.screens ?? []).map { ($0.id, $0.source) }, uniquingKeysWith: { first, _ in first })
    }

    private static var screenNotes: [String: String] {
        guard let baseline else { return [:] }
        let updated = Set(LoomUpdater.shared?.store.servedScreens ?? [])
        var notes: [String: String] = [:]
        for screen in baseline.screens {
            if !screen.matchesBuild {
                notes[screen.id] = "source differs from this build" //TODOLANG
            } else if updated.contains(screen.id) {
                notes[screen.id] = "updated since this build, showing the build's source" //TODOLANG
            }
        }
        return notes
    }

    private static let screenHost = LoomDeveloperResolverScreens(resolver: { telegramLoomUI.resolver }, bundled: { screenSources }, notes: { screenNotes })

    private static func previewConfiguration(_ target: LoomDeveloperPreviewTarget) -> LoomEditorConfiguration? {
        switch target {
        case let .demo(page):
            let account = appDelegate?.activeContext(for: nil)
            #if DEBUG
            var page = page
            let sourceID = URL(fileURLWithPath: page.path ?? page.id).deletingPathExtension().lastPathComponent
            if LoomDebugEditor.installed, let source = LoomLiveRegistry.shared?.checkoutSource(for: sourceID) {
                page = LoomGalleryPage(id: page.id, section: page.section, title: page.title, summary: page.summary, source: source, modules: page.modules, images: page.images, path: page.path)
            }
            #endif
            var config = LoomGallery.configuration(page, context: telegramLoomUI.refresh(), prelude: telegramLoomUI.resolver.effectivePrelude, completion: completion, themes: themes)
            config.consentKey = "demo:" + (page.path ?? page.id)
            let scope = account.map { "demo-\($0.account.id.int64)" } ?? "demo"
            let namespace = LoomStoreNamespace.document(id: "gallery", publisher: .content(hash: "demo", scope: scope))
            demoStore.prepare(namespace)
            let session = demoStore.session(namespace)
            config.context.libraries = config.context.libraries.merged(with: LoomStoreLibrary.make(session))
            guard let account else { return config }
            attachAccountMedia(&config, account: account)
            if config.trust == .app {
                config.context.libraries = config.context.libraries.merged(with: account.telegramReadLibraries())
            }
            if page.isMessageFinder {
                config.initialState["liveSearch"] = .bool(true)
                AppLibrary.installMessageFinder(config.context.libraries, account: account)
            }
            return config
        case let .file(name, source):
            #if DEBUG
            return LoomEditorConfiguration.chatFile(name: name, source: source, bundledScreens: [:], resolver: telegramLoomUI.resolver, context: telegramLoomUI.refresh(), completion: completion)
            #else
            return nil
            #endif
        case let .screen(id, source):
            var context = telegramLoomUI.refresh()
            let account = appDelegate?.activeContext(for: nil)
            guard let url = screenSources[id] else { return nil }
            var resolver = telegramLoomUI.resolver
            if let account {
                let libraries = account.telegramReadLibraries()
                context.libraries = context.libraries.merged(with: libraries)
                resolver.libraries = resolver.libraries.merged(with: libraries)
            }
            guard var config = LoomEditorConfiguration.bundledScreen(id: id, bundledURL: url, resolver: resolver, context: context, completion: completion, themes: themes) else { return nil }
            if config.trust == .app {
                config.trustedSource = config.source
            }
            if let account { attachAccountMedia(&config, account: account) }
            config.source = source
            return config
        }
    }

    private static func fetchScreens(_ done: @escaping () -> Void) {
        guard LoomScreenCatalog.bundledSources.isEmpty, let sources = loomScreenUpdates.baseline else { return done() }
        sources.cached { catalog in
            if let catalog {
                baseline = catalog
                done()
            } else {
                presentSourcesDownload(sources, done: done)
            }
        }
    }

    private static func presentSourcesDownload(_ sources: LoomBaselineSources, done: @escaping () -> Void) {
        let account = appDelegate?.activeContext(for: nil)
        guard let window = account?.window ?? appDelegate?.window else { return }
        var native: [String: Any] = [:]
        if let media = account?.loomMedia { native["media"] = media }
        let build = "\(sources.configuration.flavour) \(sources.configuration.appBuild)"
        guard let modal = LoomScreens.modal("developer.loomsources", environment: telegramLoomUI, account: account, state: ["build": .string(build)], native: native) else { return }
        weak var screen = modal.screen
        weak var presented = modal
        var cancel: (() -> Void)?
        func fail(_ text: String) {
            screen?.set("failure", .string(text))
            screen?.set("phase", .string("failed"))
        }
        func start() {
            guard appDelegate?.activeContext(for: nil) != nil else {
                fail("Sign in to Telegram to read the loom_macos channel.") //TODOLANG
                return
            }
            screen?.set("step", .string(LoomBaselineSources.Step.index.rawValue))
            screen?.set("phase", .string("loading"))
            cancel = sources.fetch(progress: { step in
                screen?.set("step", .string(step.rawValue))
            }, completion: { result in
                cancel = nil
                switch result {
                case let .success(catalog):
                    guard let modal = presented else { return }
                    modal.close()
                    baseline = catalog
                    done()
                case let .failure(failure):
                    fail(sourcesFailureText(failure, build: build))
                }
            })
        }
        modal.screen.onEvent = { name, _ in
            switch name {
            case "primary":
                start()
            case "secondary":
                cancel?()
                cancel = nil
                presented?.close()
            default:
                break
            }
        }
        LoomScreens.present(modal, for: window)
        start()
    }

    private static func sourcesFailureText(_ failure: LoomBaselineSources.Failure, build: String) -> String {
        switch failure {
        case .channelUnavailable:
            return "Can't reach the loom_macos channel. Check the connection and try again." //TODOLANG
        case .notPublished:
            return "No Loom sources are published for \(build) yet. They go out with the build's release." //TODOLANG
        case .downloadFailed:
            return "The sources didn't download. Check the connection and try again." //TODOLANG
        case let .invalid(reason):
            return "The sources failed verification: \(reason)" //TODOLANG
        }
    }

    private static func attachAccountMedia(_ config: inout LoomEditorConfiguration, account: AccountContext) {
        config.media = account.loomMedia
        config.images = account.loomImages
    }

    static var themes: [(name: String, theme: LoomTheme)] {
        let current = liveTheme(telegramLoomUI.context.theme)
        func make(_ palette: ColorPalette) -> LoomTheme {
            return LoomTheme.telegram(palette, nextIcon: TelegramLoomImages.next(palette), images: { current.images?($0) })
        }
        return [("Current", current), ("Day", make(dayClassicPalette)), ("Night", make(nightAccentPalette))]
    }

    static var completion: LoomCompletionData {
        let loomTheme = liveTheme(telegramLoomUI.context.theme)
        var data = LoomCompletionData(
            prelude: livePrelude,
            colorTokens: loomTheme.colors.keys.sorted(),
            fontStyles: loomTheme.fontSizes.keys.sorted(),
            images: imageNames,
            localizationKeys: localizationKeys,
            libraries: [TelegramReadLibrary.declaration]
        )
        LoomPluginEditor.addReference(to: &data)
        return data
    }

    static var englishStrings: [String: String] {
        guard let url = Bundle.main.url(forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: "en") else { return [:] }
        return autoreleasepool { (NSDictionary(contentsOf: url) as? [String: String]) ?? [:] }
    }

    private static var localizationKeys: [String] {
        #if DEBUG
        return Set(englishStrings.keys).union(LoomLiveRegistry.shared?.localizationKeys(language: "en") ?? []).sorted()
        #else
        return englishStrings.keys.sorted()
        #endif
    }

    private static func liveTheme(_ base: LoomTheme) -> LoomTheme {
        #if DEBUG
        return LoomLiveRegistry.shared?.theme(base) ?? base
        #else
        return base
        #endif
    }

    static var livePrelude: String {
        #if DEBUG
        return LoomLiveRegistry.shared?.prelude ?? LoomPrelude.telegram
        #else
        return LoomPrelude.telegram
        #endif
    }

    static func decodeImage(_ url: URL, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest {
        let active = Atomic(value: true)
        let task = Atomic<ImageDecodeTask?>(value: nil)
        images.async {
            guard active.with({ $0 }) else { return }
            let deliver: (CGImage?) -> Void = { image in
                ImageDecodeMainDelivery.shared.deliver {
                    if active.swap(false) { update(image, false) }
                }
            }
            guard let bytes = isolatedImageData(contentsOf: url) else { deliver(nil); return }
            let decode = ImageDecodeClient.shared.decodeWithRetry(bytes, options: ImageDecodeOptions(thumbnail: false, transform: false)) {
                deliver($0?.image)
            }
            _ = task.swap(decode)
            if !active.with({ $0 }) { task.swap(nil)?.cancel() }
        }
        return LoomImageRequest {
            _ = active.swap(false)
            task.swap(nil)?.cancel()
        }
    }
}
