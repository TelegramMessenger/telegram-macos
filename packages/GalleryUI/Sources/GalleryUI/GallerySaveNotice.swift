import Foundation
import InputDataUI
import LocalAnimations
import SwiftSignalKit
import TelegramContext
import LoomAppKit
import LoomUI

public func showSaveModal(for window: Window, context: any AccountContextProtocol, animation: LocalAnimatedSticker, shouldBlur _: Bool = true, kind: String? = nil, onReveal: @escaping () -> Void = {}, delay duration: Double) -> Signal<Void, NoError> {
    return Signal<Void, NoError> { [weak window] subscriber in
        var closeNotice: () -> Void = {}
        guard let window, let controller = LoomScreens.controller(
            "gallery.save",
            context: context,
            state: ["animation": .string(animation.rawValue), "kind": .string(kind ?? "")],
            onResult: { value in
                if value.asString != nil, kind != nil { onReveal() } else { closeNotice() }
            }
        ) as? LoomScreenController else {
            subscriber.putCompletion()
            return EmptyDisposable
        }
        let size = NSSize(width: 200, height: 200)
        controller.loadViewIfNeeded(NSRect(origin: .zero, size: size))
        controller.view.autoresizingMask = []
        //TODOLOOM(K-045)
        guard let notice = LoomModalView.present(
            controller.view,
            size: size,
            for: window,
            style: .init(dim: nil, shadow: false),
            appear: .scaleCenter,
            key: controller.screenId,
            options: [.contentBelowBackground, .redirectMouseAfterClosing]
        ) else {
            subscriber.putCompletion()
            return EmptyDisposable
        }
        closeNotice = { [weak notice] in notice?.close() }
        let timer = (Signal<Void, NoError>.single(()) |> delay(duration, queue: .mainQueue())).start(completed: {
            controller.handle("dismiss")
            subscriber.putCompletion()
        })
        return ActionDisposable {
            timer.dispose()
            Queue.mainQueue().async { controller.handle("dismiss") }
        }
    } |> runOn(.mainQueue())
}

func saveNotice(after path: Signal<String?, NoError>, success: Signal<Void, NoError>, failure: @escaping () -> Void) -> Signal<Void, NoError> {
    path |> deliverOnMainQueue |> take(1) |> mapToSignal { path in
        guard path != nil else {
            failure()
            return .complete()
        }
        return success
    }
}
