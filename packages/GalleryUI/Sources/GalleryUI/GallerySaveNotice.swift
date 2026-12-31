import Foundation
import InputDataUI
import TelegramContext
import PlatformServices

public func showSaveModal(for window: PlatformWindow, context: any AccountContextProtocol, kind: String, onReveal: @escaping () -> Void) {
    var closeNotice: (() -> Void)?
    guard let controller = LoomScreens.controller("gallery.save", context: context, state: ["kind": .string(kind)], onResult: { value in
        if value.asString != nil { onReveal() } else { closeNotice?() }
    }) as? LoomScreenController else { return }
    let size = CGSize(width: 200, height: 200)
    controller.loadViewIfNeeded(CGRect(origin: .zero, size: size))
    controller.view.autoresizingMask = []
    closeNotice = Hosts.current.notice(controller, size: size, key: controller.screenId, closable: true, fades: false, in: window, disappeared: controller.didRemovedFromStack)
}
