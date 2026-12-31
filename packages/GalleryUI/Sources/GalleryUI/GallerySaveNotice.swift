import Foundation
import InputDataUI
import TelegramContext
import PlatformServices

public func showSaveModal(for window: PlatformWindow, context: any AccountContextProtocol, kind: String, onReveal: @escaping () -> Void) {
    var closeNotice: (() -> Void)?
    guard let controller = LoomScreens.controller("gallery.save", context: context, state: ["kind": .string(kind)], onResult: { value in
        if value.asString != nil { onReveal() } else { closeNotice?() }
    }) as? LoomScreenController else { return }
    closeNotice = controller.presentNotice(size: CGSize(width: 200, height: 200), for: window)
}
