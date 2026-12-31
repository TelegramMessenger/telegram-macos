import InputDataUI
import LoomApp
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramContext

final class WidgetCarousel: LoomBoundLibrary {
    private let cards: [String: LoomScreenController], state: [String: Value], work = DisposableSet()

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        let first = arguments.state["hiddenSpace"] == true ? LoomScreens.controller("widget.hiddenspace", context: context) as? LoomScreenController : nil
        let extras = (first.map { [$0] } ?? []) + (WidgetPluginHooks.cards?(context) ?? [])
        var cards = Dictionary(uniqueKeysWithValues: extras.enumerated().map { ("widgetCarousel:leading:\($0.offset)", $0.element) })
        var ids = ["appearance", "stickers", "recentPeers"]
        #if BETA || STABLE
        if Platform.current.application.canChangeIcon { ids.append("appIcon") }
        #endif
        for id in ids { cards["widgetCarousel:" + id] = LoomScreens.controller("widget." + id.lowercased(), context: context) as? LoomScreenController }
        self.cards = cards
        state = ["leadingCardCount": .int(extras.count), "available": .list(ids.map(Value.string))]
    }
    deinit { work.dispose() }

    private func load(_ name: String) -> LoomScreenController? {
        guard let card = cards[name] else { return nil }
        card.barHeight = 0
        card.loadViewIfNeeded(.init(x: 0, y: 0, width: 320, height: 320))
        return card
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.state.merge(state) { $1 }
        screen.media = { [weak self] element, _ in self?.load(element.style.image).map { LoomDocumentModalView.HostedControl(view: $0.view) } }
    }

    func attach(_ screen: LoomScreenController) {
        screen.onPublish = { [weak self, weak screen] name in
            guard let self, let card = load(name.text) else { return }
            work.add((card.ready.get() |> filter { $0 } |> take(1) |> deliverOnMainQueue).start(next: { [weak screen] _ in screen?.set("firstReady", true) }))
        }
    }
}
