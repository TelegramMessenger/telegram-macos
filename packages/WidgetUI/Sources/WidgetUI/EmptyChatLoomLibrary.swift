import Cocoa
import InAppSettings
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import TGUIKit

enum EmptyChatLoomLibrary {
    static func make<Context: AccountContextProtocol>(context: Context, hiddenSpace: WidgetHiddenSpaceCard?) -> (libraries: LoomLibraries, media: LoomNativeControlFactory) {
        let carousel = EmptyChatCarousel(context: context, hiddenSpace: hiddenSpace)
        let libraries = LoomLibraries([LoomTelegramLibraries.emptyChat])

        libraries.implementSource("emptyChat.tipsPreference") { _, _, update in
            update(.bool(FastSettings.emptyTips))
            return {}
        }
        libraries.implementSource("emptyChat.carouselReady") { _, _, update in
            let disposable = carousel.ready.start(next: { update(.bool($0)) })
            return { disposable.dispose() }
        }
        libraries.implementSource("emptyChat.appearance") { _, _, update in
            let disposable = (appearanceSignal |> deliverOnMainQueue).start(next: { appearance in
                let presentation = appearance.presentation
                let background: String
                switch presentation.controllerBackgroundMode {
                case .plain: background = "plain"
                case .color: background = "color"
                case .gradient: background = "gradient"
                case .background: background = "background"
                case .tiled: background = "tiled"
                }
                update(.record(["background": .string(background), "bubbled": .bool(presentation.bubbled)]))
            })
            return { disposable.dispose() }
        }
        libraries.implementSource("emptyChat.onStage") { _, call, update in
            guard let origin = call.origin as? NSView, let screen = LoomScreenController.owner(of: origin) else { return {} }
            let disposable = screen.viewOnStage.start(next: { update(.bool($0)) })
            return { disposable.dispose() }
        }
        libraries.implementAction("emptyChat.saveTipsPreference") { args, _ in
            FastSettings.updateEmptyTips(args[0].isTruthy)
        }
        libraries.implementAction("emptyChat.clearSelection") { [weak context] _, _ in
            context?.globalPeerHandler.set(.single(nil))
        }
        libraries.implementAction("emptyChat.search") { [weak context] _, _ in
            context?.bindings.globalSearch("", nil, nil)
        }
        libraries.implementAction("emptyChat.previousTip") { _, _ in
            carousel.previous()
        }
        libraries.implementAction("emptyChat.nextTip") { _, _ in
            carousel.next()
        }
        return (libraries, { element, _ in
            element.style.image == "widgetEmptyChat:carousel" ? carousel : nil
        })
    }
}

private final class EmptyChatCarousel<Context: AccountContextProtocol>: LoomNativeControl {
    private let controller: WidgetController<Context>

    init(context: Context, hiddenSpace: WidgetHiddenSpaceCard?) {
        let leading: [ViewController] = hiddenSpace.flatMap { card -> ViewController? in
            guard let controller = LoomScreens.controller("widget.hiddenspace", context: context, native: ["card": card]) else { return nil }
            controller.bar = .init(height: 0)
            return controller
        }.map { [$0] } ?? []
        controller = WidgetController(context, leading: leading)
    }

    var view: NSView { controller.view }

    var ready: Signal<Bool, NoError> {
        controller.loadViewIfNeeded()
        return controller.ready.get() |> deliverOnMainQueue
    }

    func previous() {
        controller.loadViewIfNeeded()
        _ = controller.backKeyAction()
    }

    func next() {
        controller.loadViewIfNeeded()
        _ = controller.nextKeyAction()
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}
