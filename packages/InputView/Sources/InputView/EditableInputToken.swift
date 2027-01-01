import Foundation
import ColorPalette
import LoomApp; import LoomCore
import PlatformServices
import LoomUI

final class EditableInputToken {
    static let document = EditableLoom.document("input.editable.token")

    private let page: LoomApplicationPage
    let view: any LoomPageView
    var expand: (() -> Void)?
    private let hostText = LoomHostText(limit: 1, keepsTextForRegistration: true)
    private var iconSize: CGSize = .zero
    private var accent: PlatformColor?
    private var font: LoomFont?
    private var fontSize: CGFloat?
    private var scale: CGFloat = 0
    private var previousArguments: [Value]?
    private var selection: NSRange?
    private var shapedTitle: (text: String, width: CGFloat)?

    init?() {
        guard let document = Self.document else { return nil }
        page = LoomApplicationPage(id: "input.editable.token", document: document, context: .init(theme: .light, localize: { $0 }), initialState: [:], frame: .zero, trust: .app, hostTextRegistry: hostText)
        view = page.platformView
        page.startSources()
        view.backgroundToken = "clear"
        view.acceptsFocus = false
        page.onEvent = { [weak self] name, _ in
            if name == "expand" { self?.expand?() }
        }
    }

    func update(frame: CGRect, range: NSRange, selected: NSRange, title: String, accessibilityLabel: String?, theme: InputViewTheme) {
        let scale = System.backingScale
        let appearanceChanged = accent != theme.accentColor || fontSize != theme.fontSize || self.scale != scale
        if view.frame != frame { view.frame = frame }
        if appearanceChanged { updateAppearance(theme, scale: scale) }
        let arguments: [Value] = [
            Self.size(frame.size), Self.size(iconSize), Self.range(range), Self.range(selected),
            accessibilityLabel.map(Value.string) ?? .null, .string(title)
        ]
        guard appearanceChanged || previousArguments != arguments || selection != selected else { return }
        previousArguments = arguments
        selection = selected
        view.dispatch("configure", arguments)
        shapeTitle(title)
        view.updateNow()
    }

    func select(_ selection: NSRange) {
        guard self.selection != selection else { return }
        self.selection = selection
        page.handle("select", [Self.range(selection)])
    }

    private func updateAppearance(_ theme: InputViewTheme, scale: CGFloat) {
        accent = theme.accentColor
        fontSize = theme.fontSize
        self.scale = scale
        view.dispatch("configureTheme", [.double(Double(theme.fontSize))])
        guard case let .record(metrics)? = view.value(of: "metrics"),
              let titleSize = metrics["titleFont"]?.asDouble,
              let iconFont = metrics["iconFont"]?.asDouble else { return }
        font = .medium(CGFloat(titleSize))
        shapedTitle = nil

        var image: LoomPixelImage?
        if #available(macOS 11.0, *) {
            image = LoomImage(symbol: "doc.on.clipboard", size: CGFloat(iconFont), weight: .medium)?.precomposed(theme.accentColor.cgColor, scale: scale)
        }
        iconSize = image?.backingSize ?? .zero
        var look = LoomTheme(colors: [
            "clear": PlatformColor.clear.cgColor,
            "tokenAccent": theme.accentColor.withAlphaComponent(1).cgColor,
            "tokenIcon": theme.accentColor.cgColor
        ], isDark: false, images: { _ in image })
        look.imageScale = scale
        page.update(context: .init(theme: look, localize: { $0 }), themeOnly: true)
    }

    private func shapeTitle(_ title: String) {
        guard let font, let accent, let width = view.value(of: "titleMaxWidth")?.asDouble else { return }
        let maxWidth = CGFloat(width)
        guard shapedTitle?.text != title || shapedTitle?.width != maxWidth else { return }

        shapedTitle = (title, maxWidth)
        if let layout = LoomCoreTextBackend.Label(title, font: font, color: accent.cgColor).layout(width: maxWidth, lineLimit: 1, alignment: .natural) {
            let generation = hostText.register("title", layout.withLinks([], paletteIdentity: view.theme.identity))
            view.dispatch("shapeTitle", [LoomHostText.spans(id: "title", generation: generation, text: title), Self.size(layout.size)])
        } else {
            hostText.unregister("title")
            view.dispatch("shapeTitle", [.list([]), Self.size(.zero)])
        }
    }

    private static func size(_ size: CGSize) -> Value {
        .record(["w": .double(Double(size.width)), "h": .double(Double(size.height))])
    }

    private static func range(_ range: NSRange) -> Value {
        .record(["location": .int(range.location), "length": .int(range.length)])
    }
}
