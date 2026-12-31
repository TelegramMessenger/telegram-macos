import Foundation; import LoomCore
import class LoomApp.Page
import LoomUI
import SwiftSignalKit
import TelegramTheme
import PlatformServices; import Colors

public final class LoomEmbeddedScreen {
    let application: LoomApplicationPage
    public var platformView: LoomPlatformView { application.platformView }
    let legacyView: LoomView!
    public var view: LoomView { legacyView }
    public var appPage: Page? { application.page }
    public let source: LoomScreenSource
    public private(set) var document: Document
    public weak var account: AnyObject?
    public var externalScroll: ((PlatformInputEvent) -> Bool)?
    public var bindLazyRowResources: ((LoomView) -> Void)?
    public var onEvent: ((String, [Value]) -> Void)? {
        get { application.onEvent }
        set { application.onEvent = newValue }
    }

    public var presentationOverride: TelegramPresentationTheme? {
        didSet {
            guard presentationOverride !== oldValue else { return }
            applyPreparedAppearance((styled(overridden(appliedAppearance) ?? environment.currentContext), false))
            Self.releaseUnusedOverrideContext()
        }
    }

    public var trust: LoomTrust { source.trust(for: origin, resolver: environment.resolver) }

    private let environment: LoomUIEnvironment
    private let libraries: LoomLibraries?
    private var skinGeneration = LoomSkinHost.generation
    private var origin: LoomScreenOrigin
    private var appliedAppearance: Appearance
    private var appliedTheme: ObjectIdentifier
    private let appearanceDisposable = MetaDisposable()
    private(set) var overrideSubscription: LoomOverrideWatcher.Subscription?
    #if DEBUG
    private var checkoutSubscription: LoomLiveRevisions.Subscription?
    #endif
    static let live = NSHashTable<LoomEmbeddedScreen>.weakObjects()

    public static var visible: [LoomEmbeddedScreen] { live.allObjects.filter { $0.platformView.window?.isVisible == true && !$0.platformView.isHiddenOrHasHiddenAncestor } }

    public var isOverridden: Bool { if case .override = origin { true } else { false } }

    public convenience init?(_ source: LoomScreenSource, environment: LoomUIEnvironment, account: AnyObject?, frame: NSRect, state: [String: Value] = [:], libraries: LoomLibraries? = nil, images: LoomImageSource? = nil, media: LoomNativeControlFactory? = nil, mediaMeasure: LoomNativeControlMeasure? = nil, layers: LoomHostedLayerFactory? = nil, automaticallyUpdatesAppearance: Bool = true, prefetchImages: Bool = true, rendersInitially: Bool = true, hostTextRegistry: LoomHostText? = nil, bundledFallback: Document? = nil, mountsPlatformView: Bool = false) {
        self.init(source, environment: environment, account: account, frame: frame, state: state, libraries: libraries, images: images, media: media, mediaMeasure: mediaMeasure, layers: layers, initialAppearance: appAppearance, appearance: automaticallyUpdatesAppearance ? appearanceSignal : .complete(), prefetchImages: prefetchImages, rendersInitially: rendersInitially, hostTextRegistry: hostTextRegistry, bundledFallback: bundledFallback, mountsPlatformView: mountsPlatformView)
    }

    init?(_ source: LoomScreenSource, environment: LoomUIEnvironment, account: AnyObject?, frame: NSRect, state: [String: Value] = [:], libraries: LoomLibraries? = nil, images: LoomImageSource? = nil, media: LoomNativeControlFactory? = nil, mediaMeasure: LoomNativeControlMeasure? = nil, layers: LoomHostedLayerFactory? = nil, initialAppearance: Appearance, appearance: Signal<Appearance, NoError>, prefetchImages: Bool = true, rendersInitially: Bool = true, hostTextRegistry: LoomHostText? = nil, bundledFallback: Document? = nil, mountsPlatformView: Bool = false) {
        let resolver = environment.resolver
        guard let resolved = try? source.resolveInitial(with: resolver, bundledFallback: bundledFallback) else { return nil }
        (self.source, document, origin) = (source, resolved.document, resolved.origin)
        (self.environment, self.libraries) = (environment, libraries)
        (appliedAppearance, appliedTheme) = (initialAppearance, ObjectIdentifier(initialAppearance.presentation))

        let base = environment.currentContext
        if prefetchImages, let prefetch = base.theme.prefetchImages {
            LoomScreenSource.prefetchImages(resolved.origin == .bundled ? source.id : nil, resolved.document, asyncInDebug: false, prefetch: prefetch)
        }
        var initialState = state
        if let slot = resolved.document.meta["widthState"]?.asString { initialState[slot] = .int(Int(frame.width)) }
        if let slot = resolved.document.meta["heightState"]?.asString { initialState[slot] = .int(Int(frame.height)) }

        let accountContext = account as? LoomUIContextProviding
        let hosted = LoomApplicationPage(id: source.id, document: resolved.document, context: source.viewContext(base, document: resolved.document, origin: resolved.origin, libraries: libraries, resolver: resolver), initialState: initialState, frame: frame, images: images ?? accountContext?.loomImages, media: LoomScreens.media(media, fallback: accountContext?.loomMedia), layers: layers, trust: source.trust(for: resolved.origin, resolver: resolver), hostTextRegistry: hostTextRegistry)
        let view = hosted.view
        guard hosted.platformView != nil, view != nil || (mountsPlatformView && hosted.page != nil) else { return nil }
        (application, legacyView, self.account) = (hosted, view, account)
        Self.live.add(self)
        if let view {
            view.adoptBacking(of: nil)
            if let mediaMeasure { view.mediaMeasure = mediaMeasure }
            view.applyScreenDefaults(from: resolved.document)
            view.hostedViewsFollowScroll = true
            view.shouldScroll = { [weak self, weak view] event in
                if (view?.window as? HandlerWindow)?.inLiveSwiping == true { return false }
                return event.platformEvent.flatMap { self?.externalScroll?($0) } != true
            }
        }

        appearanceDisposable.set((appearance |> deliverOnMainQueue).start(next: { [weak self] appearance in
            if let self, let refresh = self.prepareAppearance(appearance) { self.applyPreparedAppearance(refresh) }
        }))
        if let watched = resolved.watched, let directory = resolver.directory {
            overrideSubscription = source.observeOverrides(id: watched.id, bundled: watched.bundled, resolver: resolver, directory: directory) { [weak self] document, origin in
                self?.applyOverride(document, origin: origin, id: watched.id)
            }
        }
        #if DEBUG
        checkoutSubscription = source.observeCheckout { [weak self] in
            guard let self, let reloaded = source.resolveReload(with: resolver, refreshUserPrelude: true) else { return }
            self.applyOverride(reloaded.document, origin: reloaded.origin, id: reloaded.id)
        }
        #endif
        hosted.startSources()
        if !hosted.handle("appear"), rendersInitially { view?.updateNow() }
    }

