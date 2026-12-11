import Cocoa
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramTheme
import LoomNative

public final class LoomEmbeddedScreen {
    public let view: LoomView
    public let source: LoomScreenSource
    public private(set) var document: Document
    public weak var account: AnyObject?
    public var externalScroll: ((NSEvent) -> Bool)?
    public var onEvent: ((String, [Value]) -> Void)?

    public var presentationOverride: TelegramPresentationTheme? {
        didSet {
            guard presentationOverride !== oldValue else { return }
            applyPresentationOverride()
            Self.releaseUnusedOverrideContext()
        }
    }

    public var trust: LoomTrust {
        Self.trust(for: origin, id: source.id, resolver: environment.resolver)
    }

    private let environment: LoomUIEnvironment
    private let libraries: LoomLibraries?
    private var origin: LoomScreenOrigin
    private var appliedAppearance: Appearance
    private var appliedThemeAndLanguage: (theme: ObjectIdentifier, language: ObjectIdentifier)
    private let appearanceDisposable = MetaDisposable()
    private(set) var overrideSubscription: LoomOverrideWatcher.Subscription?
    #if DEBUG
    private var checkoutSubscription: LoomLiveRevisions.Subscription?
    #endif
    static let live = NSHashTable<LoomEmbeddedScreen>.weakObjects()

    public static var visible: [LoomEmbeddedScreen] {
        live.allObjects.filter { $0.view.window?.isVisible == true && !$0.view.isHiddenOrHasHiddenAncestor }
    }

    public var isOverridden: Bool {
        if case .override = origin {
            return true
        }
        return false
    }

    public convenience init?(_ source: LoomScreenSource, environment: LoomUIEnvironment, account: AnyObject?, frame: NSRect, state: [String: Value] = [:], libraries: LoomLibraries? = nil, images: LoomImageSource? = nil, media: LoomNativeControlFactory? = nil, mediaMeasure: LoomNativeControlMeasure? = nil, layers: LoomHostedLayerFactory? = nil, automaticallyUpdatesAppearance: Bool = true, prefetchImages: Bool = true, rendersInitially: Bool = true, hostTextRegistry: LoomHostText? = nil) {
        self.init(source, environment: environment, account: account, frame: frame, state: state, libraries: libraries, images: images, media: media, mediaMeasure: mediaMeasure, layers: layers, initialAppearance: appAppearance, appearance: automaticallyUpdatesAppearance ? appearanceSignal : .complete(), prefetchImages: prefetchImages, rendersInitially: rendersInitially, hostTextRegistry: hostTextRegistry)
    }

