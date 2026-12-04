import AppKit
import InputDataUI
import LoomCore
import LoomUI
import TelegramContext
import TelegramTheme

final class GallerySponsoredButton {
    private let screen: LoomEmbeddedScreen
    private let textRegistry: LoomHostText
    var view: NSView { screen.view }
    var onActivate: (() -> Void)?

    init?(context: any AccountContextProtocol) {
        let textRegistry = LoomHostText(limit: 1, keepsTextForRegistration: true)
        guard let environment = (context as? LoomUIContextProviding)?.loomUI,
              let screen = LoomEmbeddedScreen(.bundled(id: "gallery.sponsored-button", bundle: .module), environment: environment, account: context, frame: CGRect(x: 0, y: 0, width: 300, height: 40), automaticallyUpdatesAppearance: false, prefetchImages: false, rendersInitially: false, hostTextRegistry: textRegistry) else {
            return nil
        }
        self.screen = screen
        self.textRegistry = textRegistry
        screen.onEvent = { [weak self] event, _ in
            if event == "activate" {
                self?.onActivate?()
            }
        }
    }

    func update(title: String) {
        screen.view.theme.colors["sponsoredButtonFill"] = TelegramThemeHooks.shared.darkAppearance().colors.grayBackground.cgColor
        let text = NSAttributedString(string: title, attributes: [.font: theme.fonts.medium(13), .foregroundColor: NSColor.white])
        let layout = TextSystem.shapeAttributedText(text, maxWidth: .greatestFiniteMagnitude, alignment: .center, lineLimit: 1)
        let spans: [Value]
        if let layout {
            let generation = textRegistry.register("title", layout.withFixedColors())
            spans = [.record(["text": .string(title), "host": .string("title"), "gen": .int(Int(generation))])]
        } else {
            textRegistry.unregister("title")
            spans = []
        }
        screen.view.runtime.set("content", .record([
            "title": .string(title),
            "spans": .list(spans),
            "width": .double(Double(layout?.size.width ?? 0)),
            "height": .double(Double(layout?.size.height ?? 0)),
        ]))
        screen.view.updateNow()
    }
}