    deinit {
        appearanceDisposable.dispose()
        if Thread.isMainThread { Self.releaseUnusedOverrideContext() }
        else { DispatchQueue.main.async { Self.releaseUnusedOverrideContext() } }
    }

    @discardableResult
    public func handle(_ name: String, _ arguments: [Value] = []) -> Bool { application.handle(name, arguments) }

    public func performPresentationUpdate(appearance: Appearance, _ changes: (LoomTheme) -> Void) {
        let refresh = prepareAppearance(appearance)
        if let view = legacyView {
            view.performPresentationUpdate {
                changes(refresh?.context.theme ?? view.theme)
                if let refresh { applyPreparedAppearance(refresh) }
            }
        } else {
            changes(refresh?.context.theme ?? environment.currentContext.theme)
            if let refresh { applyPreparedAppearance(refresh) }
        }
    }

    private func prepareAppearance(_ appearance: Appearance) -> (context: LoomUIContext, refreshesContext: Bool)? {
        let presentation = ObjectIdentifier(appearance.presentation)
        if appliedAppearance == appearance, appliedTheme == presentation { return nil }
        let refreshesContext = appliedAppearance.language !== appearance.language || appliedAppearance.timeZone != appearance.timeZone
        (appliedAppearance, appliedTheme) = (appearance, presentation)
        let base = overridden(appearance) ?? (refreshesContext ? environment.refresh() : environment.refreshTheme())
        return (refreshesContext ? viewContext(base) : styled(base), refreshesContext)
    }

    private func styled(_ context: LoomUIContext) -> LoomUIContext {
        LoomSkinHost.apply(context, id: source.id, document: document, origin: origin)
    }

    private func overridden(_ appearance: Appearance) -> LoomUIContext? {
        presentationOverride.flatMap { $0 === appearance.presentation ? nil : Self.overrideContext($0, language: appearance.language) }
    }

    private static weak var overridePresentation: TelegramPresentationTheme?
    private static weak var overrideLanguage: AnyObject?
    private(set) static var overrideCache: LoomUIContext?

    static func releaseUnusedOverrideContext() {
        guard overrideCache != nil else { return }
        if let presentation = overridePresentation,
           live.allObjects.contains(where: { $0.presentationOverride === presentation }) || LoomScreenController.live.allObjects.contains(where: { $0.presentationOverride === presentation }) { return }
        (overridePresentation, overrideLanguage, overrideCache) = (nil, nil, nil)
    }

    static func overrideContext(_ presentation: TelegramPresentationTheme, language: AnyObject) -> LoomUIContext? {
        if overridePresentation === presentation, overrideLanguage === language, let cached = overrideCache { return cached }
        guard let context = InputDataUIHooks.loomEnvironment(presentation)?.context else { return nil }
        (overridePresentation, overrideLanguage, overrideCache) = (presentation, language, context)
        return context
    }

    private func applyPreparedAppearance(_ refresh: (context: LoomUIContext, refreshesContext: Bool)) {
        application.update(context: refresh.context, themeOnly: !refresh.refreshesContext)
    }

    static func reloadDownloadedScreens(_ ids: Set<String>) {
        for screen in live.allObjects {
            guard let id = screen.source.id, ids.contains(id), case .bundled = screen.source,
                  let reloaded = screen.source.resolveReload(with: screen.environment.resolver) else { continue }
            screen.applyOverride(reloaded.document, origin: reloaded.origin, id: reloaded.id)
        }
    }

    private func applyOverride(_ document: Document, origin: LoomScreenOrigin, id: String) {
        guard LoomScreenSource.acceptsOverride(origin, id: id) else { return }
        guard document != self.document || self.origin != origin || skinGeneration != LoomSkinHost.generation else { return }
        (skinGeneration, self.document, self.origin) = (LoomSkinHost.generation, document, origin)
        legacyView?.trust = trust
        #if DEBUG
        legacyView?.applyScreenDefaults(from: document, resetBackground: true)
        #endif
        application.reload(context: viewContext(environment.currentContext), document: document, bindLazyRowResources: bindLazyRowResources)
    }

    private func viewContext(_ base: LoomUIContext) -> LoomUIContext { source.viewContext(base, document: document, origin: origin, libraries: libraries, resolver: environment.resolver) }
}

extension LoomScreenController {
    public static func account(of view: PlatformHost) -> AnyObject? {
        owner(of: view)?.account ?? LoomEmbeddedScreen.live.allObjects.first { $0.platformView === view }?.account
    }
}
