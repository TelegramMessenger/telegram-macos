import InputDataUI
import LoomAppKit
import LoomUI
import SwiftSignalKit
import TelegramContext

public func EmptyChatLoomController(context: some AccountContextProtocol, hiddenSpace: Bool = false) -> LoomScreenHost? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let first = hiddenSpace ? LoomScreens.controller("widget.hiddenspace", context: context) as? LoomScreenController : nil
    guard let carousel = widgetCarouselController(context, leading: first.map { [$0] } ?? []) else { return nil }
    carousel.isEmbeddedPage = true
    carousel.loadViewIfNeeded()
    let control = LoomDocumentModalView.HostedControl(view: carousel.view)
    guard let screen = LoomScreens.make(.bundled(id: "widget.emptychat", bundle: .module), environment: environment, account: context, state: ["hiddenSpace": .bool(hiddenSpace)], media: { element, _ in
        element.style.image == "widgetEmptyChat:carousel" ? control : nil
    }) as? LoomScreenController else { return nil }
    screen.isEmbeddedPage = true
    let subscriptions = screen.hostObject("widget.subscriptions") { WidgetSubscriptions() }
    subscriptions.work.add((carousel.ready.get() |> deliverOnMainQueue).start(next: { [weak screen] in screen?.set("carouselReady", .bool($0)) }))
    subscriptions.work.add(screen.viewOnStage.start(next: { [weak screen] in _ = screen?.handle("stage", [.bool($0)]) }))
    screen.onPublish = { [weak context] command in
        switch command {
        case "clearSelection": context?.globalPeerHandler.set(.single(nil))
        case "search": context?.bindings.globalSearch("", nil, nil)
        case "left", "right": _ = carousel.handle("key", [command])
        default: break
        }
    }
    return screen
}
