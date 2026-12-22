import InputDataUI
import LoomUI
import SwiftSignalKit
import TelegramContext

final class EmptyChatPage: LoomBoundLibrary {
    private let context: any AccountContextProtocol, carousel: LoomScreenController, work = DisposableSet()

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let carousel = LoomScreens.controller("widget.carousel", context: context, state: arguments.state) as? LoomScreenController else { return nil }
        (self.context, self.carousel) = (context, carousel)
        carousel.isEmbeddedPage = true
        carousel.loadViewIfNeeded()
    }
    deinit { work.dispose() }

    func bind(_ screen: inout LoomScreenConfiguration) {
        let control = LoomDocumentModalView.HostedControl(view: carousel.view)
        screen.media = { element, _ in element.style.image == "widgetEmptyChat:carousel" ? control : nil }
    }

    func attach(_ screen: LoomScreenController) {
        screen.isEmbeddedPage = true
        work.add((carousel.ready.get() |> deliverOnMainQueue).start(next: { [weak screen] in screen?.set("carouselReady", .bool($0)) }))
        work.add(screen.viewOnStage.start(next: { [weak screen] in _ = screen?.handle("stage", [.bool($0)]) }))
        screen.onPublish = { [weak context, carousel] command in
            switch command {
            case "clearSelection": context?.globalPeerHandler.set(.single(nil))
            case "search": context?.bindings.globalSearch("", nil, nil)
            case "left", "right": _ = carousel.handle("key", [command])
            default: break
            }
        }
    }
}
