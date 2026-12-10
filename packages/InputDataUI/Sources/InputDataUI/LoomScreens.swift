import Cocoa
import TGUIKit
import TelegramTheme
import AppAnalytics
import LoomCore
import LoomUI

public enum LoomScreens {
    public static func make(_ source: LoomScreenSource, environment: LoomUIEnvironment, account: AnyObject?, title: String? = nil, buttonTitle: String? = nil, state: [String: Value] = [:], libraries: LoomLibraries? = nil, media: LoomNativeControlFactory? = nil, mediaMeasure: LoomNativeControlMeasure? = nil, layers: LoomHostedLayerFactory? = nil, images: LoomImageSource? = nil, hostTextRegistry: LoomHostText? = nil, modal makeModal: ((LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController)? = nil, buttonTheme: (() -> ModalViewController.Theme)? = nil, presentation: TelegramPresentationTheme? = nil, hidesInactiveHeaderTitle: Bool = false, aboveNativesInScrolls: Bool = false, meta overrides: [String: Value] = [:], onResult: ((Value) -> Void)? = nil, onClose: (() -> Void)? = nil) -> ViewController? {
        guard let screen = try? LoomScreenController(source, environment: environment, state: state, hostTextRegistry: hostTextRegistry) else { return nil }
        screen.account = account
        screen.aboveNativesInScrolls = aboveNativesInScrolls
        screen.titleText = title
        screen.onResult = onResult
        screen.onClose = onClose
        let accountMedia = (account as? LoomUIContextProviding)?.loomMedia
        if let media = media {
            screen.media = { element, changed in media(element, changed) ?? accountMedia?(element, changed) }
        } else {
            screen.media = accountMedia
        }
        if let mediaMeasure {
            screen.mediaMeasure = mediaMeasure
        }
        if let libraries = libraries {
            screen.libraries = libraries
        }
        if let layers { screen.layers = layers }
        if let images { screen.images = images }
        let meta = screen.meta.merging(overrides) { $1 }
        if let id = source.id {
            screen.analyticsScreen = AnalyticsScreen(rawValue: meta["analytics"]?.asString ?? id)
        }
        screen.closesWithBack = meta["backIcon"]?.asString == "close"
        if meta["presentation"]?.asString == "popover" {
            screen.isPopoverScreen = true
            screen.popoverAutoclose = meta["autoclose"]?.isTruthy ?? true
            screen.popoverBackgroundToken = meta["popoverBackground"]?.asString
            screen._frameRect = NSMakeRect(0, 0, CGFloat(meta["width"]?.asDouble ?? 300), CGFloat(meta["height"]?.asDouble ?? 300))
            screen.bar = .init(height: 0)
            return screen
        }
        guard meta["presentation"]?.asString == "modal" else { return screen }
        var interactions: ModalInteractions?
        let size = NSMakeSize(CGFloat(meta["width"]?.asDouble ?? 340), CGFloat(meta["height"]?.asDouble ?? 300))
        if let button = buttonTitle ?? meta["button"]?.asString.map({ screen.localize($0) }) {
            let footer = meta["buttonFooter"]?.asString.flatMap { buttonFooter(screen, slot: $0, width: size.width - 40, gray: (presentation ?? theme).colors.grayText) }
            let cancel = meta["cancelButton"]?.asString.flatMap { $0.isEmpty ? nil : screen.localize($0) }
            let buttonHeight = footer.map { 40 + $0.frame.height + 30 } ?? CGFloat(meta["buttonHeight"]?.asDouble ?? 60)
            let configuredInset = meta["buttonInset"]?.asDouble ?? 0
            let buttonInset = configuredInset.isFinite && configuredInset >= 0 ? CGFloat(configuredInset) : 0
            let modalInteractions = ModalInteractions(acceptTitle: button, accept: { [weak screen] in
                let directInput = Control.currentInteractionEvent?.type == .leftMouseUp
                if let modal = screen?.hostModal as? LoomModalController, modal.usesActivePageChrome {
                    modal.handlePrimary(directInput: directInput)
                } else {
                    screen?.handle("primary", directInput: directInput)
                }
            }, cancelTitle: cancel, cancel: cancel == nil ? nil : { [weak screen] in
                guard let screen, !screen.handle("cancel") else { return }
                screen.hostModal?.close()
            }, height: buttonHeight, inset: buttonInset, singleButton: cancel == nil, footerView: footer, customTheme: buttonTheme ?? { presentation.map { .init(presentation: $0) } ?? .init() })
            if cancel != nil, meta["buttonLayout"]?.asString == "glass" {
                modalInteractions.glassButtons = true
                if meta["cancelStyle"]?.asString == "filled" {
                    modalInteractions.cancelButtonStyle = .filled
                }
            }
            if let flows = meta["contentFlowsBehind"] {
                modalInteractions.contentFlowsBehind = flows.isTruthy
            }
            if meta["buttonShadow"]?.isTruthy == true {
                modalInteractions.shadowAsContentMask = false
            }
            if case .bool(false)? = meta["footerFade"] {
                modalInteractions.shadowAsContentMask = false
                modalInteractions.showsShadow = false
            }
            interactions = modalInteractions
        }
        let modal = makeModal?(screen, interactions, size) ?? LoomModalController(screen, modalInteractions: interactions, size: size)
        modal.hidesInactiveHeaderTitle = hidesInactiveHeaderTitle
        if let presentation {
            modal.presentation = presentation
        }
        if !overrides.isEmpty {
            modal.meta = meta
        }
        if meta["closeButton"]?.isTruthy == true {
            modal.installCloseButton(presentation: presentation)
        }
        return modal
    }

    public static func page(_ id: String, from root: LoomScreenController, state: [String: Value]) -> LoomScreenController? {
        guard let source = pageSource(id, near: root.screenSource), let page = try? LoomScreenController(source, environment: root.environment, state: state) else { return nil }
        page.account = root.account
        page.media = root.media
        if let mediaMeasure = root.mediaMeasure { page.mediaMeasure = mediaMeasure }
        if let layers = root.layers { page.layers = layers }
        if let images = root.images { page.images = images }
        if let libraries = root.libraries { page.libraries = libraries }
        page.analyticsScreen = AnalyticsScreen(rawValue: page.meta["analytics"]?.asString ?? id)
        return page
    }

    static func pageSource(_ id: String, near source: LoomScreenSource) -> LoomScreenSource? {
        func holds(_ bundle: Bundle) -> Bool {
            bundle.url(forResource: id, withExtension: "loomb", subdirectory: "Loom") != nil || bundle.url(forResource: id, withExtension: "loom", subdirectory: "Loom") != nil
        }
        if case let .bundled(_, bundle) = source, holds(bundle) {
            return .bundled(id: id, bundle: bundle)
        }
        guard let file = LoomScreenCatalog.bundledScreens().first(where: { $0.id == id })?.url else { return nil }
        let root = file.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return Bundle(url: root).map { .bundled(id: id, bundle: $0) }
    }

    private static func buttonFooter(_ screen: LoomScreenController, slot: String, width: CGFloat, gray: NSColor) -> NSView? {
        screen.isModalScreen = true
        _ = screen.view
        guard let text = screen.loomView?.runtime.value(of: slot)?.asString, !text.isEmpty else { return nil }
        let accent = screen.environment.context.theme.colors["accent"].flatMap { NSColor(cgColor: $0) } ?? theme.colors.accent
        let attributed = parseMarkdownIntoAttributedString(text, attributes: MarkdownAttributes(
            body: MarkdownAttributeSet(font: .normal(.short), textColor: gray),
            link: MarkdownAttributeSet(font: .normal(.short), textColor: accent),
            linkAttribute: { contents in (NSAttributedString.Key.link.rawValue, contents) }
        ))
        return LoomPlainTooltip.makeLinked(text: attributed, maxWidth: width, copiesWords: true) { [weak screen] url in
            screen?.handle("footerLink", [.string(url)])
        }
    }
}
