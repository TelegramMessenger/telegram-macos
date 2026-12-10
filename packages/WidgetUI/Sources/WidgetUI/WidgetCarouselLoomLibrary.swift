import AppKit
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TelegramContext
import TGUIKit

struct WidgetCarouselLoomLibrary {
    let state: [String: Value]
    let libraries: LoomLibraries
    let media: LoomNativeControlFactory

    static var includesAppIcon: Bool {
        #if BETA || STABLE
        return true
        #else
        return false
        #endif
    }

    static func make<Context: AccountContextProtocol>(context: Context, leading: [ViewController]) -> Self {
        var cards: [String: ViewController] = [:]
        cards["widgetCarousel:appearance"] = WidgetAppearanceController(context)
        if includesAppIcon {
            cards["widgetCarousel:appIcon"] = WidgetAppIconController(context)
        }
        cards["widgetCarousel:stickers"] = WidgetStickersController(context)
        cards["widgetCarousel:recentPeers"] = WidgetRecentPeersLoomController(context)

        func loadCard(_ name: String) -> ViewController? {
            let prefix = "widgetCarousel:leading:"
            let card: ViewController?
            if name.hasPrefix(prefix) {
                let suffix = name.dropFirst(prefix.count)
                guard let index = Int(suffix), suffix == String(index), leading.indices.contains(index) else { return nil }
                card = leading[index]
            } else {
                card = cards[name]
            }
            guard let card else { return nil }
            card.bar = .init(height: 0)
            card.loadViewIfNeeded(NSRect(x: 0, y: 0, width: 320, height: 320))
            return card
        }

        let libraries = LoomLibraries()
        libraries.declare(LoomTelegramLibraries.widgetCarousel)
        libraries.implementSource("widgetCarousel.firstReady") { args, _, update in
            guard let name = args.first?.asString, let card = loadCard(name) else { return {} }
            let disposable = (card.ready.get() |> filter { $0 } |> take(1) |> deliverOnMainQueue).start(next: { _ in
                update(.bool(true))
            })
            return { disposable.dispose() }
        }
        return Self(
            state: [
                "leadingCardCount": .int(leading.count),
                "includesAppIcon": .bool(includesAppIcon),
            ],
            libraries: libraries,
            media: { element, _ in loadCard(element.style.image).map { WidgetCarouselCardControl(view: $0.view) } }
        )
    }
}

private final class WidgetCarouselCardControl: LoomNativeControl {
    let view: NSView

    init(view: NSView) {
        self.view = view
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}