    init?(_ source: LoomScreenSource, environment: LoomUIEnvironment, account: AnyObject?, frame: NSRect, state: [String: Value] = [:], libraries: LoomLibraries? = nil, images: LoomImageSource? = nil, media: LoomNativeControlFactory? = nil, mediaMeasure: LoomNativeControlMeasure? = nil, layers: LoomHostedLayerFactory? = nil, initialAppearance: Appearance, appearance: Signal<Appearance, NoError>, prefetchImages: Bool = true, rendersInitially: Bool = true, hostTextRegistry: LoomHostText? = nil) {
        guard let bundled = try? source.bundledDocument() else { return nil }
        let resolver = environment.resolver
        let watchedId = bundled.meta["sensitive"]?.isTruthy == true ? nil : source.id
        let document: Document
        let origin: LoomScreenOrigin
        if let id = watchedId {
            if resolver.directory != nil, let text = source.bundledSource {
                resolver.exportDefault(id: id, source: text)
            }
            (document, origin) = resolver.resolve(id: id, bundled: bundled)
            if case let .rejectedOverride(url, reason) = origin {
                NSLog("Loom screen %@ ignores %@: %@", id, url.path, reason)
            }
            if case let .userPreludeFallback(url, reason) = origin {
                NSLog("Loom screen %@ shows its served document without %@: %@", id, url.path, reason)
            }
        } else {
            (document, origin) = (bundled, .bundled)
        }

        self.source = source
        self.document = document
        self.origin = origin
        self.environment = environment
        self.libraries = libraries
        self.appliedAppearance = initialAppearance
        self.appliedThemeAndLanguage = Self.identities(of: initialAppearance)

        let base = environment.tracksTheme ? environment.refreshTheme() : environment.context
        if prefetchImages, let prefetch = base.theme.prefetchImages {
            prefetch(Self.imageNames(origin == .bundled ? source.id : nil, document))
        }
        var initialState = state
        if let slot = document.meta["widthState"]?.asString { initialState[slot] = .int(Int(frame.width)) }
        if let slot = document.meta["heightState"]?.asString { initialState[slot] = .int(Int(frame.height)) }

        let accountContext = account as? LoomUIContextProviding
        let accountMedia = accountContext?.loomMedia
        let imageSource = images ?? accountContext?.loomImages
        let mediaFactory: LoomNativeControlFactory?
        if let media {
            mediaFactory = { element, changed in media(element, changed) ?? accountMedia?(element, changed) }
        } else {
            mediaFactory = accountMedia
        }
        let view = LoomView(document: document, context: Self.viewContext(base, libraries: libraries, origin: origin, resolver: resolver), initialState: initialState, frame: frame, images: imageSource, media: mediaFactory, layers: layers, trust: Self.trust(for: origin, id: source.id, resolver: resolver), startsSources: false, rendersInitially: false, hostTextRegistry: hostTextRegistry)
        self.view = view
        self.account = account
        Self.live.add(self)
        view.adoptBacking(of: NSApp.keyWindow ?? NSApp.mainWindow)
        if let mediaMeasure { view.mediaMeasure = mediaMeasure }
        view.structuralAnimation = document.meta["structuralAnimation"]?.asDouble ?? 0.2
        if let background = document.meta["background"]?.asString { view.backgroundToken = background }
        view.acceptsFocus = document.meta["acceptsFocus"]?.isTruthy ?? true
        view.hostedViewsFollowScroll = true
        view.shouldScroll = { [weak self, weak view] event in
            if (view?.window as? Window)?.inLiveSwiping == true { return false }
            return self?.externalScroll?(event) != true
        }
        view.onEmit = { [weak self] in self?.onEvent?($0, $1) }

        appearanceDisposable.set((appearance |> deliverOnMainQueue).start(next: { [weak self] appearance in
            self?.applyAppearance(appearance)
        }))
        if let id = watchedId, let directory = resolver.directory {
            overrideSubscription = LoomOverrideWatcher.shared(directory).subscribe(id: id) { [weak self] in
                #if DEBUG
                let baseline = (try? source.bundledDocument()) ?? bundled
                guard baseline.meta["sensitive"]?.isTruthy != true else { return }
                #else
                let baseline = bundled
                #endif
                let (document, origin) = resolver.resolve(id: id, bundled: baseline)
                DispatchQueue.main.async { self?.applyOverride(document, origin: origin, id: id) }
            }
        }
        #if DEBUG
        checkoutSubscription = source.observeCheckout { [weak self] in
            guard let self, let id = source.id, let bundled = try? source.bundledDocument() else { return }
            if resolver.userPrelude?.isActive == true { resolver.userPrelude?.refresh(ids: [id]) }
            let (document, origin) = bundled.meta["sensitive"]?.isTruthy == true ? (bundled, .bundled) : resolver.resolve(id: id, bundled: bundled)
            self.applyOverride(document, origin: origin, id: id)
        }
        #endif
        view.startSources()
        if rendersInitially {
            view.updateNow()
        }
        view.handle("appear")
    }

    deinit {
        appearanceDisposable.dispose()
        if Thread.isMainThread {
            LoomEmbeddedScreen.releaseUnusedOverrideContext()
        } else {
            DispatchQueue.main.async { LoomEmbeddedScreen.releaseUnusedOverrideContext() }
        }
    }

    @discardableResult
    public func handle(_ name: String, _ arguments: [Value] = []) -> Bool {
        view.handle(name, arguments)
    }

    private static func trust(for origin: LoomScreenOrigin, id: String?, resolver: LoomScreenResolver) -> LoomTrust {
        switch origin {
        case .override, .userPrelude: return resolver.documentTrust
        case .bundled, .rejectedOverride, .userPreludeFallback: return id == nil ? .user : .app
        }
    }

    private static var imageNames: [String: [String]] = [:]

    private static func imageNames(_ id: String?, _ document: Document) -> [String] {
        #if DEBUG
        if LoomScreenSource.liveDocuments != nil { return LoomThemeImages.names(in: document) }
        #endif
        guard let id else { return LoomThemeImages.names(in: document) }
        if let names = imageNames[id] { return names }
        let names = LoomThemeImages.names(in: document)
        imageNames[id] = names
        return names
    }

    private static func viewContext(_ base: LoomUIContext, libraries: LoomLibraries?, origin: LoomScreenOrigin, resolver: LoomScreenResolver) -> LoomUIContext {
        var context = base
        if let libraries { context.libraries = base.libraries.merged(with: libraries) }
        if origin.isUserChange, resolver.refusesSensitive { context.libraries = context.libraries.refusingSensitive() }
        return context
    }

