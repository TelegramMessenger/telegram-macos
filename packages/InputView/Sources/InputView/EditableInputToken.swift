import AppKit
import ColorPalette
import LoomCore
import LoomAppKit
import LoomUI

final class EditableInputToken {
    static let document = EditableLoom.document("input.editable.token")

    let view: LoomView
    var expand: (() -> Void)?
    private let hostText = LoomHostText(limit: 1, keepsTextForRegistration: true)
    private var iconSize: CGSize = .zero
    private var accent: NSColor?
    private var font: NSFont?
    private var fontSize: CGFloat?
    private var scale: CGFloat = 0
    private var previousArguments: [Value]?
    private var selection: NSRange?
    private var shapedTitle: (text: String, width: CGFloat)?

    init?() {
        guard let document = Self.document else { return nil }
        view = LoomView(document: document, trust: .app, rendersInitially: false, hostTextRegistry: hostText)
        view.backgroundToken = "clear"
        view.acceptsFocus = false
        view.onEmit = { [weak self] name, _ in
            if name == "expand" { self?.expand?() }
        }
    }

    func update(frame: CGRect, range: NSRange, selected: NSRange, title: String, accessibilityLabel: String?, theme: InputViewTheme) {
        let scale = System.backingScale
        let appearanceChanged = accent != theme.accentColor || fontSize != theme.fontSize || self.scale != scale
        view.performPresentationUpdate {
            if view.frame != frame { view.frame = frame }
            if appearanceChanged { updateAppearance(theme, scale: scale) }
            let arguments: [Value] = [
                Self.size(frame.size), Self.size(iconSize), Self.range(range), Self.range(selected),
                accessibilityLabel.map(Value.string) ?? .null, .string(title)
            ]
            if appearanceChanged || previousArguments != arguments || selection != selected {
                previousArguments = arguments
                selection = selected
                view.runtime.handle("configure", arguments)
                shapeTitle(title)
                view.updateNow()
            }
        }
    }

    func select(_ selection: NSRange) {
        guard self.selection != selection else { return }
        self.selection = selection
        view.handle("select", [Self.range(selection)])
    }

    private func updateAppearance(_ theme: InputViewTheme, scale: CGFloat) {
        accent = theme.accentColor
        fontSize = theme.fontSize
        self.scale = scale
        view.runtime.handle("configureTheme", [.double(Double(theme.fontSize))])
        guard case let .record(metrics)? = view.runtime.value(of: "metrics"),
              let titleSize = metrics["titleFont"]?.asDouble,
              let iconFont = metrics["iconFont"]?.asDouble else { return }
        font = .medium(CGFloat(titleSize))
        shapedTitle = nil

        let image: CGImage?
        if #available(macOS 11.0, *),
           let symbol = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: nil)?
               .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: CGFloat(iconFont), weight: .medium)) {
            image = symbol.precomposed(theme.accentColor, scale: scale)
        } else {
            image = nil
        }
        iconSize = image?.backingSize ?? .zero
        var look = LoomTheme(colors: [
            "clear": NSColor.clear.cgColor,
            "tokenAccent": theme.accentColor.withAlphaComponent(1).cgColor,
            "tokenIcon": theme.accentColor.cgColor
        ], isDark: false, images: { _ in image })
        look.imageScale = scale
        view.theme = look
    }

    private func shapeTitle(_ title: String) {
        guard let font, let accent, let width = view.runtime.value(of: "titleMaxWidth")?.asDouble else { return }
        let maxWidth = CGFloat(width)
        guard shapedTitle?.text != title || shapedTitle?.width != maxWidth else { return }

        shapedTitle = (title, maxWidth)
        if let layout = LoomCoreTextBackend.Label(title, font: font, color: accent).layout(width: maxWidth, lineLimit: 1, alignment: .natural) {
            let generation = hostText.register("title", layout.withLinks([], paletteIdentity: view.theme.identity))
            view.runtime.handle("shapeTitle", [LoomHostText.spans(id: "title", generation: generation, text: title), Self.size(layout.size)])
        } else {
            hostText.unregister("title")
            view.runtime.handle("shapeTitle", [.list([]), Self.size(.zero)])
        }
    }

    private static func size(_ size: CGSize) -> Value {
        .record(["w": .double(Double(size.width)), "h": .double(Double(size.height))])
    }

    private static func range(_ range: NSRange) -> Value {
        .record(["location": .int(range.location), "length": .int(range.length)])
    }
}
