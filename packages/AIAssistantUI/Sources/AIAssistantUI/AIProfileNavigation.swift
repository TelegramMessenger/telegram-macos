import Cocoa
import TGUIKit
import TelegramTheme
import InputDataUI

final class AIProfileNavigation {
    weak var modal: LoomModalController?
    weak var host: NavigationViewController?
    let hostDepth: Int

    init(host: NavigationViewController? = nil) {
        self.host = host
        self.hostDepth = host?.stackCount ?? 0
    }

    func push(_ screen: LoomScreenController) {
        if let host {
            host.push(screen)
            return
        }
        guard let modal else {
            return
        }
        screen.bar = .init(height: 0)
        screen.leftModalHeader = ModalHeaderData(image: theme.icons.chatNavigationBack, handler: { [weak modal] in
            modal?.pop(animated: true)
        }, isCloseButton: false)
        modal.push(screen, animated: true)
    }

    static func modal(_ root: LoomScreenController, navigation: AIProfileNavigation) -> LoomModalController {
        let modalController = LoomModalController(root, size: NSMakeSize(400, 0), keepsHeaderEdgeVisible: true)
        root.hostModal = nil
        root.popFromStack = { [weak modalController] in
            modalController?.closeDirectly()
        }
        modalController.leftModalHeader = ModalHeaderData(image: theme.icons.modalClose, handler: { [weak root] in
            guard let root, !root.handle("close") else { return }
            root.leave()
        })
        navigation.modal = modalController
        return modalController
    }
}
