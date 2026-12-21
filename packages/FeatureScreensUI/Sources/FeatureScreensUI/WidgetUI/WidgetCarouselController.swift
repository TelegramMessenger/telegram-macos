import InputDataUI
import LoomCore
import LoomAppKit
import LoomUI
import SwiftSignalKit
import TelegramContext

final class WidgetSubscriptions {
    let work = DisposableSet()
    deinit { work.dispose() }
}

func widgetCarouselController(_ context: any AccountContextProtocol, leading: [LoomScreenHost]) -> LoomScreenController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let extras = leading + (WidgetPluginHooks.cards?(context) ?? [])
    var cards = Dictionary(uniqueKeysWithValues: extras.enumerated().map { ("widgetCarousel:leading:\($0.offset)", $0.element) })
    var ids = ["appearance", "stickers", "recentPeers"]
    #if BETA || STABLE
    ids.append("appIcon")
    #endif
    for id in ids { cards["widgetCarousel:" + id] = LoomScreens.controller("widget." + id.lowercased(), context: context) as? LoomScreenHost }
    func load(_ name: String) -> LoomScreenHost? {
        guard let card = cards[name] else { return nil }
        card.barHeight = 0
        card.loadViewIfNeeded(.init(x: 0, y: 0, width: 320, height: 320))
        return card
    }
    let state: [String: Value] = ["leadingCardCount": .int(extras.count), "includesAppIcon": .bool(ids.contains("appIcon"))]
    let screen = LoomScreens.make(.bundled(id: "widget.carousel", bundle: .module), environment: environment, account: context, state: state, media: { element, _ in
        load(element.style.image).map { LoomDocumentModalView.HostedControl(view: $0.view) }
    }) as? LoomScreenController
    let first = WidgetSubscriptions()
    screen?.onPublish = { [weak screen] name in
        guard let card = load(name.text) else { return }
        first.work.add((card.ready.get() |> filter { $0 } |> take(1) |> deliverOnMainQueue).start(next: { [weak screen] _ in screen?.set("firstReady", true) }))
    }
    return screen
}
