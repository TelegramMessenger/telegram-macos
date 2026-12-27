import Foundation
import PlatformServices; import Colors
import TelegramTheme
import AppAnalytics
import LoomCore
import LoomUI
import TelegramCore

public enum LoomScreens {
    static func media(_ factory: LoomNativeControlFactory?, fallback: LoomNativeControlFactory?) -> LoomNativeControlFactory? {
        guard let factory else { return fallback }
        guard let fallback else { return factory }
        return { element, changed in factory(element, changed) ?? fallback(element, changed) }
    }

    public static func make(_ source: LoomScreenSource, environment: LoomUIEnvironment, account: AnyObject?, title: String? = nil, buttonTitle: String? = nil, state: [String: Value] = [:], stickers: [TelegramMediaFile] = [], libraries: LoomLibraries? = nil, media: LoomNativeControlFactory? = nil, mediaMeasure: LoomNativeControlMeasure? = nil, layers: LoomHostedLayerFactory? = nil, images: LoomImageSource? = nil, sounds: LoomAudioAssetSource? = nil, hostTextRegistry: LoomHostText? = nil, modal makeModal: ((LoomScreenController, ModalInteractions?, NSSize) -> LoomScreenModal)? = nil, buttonTheme: (() -> ModalTheme)? = nil, presentation: TelegramPresentationTheme? = nil, aboveNativesInScrolls: Bool = false, meta overrides: [String: Value] = [:], onResult: ((Value) -> Void)? = nil, onClose: (() -> Void)? = nil) -> LoomPresentable? {
        guard let screen = try? LoomScreenController(source, environment: environment, state: state, hostTextRegistry: hostTextRegistry) else { return nil }
        screen.account = account
        stickers.forEach { screen.stickerFiles.register($0) }
        screen.aboveNativesInScrolls = aboveNativesInScrolls
        if let title { screen.titleText = title }
        screen.onResult = onResult
        screen.onClose = onClose
        #if DEBUG
        if LoomScreenSource.liveDocuments != nil {
            screen.liveReopen = LoomLiveReopen(overrides: overrides) { [weak account] carried in
                make(source, environment: environment, account: account, title: title, buttonTitle: buttonTitle, state: state.merging(carried) { $1 }, stickers: stickers, libraries: libraries, media: media, mediaMeasure: mediaMeasure, layers: layers, images: images, sounds: sounds, hostTextRegistry: hostTextRegistry, modal: makeModal, buttonTheme: buttonTheme, presentation: presentation, aboveNativesInScrolls: aboveNativesInScrolls, meta: overrides, onResult: onResult, onClose: onClose)
            }
        }
        #endif
        screen.media = Self.media(media, fallback: (account as? LoomUIContextProviding)?.loomMedia)
        if let mediaMeasure { screen.mediaMeasure = mediaMeasure }
        if let libraries { screen.libraries = libraries }
        if let layers { screen.layers = layers }
        if let images { screen.images = images }
        if let sounds { screen.sounds = sounds }
        let meta = screen.meta.merging(overrides) { $1 }
        if let id = source.id { screen.analyticsScreen = AnalyticsScreen(rawValue: meta["analytics"]?.asString ?? id) }
        if meta["presentation"]?.asString == "popover" {
            screen.isPopoverScreen = true
            screen.popoverAutoclose = meta["autoclose"]?.isTruthy ?? true
            screen._frameRect = NSMakeRect(0, 0, CGFloat(meta["width"]?.asDouble ?? 300), CGFloat(meta["height"]?.asDouble ?? 300))
            screen.barHeight = 0
            return screen
        }
        guard meta["presentation"]?.asString == "modal" else { return screen }
        let chromeId = meta["fullScreen"]?.isTruthy == true || meta["sensitive"]?.isTruthy == true ? nil : source.id
        let size = NSMakeSize(CGFloat(meta["width"]?.asDouble ?? LoomSkinHost.modalWidth(chromeId)), CGFloat(meta["height"]?.asDouble ?? 300))
        let interactions = makeModalInteractions(screen: screen, meta: meta, state: state, size: size, buttonTitle: buttonTitle, buttonTheme: buttonTheme, presentation: presentation)
        let modal = makeModal?(screen, interactions, size) ?? LoomScreenModal(screen, modalInteractions: interactions, size: size)
        modal.hidesInactiveHeaderTitle = meta["hidesInactiveHeaderTitle"]?.isTruthy == true
        if let presentation { modal.presentation = presentation }
        if !overrides.isEmpty { modal.meta = meta }
        if modal.showsCloseButton { modal.installCloseButton(presentation: presentation) }
        return modal
    }

