import Foundation
import PlatformServices
import ColorPalette
import Localization
import LoomCore
import Colors; import FoundationUtils
import LoomUI

final class EditableQuoteDecoration {
    private static let document = EditableLoom.document("input.editable.quotes")

    let view: LoomView
    private var currentTheme: InputViewTheme.Quote?
    private var scale: CGFloat = 0
    private var iconSizes: Value = .record([:])
    private var previousArguments: [Value]?
    private var controls: LoomView?
    var toggle: ((Int) -> Void)?

    init?() {
        guard let document = Self.document else { return nil }
        view = Self.makeView(document: document, controls: false)
    }

    func update(_ quotes: [Value], frame: CGRect, editor: LoomView, theme: InputViewTheme.Quote) {
        let scale = System.backingScale
        let themeChanged = currentTheme != theme || self.scale != scale
        view.performPresentationUpdate {
            if view.frame != frame { view.frame = frame }
            if themeChanged {
                currentTheme = theme
                self.scale = scale
                view.theme = appearance(theme, scale: scale)
            }
            let secondary = theme.foreground.secondary
            let arguments: [Value] = [.list(quotes), .double(Double(frame.width)), iconSizes, .bool(secondary != nil),
                                      .bool(theme.foreground.tertiary != nil), secondary.map { .double(Double($0.alpha)) } ?? .null]
            if previousArguments != arguments || themeChanged {
                previousArguments = arguments
                view.runtime.handle("configure", arguments)
                view.updateNow()
            }
        }
        guard view.runtime.value(of: "hasDisclosures")?.isTruthy == true else {
            controls?.removeFromSuperview()
            controls = nil
            return
        }
        guard let placements = view.runtime.value(of: "quotes") else { return }
        let overlay: LoomView
        if let controls {
            overlay = controls
        } else {
            overlay = Self.makeView(document: view.runtime.document, controls: true)
            #if canImport(AppKit)
            overlay.userInterfaceLayoutDirection = .leftToRight
            #endif
            overlay.onEmit = { [weak self] name, values in
                if name == "toggleQuote", let id = values.first?.asInt { self?.toggle?(id) }
            }
            controls = overlay
            editor.addSubview(overlay)
        }
        overlay.performPresentationUpdate {
            if overlay.frame != editor.bounds { overlay.frame = editor.bounds }
            if overlay.runtime.value(of: "quotes") != placements {
                overlay.runtime.set("quotes", placements)
                overlay.updateNow()
            }
        }
    }

    func remove() {
        view.removeFromSuperview()
        controls?.removeFromSuperview()
    }

    private static func makeView(document: Document, controls: Bool) -> LoomView {
        let context = LoomUIContext(theme: .light, localize: { translate(key: $0, []) })
        let view = LoomView(document: document, context: context, initialState: ["controls": .bool(controls)], trust: .app, rendersInitially: false)
        view.backgroundToken = "clear"
        view.acceptsFocus = false
        view.passesThroughNonInteractive = true
        return view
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
