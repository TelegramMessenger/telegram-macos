import TelegramContext
import TGUIKit

public func showLoginWidgetConfirmation(context: any AccountContextProtocol, sharedContext: any SharedAccountContextProtocol, data: LoginWidgetData, completion: ((LoginWidgetResult) -> Void)? = nil) {
    if let controller = LoginWidgetConfirmationController(context: context, sharedContext: sharedContext, data: data, completion: completion) {
        showModal(with: controller, for: context.window)
    }
}