    private static func makeModalInteractions(screen: LoomScreenController, meta: LoomRecord, state: [String: Value], size: NSSize, buttonTitle: String?, buttonTheme: (() -> ModalTheme)?, presentation: TelegramPresentationTheme?) -> ModalInteractions? {
        guard let button = buttonTitle ?? meta["button"]?.asString.map({ screen.localize($0) }) else { return nil }
        screen._frameRect = NSRect(origin: .zero, size: size)
        let footer = meta["buttonFooter"]?.asString.flatMap { buttonFooter(screen, slot: $0, width: size.width - 40) }
        let cancel = cancelButtonKey(meta: meta, state: state, document: screen.document).flatMap { $0.isEmpty ? nil : screen.localize($0) }
        let buttonHeight = footer.map { 40 + $0.frame.height + 30 } ?? (stateHeight(meta: meta, state: state, document: screen.document) ?? CGFloat(meta["buttonHeight"]?.asDouble ?? Double(defaultButtonHeight(screen: meta["sensitive"]?.isTruthy == true ? nil : screen.screenId))))
        let configuredInset = meta["buttonInset"]?.asDouble ?? 0
        let buttonInset = configuredInset.isFinite && configuredInset >= 0 ? CGFloat(configuredInset) : 0
        let interactions = ModalInteractions(acceptTitle: button, accept: { [weak screen] in
            let directInput = Platform.current.input.currentEvent?.kind == .mouseUp
            if let modal = screen?.hostModal, modal.usesActivePageChrome { modal.handlePrimary(directInput: directInput) }
            else { screen?.handle("primary", directInput: directInput) }
        }, cancelTitle: cancel, cancel: cancel == nil ? nil : { [weak screen] in
            guard let screen, !screen.handle("cancel") else { return }
            screen.hostModal?.close()
        }, drawBorder: meta["buttonBorder"]?.isTruthy == true, height: buttonHeight, inset: buttonInset, alignCancelLeft: cancel != nil && meta["cancelAlign"]?.asString == "leading", singleButton: cancel == nil, footerView: footer, extraAction: { [weak screen] in
            screen?.handle("extraAction", directInput: Platform.current.input.currentEvent?.kind == .mouseUp)
        }, customTheme: buttonTheme ?? (meta["footerListBackground"] == "card" ? { .init(listBackground: (presentation ?? theme).colors.background) } : nil) ?? { presentation.map { .init(presentation: $0) } ?? .init() })
        if cancel != nil, meta["cancelStyle"]?.asString == "destructive" { interactions.updateFooter { $0.cancelDestructive = true } }
        if cancel != nil, meta["buttonLayout"]?.asString == "glass" {
            interactions.glassButtons = true
            if meta["cancelStyle"]?.asString == "filled" { interactions.filledCancel = true }
        }
        if let flows = meta["contentFlowsBehind"] { interactions.contentFlowsBehind = flows.isTruthy }
        if meta["buttonShadow"]?.isTruthy == true { interactions.shadowAsContentMask = false }
        if case .bool(false)? = meta["footerFade"] {
            interactions.shadowAsContentMask = false
            interactions.showsShadow = false
        }
        return interactions
    }

    static func defaultButtonHeight(screen: String?) -> CGFloat { LoomModals.metric("footerHeight", screen: screen) }

    private static func stateHeight(meta: LoomRecord, state: [String: Value], document: Document) -> CGFloat? {
        guard let slot = meta["buttonHeightState"]?.asString else { return nil }
        return (state[slot] ?? document.state.first { $0.name == slot }?.initial)?.asDouble.flatMap { $0.isFinite && $0 > 0 ? CGFloat($0) : nil }
    }

    static func cancelButtonKey(meta: LoomRecord, state: [String: Value], document: Document) -> String? {
        guard let slot = meta["cancelButtonState"]?.asString, !slot.isEmpty else { return meta["cancelButton"]?.asString }
        switch state[slot] ?? document.state.first(where: { $0.name == slot })?.initial {
        case let .string(key)?: return key
        case .bool(true)?: return meta["cancelButton"]?.asString
        default: return nil
        }
    }

