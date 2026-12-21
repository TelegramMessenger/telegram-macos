import Foundation
import InputDataUI
import LoomAppKit
import TelegramTheme

func GroupCallController(_ data: GroupCallUIController.UIData, size: NSSize, window: Window? = nil) -> (controller: LoomScreenHost, session: GroupCallLoomSession)? {
    guard let base = InputDataUIHooks.shared.loomEnvironment(TelegramThemeHooks.shared.darkAppearance()) else { return nil }
    let made = GroupCallSurface.make(data: data, initialSize: size, window: window)
    guard let key = made.session.register(),
          let controller = LoomScreens.make(.bundled(id: "calls.groupcall", bundle: .module), environment: base, account: data.call.accountContext,
                                            state: ["session": .string(key)], libraries: made.libraries, media: made.media, layers: made.layers, images: made.avatars) as? LoomScreenController else { return nil }
    controller.onPublish = made.session.publish
    controller.onStateUpdate = { [weak session = made.session] in session?.updateControlsAfterLayout() }
    controller.barHeight = 0
    controller.insets = NSEdgeInsets()
    controller._frameRect = NSMakeRect(0, 0, size.width, size.height)
    controller.loadViewIfNeeded()
    if let view = controller.loomView { made.session.attach(view) }
    return (controller, made.session)
}
