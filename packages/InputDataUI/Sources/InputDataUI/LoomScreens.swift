import SwiftSignalKit
import ColorPalette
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
        let size = NSMakeSize(CGFloat(meta["width"]?.asDouble ?? LoomSkinHost.modalWidth(source.id)), CGFloat(meta["height"]?.asDouble ?? 300))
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
        guard let text = screen.slotValue(slot)?.asString, !text.isEmpty else { return nil }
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
        guard let size = view.pageRect(id: "text")?.size, size.width > 0, size.height > 0 else { return nil }
        view.frame = NSRect(x: 0, y: 0, width: ceil(size.width), height: ceil(size.height))
        view.clipsContent(false)
        view.onEmit = { if $0 == "link", let url = $1.first?.asString { link(url) } }
        return view
    }

    private static var activePanel: LoomScreenController?

    public static var supportsPanelGlass: Bool { System.liquidGlass && System.liquidGlassAvailable && LoomMenuPanel.supportsGlass }

    public static func panelRect(_ rect: CGRect) -> Value {
        ["x": .double(rect.minX), "y": .double(rect.minY), "width": .double(rect.width), "height": .double(rect.height)]
    }

    private static func panelRect(_ value: Value?) -> CGRect? {
        guard case let .record(fields)? = value,
              let x = fields["x"]?.asFiniteDouble, let y = fields["y"]?.asFiniteDouble,
              let width = fields["width"]?.asFiniteDouble, let height = fields["height"]?.asFiniteDouble,
              width > 0, height > 0 else { return nil }
        return CGRect(x: x, y: y, width: width, height: height)
    }

    public static func panel(_ screen: LoomScreenController, from anchor: PlatformHost?, parent: HandlerWindow?, named name: String,
                             document: LoomScreenSource, state: [String: Value] = [:]) -> Bool {
        guard let anchor, let parent, let host = parent.contentHost, let source = anchor.hostWindow, let opener = source as? LoomPlatformWindow,
              let motion = LoomEmbeddedScreen(document, environment: screen.environment, account: nil, frame: CGRect(x: 0, y: 0, width: 1, height: 1),
                                              automaticallyUpdatesAppearance: false, prefetchImages: false, rendersInitially: false, mountsPlatformView: true),
              motion.handle("place", [panelRect(source.convertToScreen(anchor.rect(anchor.bounds, toHost: nil))),
                                      .double(anchor.frame.width), .double(anchor.frame.height), .record(state),
                                      panelRect(source.visibleScreenFrame ?? source.frame), .bool(Hosts.current.flipsScreenY)]),
              case let .record(placement)? = motion.application.value(of: "placement"),
              let frame = panelRect(placement["window"]), let strip = panelRect(placement["bar"]),
              let inset = placement["inset"]?.asFiniteDouble, let radius = placement["radius"]?.asFiniteDouble else {
            screen.didRemovedFromStack()
            return false
        }
        let menu = LoomAppMenu.presenter(for: anchor), wasVisible = opener.isVisible
        let bar = source.convertToScreen(anchor.rect(strip, toHost: nil))
        let previous = activePanel
        activePanel = screen
        previous?.leave()
        let content = screen.view
        content.frame = content.bounds
        let colors = (screen.presentationOverride ?? theme).colors, material = state["material"]?.asString
        let backdrop: LoomMenuPanel.Backdrop = material == "glass" ? .glass : material == "blur" ? .blur : .veil
        let glass = backdrop == .glass
        let panel = LoomMenuPanel(content: content, backdrop: backdrop, dark: colors.isDark, fill: PlatformColor.clear.cgColor,
                                  glassTint: colors.glassTintColor?.cgColor, scale: System.backingScale, cornerRadius: radius,
                                  rim: glass, shadow: glass ? .glassMenu : nil, glassHostsContent: false, rasterizesVeil: false)
        panel.frame = content.bounds
        (panel.bodyRect, panel.clipsContentHitsToReveal) = (content.bounds.offsetBy(dx: inset, dy: inset), true)
        panel.layer?.backgroundColor = nil
        content.layer?.isOpaque = false
        content.layer?.opacity = 0
        let window = Hosts.current.popupWindow(frame), tint = glass ? nil : SimpleLayer()
        window.fill(with: panel, named: name)
        withoutLayerActions {
            panel.view.alphaValue = glass ? 0 : 1
            guard let tint else { return }
            tint.frame = panel.view.convert(window.convertFromScreen(bar), from: nil)
            panel.backdropRect = tint.frame
            tint.backgroundColor = colors.backdropColor(nativeGlass: false, blur: System.blurEnabled).cgColor
            tint.cornerRadius = radius
            if #available(macOS 10.15, *) { tint.cornerCurve = .continuous }
            panel.layer?.addSublayer(tint)
        }
        if wasVisible || !Platform.isHeadless { window.show(below: opener) }
        let shield = motion.platformView, routing = DisposableSet()
        shield.frame = host.bounds
        shield.firstMouse = { _ in false }
        host.attachSlot(shield, below: nil)
        shield.updateNow()
        let ownsFocus = { window.isKeyWindow || parent.isKeyWindow }
        var onClose = menu?.onClose
        menu?.onClose = { [weak screen] in
            onClose?()
            if let screen, activePanel === screen { screen.leave() }
        }
        screen.popFromStack = { [weak screen, weak menu] in
            guard let screen, screen.popFromStack != nil else { return }
            screen.popFromStack = nil
            if let onClose { menu?.onClose = onClose }
            let replaced = activePanel !== screen
            if !replaced { activePanel = nil }
            routing.dispose()
            for target: HandlerWindow in [parent, window] { target.removeAllHandlers(for: motion) }
            shield.removeFromSuperview()
            Analytics.shared.screens.hideStandalone(owner: screen)
            screen.didRemovedFromStack()
            if !replaced { menu?.close() }
            guard !replaced, ownsFocus(), motion.handle("close"), motion.application.value(of: "result") == .bool(true) else { return window.orderOut(nil) }
            let leave = { ownsFocus() ? window.leave(restoring: parent) : window.orderOut(nil) }
            if window.isVisible && !Platform.current.accessibility.reduceMotion,
               shield.playKeyframes(of: "dismiss", onto: panel.view, holdsLastFrame: true, completion: leave) { return }
            leave()
        }
        for target: HandlerWindow in [parent, window] {
            target.set(target === parent ? .All : .Escape, nil, with: motion, priority: target === parent ? .supreme : .modal) { [weak screen] event in
                guard event.keyPress == 53, let screen else { return .rejected }
                let handled = screen.didSetReady && screen.runKey("escape")
                if motion.handle("escape", [.bool(handled)]) ? motion.application.value(of: "result") == .bool(true) : !handled { screen.leave() }
                return .invoked
            }
        }
        for kind: PlatformEventKind in [.mouseUp, .rightMouseUp] {
            window.set(kind, with: motion, priority: .supreme) { [weak screen] event in
                if let hit = panel.view.hitTest(event.locationInWindow), hit === content || hit.isDescendant(of: content) { return .rejected }
                screen?.leave()
                return .invoked
            }
        }
        for kind: PlatformEventKind in [.mouseDown, .rightMouseDown, .mouseUp, .rightMouseUp] {
            parent.set(kind, with: motion, priority: .supreme) { [weak screen] event in
                let pressed = event.kind == .mouseDown || event.kind == .rightMouseDown
                guard motion.handle("parentPointer", [.bool(pressed)]) ? motion.application.value(of: "dismissFromParent") == .bool(true) : !pressed else { return .rejected }
                screen?.leave()
                return .invoked
            }
        }
        func lostFocus(inPanel: Bool) {
            guard activePanel === screen, !inPanel || !window.isKeyWindow,
                  motion.handle("focusLost", [.bool(inPanel), .bool(window.canBecomeKey)])
                  ? motion.application.value(of: "result") == .bool(true) : inPanel == window.canBecomeKey else { return }
            screen.leave()
        }
        var initial = true
        routing.add(parent.keyWindowUpdater.start(next: { key in
            if !initial && !key { lostFocus(inPanel: false) }
            initial = false
        }))
        routing.add(window.keyWindowUpdater.start(next: { key in
            if !key && window.canBecomeKey { DispatchQueue.main.async { lostFocus(inPanel: true) } }
        }))
        routing.add((screen.ready.get() |> take(1)).start(next: { _ in
            guard activePanel === screen else { return }
            guard anchor.hostWindow === source, menu?.isClosed != true, !wasVisible || opener.isVisible,
                  motion.handle("panelReady", [.bool(Platform.current.accessibility.reduceMotion)]),
                  case let .list(appearance)? = motion.application.value(of: "result"), appearance.count == 2 else { return screen.leave() }
            menu?.onClose = onClose
            onClose = nil
            withoutLayerActions {
                let start = content.convert(window.convertFromScreen(bar), from: nil)
                panel.backdropRect = panel.bodyRect
                tint?.removeFromSuperlayer()
                if let tint { content.layer?.backgroundColor = tint.backgroundColor }
                content.layer?.opacity = 1
                panel.view.alphaValue = 1
                let installShadow = { [weak screen, weak panel] in
                    guard !glass, let screen, activePanel === screen, let panel, panel.window?.isVisible == true else { return }
                    let shadow = LoomMenuShadowLayer(radius: 2, opacity: 0.2)
                    shadow.update(roundedRect: panel.bodyRect ?? panel.bounds, cornerRadius: radius)
                    panel.layer?.insertSublayer(shadow, at: 0)
                }
                _ = screen.hostObject("panelMotion") { motion }
                let track = motion.handle("startReveal", [panelRect(start), panelRect(content.bounds), .double(radius)])
                    ? motion.application.value(of: "reveal").flatMap(LoomKeyframes.parse) : nil
                screen.onEvent?("panelReady", appearance)
                if let track { panel.animateReveal(track, completion: installShadow) } else { installShadow() }
            }
            if activePanel === screen, window.isVisible { window.takeMain() }
        }))
        return activePanel === screen
    }
}
