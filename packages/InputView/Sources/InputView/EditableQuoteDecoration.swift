import Foundation
import PlatformServices
import ColorPalette
import Localization
import LoomApp; import LoomCore
import Colors; import FoundationUtils
import LoomUI

final class EditableQuoteDecoration {
    private static let document = EditableLoom.document("input.editable.quotes")

    private let page: LoomApplicationPage
    var view: any LoomPageView { page.platformView }
    private var currentTheme: InputViewTheme.Quote?
    private var scale: CGFloat = 0
    private var iconSizes: Value = .record([:])
    private var previousArguments: [Value]?
    private var controls: LoomApplicationPage?
    var toggle: ((Int) -> Void)?

    init?() {
        guard let document = Self.document else { return nil }
        page = Self.makePage(document: document, controls: false)
    }

    func update(_ quotes: [Value], frame: CGRect, editor: LoomPlatformView, theme: InputViewTheme.Quote) {
        let scale = System.backingScale
        let themeChanged = currentTheme != theme || self.scale != scale
        if view.frame != frame { view.frame = frame }
        if themeChanged {
            currentTheme = theme
            self.scale = scale
            page.update(context: .init(theme: appearance(theme, scale: scale), localize: { $0 }), themeOnly: true)
        }
        let secondary = theme.foreground.secondary
        let arguments: [Value] = [.list(quotes), .double(Double(frame.width)), iconSizes, .bool(secondary != nil),
                                  .bool(theme.foreground.tertiary != nil), secondary.map { .double(Double($0.alpha)) } ?? .null]
        if previousArguments != arguments || themeChanged {
            previousArguments = arguments
            view.dispatch("configure", arguments)
            view.updateNow()
        }
        guard view.value(of: "hasDisclosures")?.isTruthy == true else {
            controls?.platformView.removeFromSuperview()
            controls = nil
            return
        }
        guard let placements = view.value(of: "quotes"), let document = Self.document else { return }
        let overlay: any LoomPageView
        if let controls {
            overlay = controls.platformView
        } else {
            let controls = Self.makePage(document: document, controls: true)
            overlay = controls.platformView
            overlay.userInterfaceLayoutDirection = .leftToRight
            controls.onEvent = { [weak self] name, values in
                if name == "toggleQuote", let id = values.first?.asInt { self?.toggle?(id) }
            }
            self.controls = controls
            editor.addSubview(overlay)
        }
        if overlay.frame != editor.bounds { overlay.frame = editor.bounds }
        if overlay.value(of: "quotes") != placements {
            overlay.set("quotes", placements)
            overlay.updateNow()
        }
    }

    func remove() {
        view.removeFromSuperview()
        controls?.platformView.removeFromSuperview()
    }

    private static func makePage(document: Document, controls: Bool) -> LoomApplicationPage {
        let context = LoomUIContext(theme: .light, localize: { translate(key: $0, []) })
        let page = LoomApplicationPage(id: "input.editable.quotes", document: document, context: context, initialState: ["controls": .bool(controls)], frame: .zero, trust: .app)
        let view: any LoomPageView = page.platformView
        page.startSources()
        view.backgroundToken = "clear"
        view.acceptsFocus = false
        view.passesThroughNonInteractive = true
        return page
    }

    private func appearance(_ theme: InputViewTheme.Quote, scale: CGFloat) -> LoomTheme {
        let foreground = theme.foreground
        let icons = ["quote": theme.icon, "expand": theme.expand, "collapse": theme.collapse]
        let images = icons.compactMapValues { icon in
            Platform.current.textStyles.native(icon).map { LoomImage($0 as! LoomPixelImage, size: icon.size).precomposed(foreground.main.cgColor, scale: scale) }
        }
        iconSizes = .record(LoomRecord(images.mapValues { image in
            let size = image.backingSize
            return .record(["w": .double(Double(size.width)), "h": .double(Double(size.height))])
        }))
        var look = LoomTheme(colors: [
            "quoteMain": foreground.main.cgColor,
            "quoteOpaque": foreground.main.withAlphaComponent(1).cgColor,
            "quoteSecondary": foreground.secondary?.cgColor ?? foreground.main.cgColor,
            "quoteTertiary": foreground.tertiary?.cgColor ?? foreground.main.cgColor,
            "clear": PlatformColor.clear.cgColor
        ], isDark: false, images: { images[$0] })
        look.imageScale = scale
        return look
    }
}