    private static func identities(of appearance: Appearance) -> (theme: ObjectIdentifier, language: ObjectIdentifier) {
        (ObjectIdentifier(appearance.presentation), ObjectIdentifier(appearance.language))
    }

    public func performPresentationUpdate(appearance: Appearance, _ changes: (LoomTheme) -> Void) {
        let refresh = prepareAppearance(appearance)
        view.performPresentationUpdate {
            changes(refresh?.context.theme ?? view.theme)
            if let refresh { applyPreparedAppearance(refresh) }
        }
    }

    private func prepareAppearance(_ appearance: Appearance) -> (context: LoomUIContext, refreshesLanguage: Bool)? {
        let identities = Self.identities(of: appearance)
        if appliedAppearance == appearance, appliedThemeAndLanguage == identities { return nil }
        let languageChanged = appliedThemeAndLanguage.language != identities.language
        appliedAppearance = appearance
        appliedThemeAndLanguage = identities
        if let override = presentationOverride, override !== appearance.presentation, let context = Self.overrideContext(override, language: identities.language) {
            return languageChanged ? (Self.viewContext(context, libraries: libraries, origin: origin, resolver: environment.resolver), true) : (context, false)
        }
        if languageChanged {
            return (Self.viewContext(environment.refresh(), libraries: libraries, origin: origin, resolver: environment.resolver), true)
        }
        return (environment.refreshTheme(), false)
    }

    private func applyPresentationOverride() {
        if let override = presentationOverride, override !== appliedAppearance.presentation, let context = Self.overrideContext(override, language: appliedThemeAndLanguage.language) {
            view.update(theme: context)
        } else {
            view.update(theme: environment.tracksTheme ? environment.refreshTheme() : environment.context)
        }
    }

    private static weak var overridePresentation: TelegramPresentationTheme?
    private(set) static var overrideCache: (language: ObjectIdentifier, context: LoomUIContext)?

    static func releaseUnusedOverrideContext() {
        guard overrideCache != nil else { return }
        if let presentation = overridePresentation, live.allObjects.contains(where: { $0.presentationOverride === presentation }) { return }
        overridePresentation = nil
        overrideCache = nil
    }

    private static func overrideContext(_ presentation: TelegramPresentationTheme, language: ObjectIdentifier) -> LoomUIContext? {
        if overridePresentation === presentation, let cached = overrideCache, cached.language == language {
            return cached.context
        }
        guard let context = InputDataUIHooks.shared.loomEnvironment(presentation)?.context else { return nil }
        overridePresentation = presentation
        overrideCache = (language, context)
        return context
    }

    private func applyPreparedAppearance(_ refresh: (context: LoomUIContext, refreshesLanguage: Bool)) {
        if refresh.refreshesLanguage {
            view.update(context: refresh.context)
        } else {
            view.update(theme: refresh.context)
        }
    }

    private func applyAppearance(_ appearance: Appearance) {
        if let refresh = prepareAppearance(appearance) { applyPreparedAppearance(refresh) }
    }

    static func reloadDownloadedScreens(_ ids: Set<String>) {
        imageNames = imageNames.filter { !ids.contains($0.key) }
        for screen in live.allObjects {
            guard let id = screen.source.id, ids.contains(id), case .bundled = screen.source, let bundled = try? screen.source.bundledDocument() else { continue }
            let (document, origin) = bundled.meta["sensitive"]?.isTruthy == true ? (bundled, .bundled) : screen.environment.resolver.resolve(id: id, bundled: bundled)
            screen.applyOverride(document, origin: origin, id: id)
        }
    }

    private func applyOverride(_ document: Document, origin: LoomScreenOrigin, id: String) {
        if case let .rejectedOverride(url, reason) = origin, !LoomScreenResolver.isOutdated(origin) {
            NSLog("Loom screen %@ keeps its document, ignoring %@: %@", id, url.path, reason)
            return
        }
        guard document != self.document else { return }
        self.document = document
        self.origin = origin
        view.trust = trust
        #if DEBUG
        view.structuralAnimation = document.meta["structuralAnimation"]?.asDouble ?? 0.2
        view.backgroundToken = document.meta["background"]?.asString ?? "background"
        view.acceptsFocus = document.meta["acceptsFocus"]?.isTruthy ?? true
        view.reload(context: Self.viewContext(environment.context, libraries: libraries, origin: origin, resolver: environment.resolver), document: document)
        #else
        view.update(context: Self.viewContext(environment.context, libraries: libraries, origin: origin, resolver: environment.resolver), document: document)
        #endif
    }
}

extension LoomScreenController {
    public static func account(of view: NSView) -> AnyObject? {
        owner(of: view)?.account ?? LoomEmbeddedScreen.live.allObjects.first { $0.view === view }?.account
    }
}
