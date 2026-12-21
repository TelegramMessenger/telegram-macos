import Foundation
import LoomCore
import LoomAppKit
import TelegramTheme
import TelegramContext
import InputDataUI

final class AIProfileNavigation {
    weak var modal: LoomScreenModal?
    weak var host: LoomNavigationHost?
    let hostDepth: Int

    init(host: LoomNavigationHost? = nil) {
        self.host = host
        self.hostDepth = host?.stack.count ?? 0
    }

    @discardableResult
    func open(_ id: String, context: any AccountContextProtocol, state: [String: Value] = [:], native: [String: Any] = [:], onResult: ((Value) -> Void)? = nil) -> LoomScreenController? {
        var arguments = native
        arguments["navigation"] = self
        if let host {
            return LoomScreens.open(id, context: context, state: state, native: arguments, presentation: .push, navigation: host, onResult: onResult) as? LoomScreenController
        }
        guard let modal, let screen = LoomScreens.controller(id, context: context, state: state, native: arguments, onResult: onResult) as? LoomScreenController else { return nil }
        screen.barHeight = 0
        screen.leftModalHeader = ModalHeaderData(image: theme.icons[.chatNavigationBack], handler: { [weak modal] in
            modal?.pop(animated: true)
        }, isCloseButton: false)
        modal.push(screen, animated: true)
        return screen
    }

    static func present(_ id: String, context: any AccountContextProtocol, native: [String: Any], in window: Window) {
        let navigation = AIProfileNavigation()
        var arguments = native
        arguments["navigation"] = navigation
        guard let root = LoomScreens.controller(id, context: context, native: arguments) as? LoomScreenController else { return }
        let modalController = LoomScreenModal(root, size: NSMakeSize(400, 0), keepsHeaderEdgeVisible: true)
        root.hostModal = nil
        root.popFromStack = { [weak modalController] in
            modalController?.closeDirectly()
        }
        modalController.leftModalHeader = ModalHeaderData(image: theme.icons[.modalClose], handler: { [weak root] in
            guard let root, !root.handle("close") else { return }
            root.leave()
        })
        navigation.modal = modalController
        LoomScreens.present(modalController, for: window)
    }
}