    public static func makePage(_ source: LoomScreenSource, environment: LoomUIEnvironment, account: AnyObject?, state: [String: Value] = [:], libraries: LoomLibraries? = nil, images: LoomImageSource? = nil, sounds: LoomAudioAssetSource? = nil, onClose: (() -> Void)? = nil) -> LoomScreenController? {
        guard let page = try? LoomScreenController(source, environment: environment, state: state) else { return nil }
        page.account = account
        page.media = (account as? LoomUIContextProviding)?.loomMedia
        if let libraries { page.libraries = libraries }
        if let images { page.images = images }
        if let sounds { page.sounds = sounds }
        page.onClose = onClose
        if let id = source.id { page.analyticsScreen = AnalyticsScreen(rawValue: page.meta["analytics"]?.asString ?? id) }
        return page
    }

    public static func page(_ id: String, from root: LoomScreenController, state: [String: Value]) -> LoomScreenController? {
        guard let found = pageSource(id, near: root.screenSource) else { return nil }
        if found.downloaded, LoomDownloadedScreens.refusal(id, source: found.0, libraries: {
            root.libraries.map { root.environment.context.libraries.merged(with: $0) } ?? root.environment.context.libraries
        }) != nil { return nil }
        guard let page = makePage(found.0, environment: root.environment, account: root.account, state: state, sounds: root.sounds) else { return nil }
        var opening = LoomScreenConfiguration(libraries: root.libraries, media: root.media, mediaMeasure: root.mediaMeasure, layers: root.layers, images: root.images)
        let host = (page.meta["host"]?.asString.flatMap(NSClassFromString) as? LoomBoundLibrary.Type)?.init(LoomScreenArguments(environment: root.environment, account: root.account, state: state))
        host?.bind(&opening)
        page.media = opening.media
        if let mediaMeasure = opening.mediaMeasure { page.mediaMeasure = mediaMeasure }
        if let layers = opening.layers { page.layers = layers }
        if let images = opening.images { page.images = images }
        if let libraries = opening.libraries { page.libraries = libraries }
        if let host { (page.hosts, page.onClose) = ([host], host.close); host.attach(page) }
        return page
    }

    static func pageSource(_ id: String, near source: LoomScreenSource) -> (LoomScreenSource, downloaded: Bool)? {
        if case let .bundled(_, bundle) = source,
           bundle.url(forResource: id, withExtension: "loomb", subdirectory: "Loom") != nil || bundle.url(forResource: id, withExtension: "loom", subdirectory: "Loom") != nil {
            return (.bundled(id: id, bundle: bundle), false)
        }
        if let entry = LoomScreenIndex.entry(id) { return (entry.source, false) }
        return LoomDownloadedScreens.addedSource(id, near: source).map { ($0, true) }
    }

    private static func buttonFooter(_ screen: LoomScreenController, slot: String, width: CGFloat) -> LoomView? {
        screen.isModalScreen = true
        _ = screen.view
        guard let text = screen.loomView?.runtime.value(of: slot)?.asString, !text.isEmpty else { return nil }
        return footerView(text: text, width: width, context: screen.environment.context) { [weak screen] url in
            screen?.handle("footerLink", [.string(url)])
        }
    }

    static func footerView(text: String, width: CGFloat, context: LoomUIContext, link: @escaping (String) -> Void) -> LoomView? {
        guard let document = try? LoomScreenSource.bundled(id: "ui.modal.footer", bundle: .module).bundledDocument() else { return nil }
        let view = LoomView(document: document, context: context, initialState: ["text": .string(text), "maxWidth": .double(Double(width))], frame: NSRect(x: 0, y: 0, width: width, height: 400), trust: .app)
        view.backgroundToken = "clear"
        view.acceptsFocus = false
        view.updateNow()
        guard let size = view.element(id: "text")?.frame.size, size.width > 0, size.height > 0 else { return nil }
        view.frame = NSRect(x: 0, y: 0, width: ceil(size.width), height: ceil(size.height))
        view.clipsContent(false)
        view.onEmit = { if $0 == "link", let url = $1.first?.asString { link(url) } }
        return view
    }
}
