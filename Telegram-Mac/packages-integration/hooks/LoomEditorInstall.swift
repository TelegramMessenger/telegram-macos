import Cocoa
import TGUIKit
import AssistantStudio
import ColorPalette
import ImageDecodeXPC
import InputDataUI
import LoomCore
import LoomPlugins
import LoomTelegram
import LoomTelegramAPI
import LoomTools
import LoomUI
import LoomUpdates
import SettingsUI
import SwiftSignalKit
import TelegramTheme

enum LoomEditorTools {
    private static let images = DispatchQueue(label: "loom-editor-images", qos: .userInitiated)

    static func install() {
        LoomEditorView.decodeExternalImage = decodeImage
        TelegramLoomPlugins.installDeveloperHooks()
        #if !APP_STORE
        DeveloperLoomTools.showsInGeneralSettings = true
        #endif
        LoomDeveloperHooks.screens = { screenHost }
        LoomDeveloperHooks.screenCompletion = { completion }
        LoomDeveloperHooks.fetchScreens = { done in fetchScreens(done) }
        LoomDeveloperHooks.previewConfiguration = { target in previewConfiguration(target) }
        LoomDemoBrowser.install()
        LoomEditorPermissions.install()
        #if DEBUG
        bundledSourcesQueue.async {
            let empty = bundledSources.isEmpty
            DispatchQueue.main.async {
                if empty {
                    loomBaselineSources()?.cached { catalog in baseline = catalog }
                }
            }
        }
        #else
        if bundledSources.isEmpty {
            loomBaselineSources()?.cached { catalog in baseline = catalog }
        }
        #endif
    }

    static var imageNames: [String] {
        (["next"] + Array(loomNamedImages(check: nil, icons: theme.icons, upright: { $0 }).keys)).sorted()
    }

    private static var baseline: LoomBaselineSources.Catalog?

    private static let bundledSourcesQueue = DispatchQueue(label: "loom-editor-catalog", qos: .utility)
    private static let bundledSourcesLock = NSLock()
    private static var scannedSources: [String: URL]?

    private static var bundledSources: [String: URL] {
        bundledSourcesLock.lock()
        defer { bundledSourcesLock.unlock() }
        if let scannedSources {
            return scannedSources
        }
        let found = Dictionary(LoomScreenCatalog.bundledScreens().filter { $0.url.pathExtension == "loom" }.map { ($0.id, $0.url) }, uniquingKeysWith: { first, _ in first })
        scannedSources = found
        return found
    }

    static var screenSources: [String: URL] {
        guard bundledSources.isEmpty else {
            #if DEBUG
            if let registry = LoomLiveRegistry.shared {
                return bundledSources.reduce(into: [:]) { out, entry in out[entry.key] = registry.sourceURL(for: entry.key) ?? entry.value }
            }
            #endif
            return bundledSources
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
            return LoomDemoBrowser.previewConfiguration(page)
        case let .screen(id, source):
            telegramLoomUI.refresh()
            let account = appDelegate?.activeContext(for: nil)
            guard let url = screenSources[id], var config = LoomScreenCatalog.editorConfiguration(id: id, bundledURL: url, environment: telegramLoomUI, completion: completion, themes: themes, account: account) else { return nil }
            if let account { attachAccountMedia(&config, account: account) }
            config.source = source
            return config
        }
    }

    private static func fetchScreens(_ done: @escaping () -> Void) {
        guard bundledSources.isEmpty, let sources = loomBaselineSources() else { return done() }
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
        guard let modal = LoomScreens.modal("developer.loomsources", environment: telegramLoomUI, account: account, state: ["build": .string(build)], native: native) as? LoomModalController else { return }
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
        showModal(with: modal, for: window)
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

    static func attachAccountMedia(_ config: inout LoomEditorConfiguration, account: AccountContext) {
        config.media = account.loomMedia
        config.images = account.loomImages
    }

    static var themes: [(name: String, theme: LoomTheme)] {
        let current = liveTheme(telegramLoomUI.context.theme)
        func make(_ palette: ColorPalette) -> LoomTheme {
            let next = TelegramThemeHooks.shared.image(.iconGeneralNext).precomposed(palette.grayText.withAlphaComponent(0.5))
            return LoomTheme.telegram(palette, nextIcon: next, images: { current.images?($0) })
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

    private static var livePrelude: String {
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

extension LoomScreenCatalog {
    static func editorConfiguration(id: String, bundledURL: URL, binaryURL: URL? = nil, environment: LoomUIEnvironment, completion: LoomCompletionData, themes: [(name: String, theme: LoomTheme)] = [], state: [String: Value] = [:], account: AccountContext? = nil) -> LoomEditorConfiguration? {
        var context = environment.context
        var resolver = environment.resolver
        if let account {
            let libraries = account.telegramReadLibraries()
            context.libraries = context.libraries.merged(with: libraries)
            resolver.libraries = resolver.libraries.merged(with: libraries)
        }
        guard var config = LoomEditorConfiguration.bundledScreen(id: id, bundledURL: bundledURL, binaryURL: binaryURL, resolver: resolver, context: context, completion: completion, themes: themes, state: state) else { return nil }
        if config.trust == .app {
            let source = config.source
            config.trustedSource = source
        }
        return config
    }
}
