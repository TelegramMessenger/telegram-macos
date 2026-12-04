import Cocoa
import TGUIKit
import InputDataUI
import LoomCore
import LoomUI
import TelegramContext

final class ChatListLoomHeaderControl {
    private let screen: LoomEmbeddedScreen
    private let menus = ChatListRowLoomMenu()
    private let dragBlocker = WindowDragBlocker()
    var view: LoomView { screen.view }
    var activate: (() -> Void)?
    var menu: (() -> ContextMenu?)?

    init?(context: any AccountContextProtocol, frame: CGRect, presentsMenu: Bool) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI,
              let screen = LoomEmbeddedScreen(.bundled(id: "chatlist.header-control", bundle: .module), environment: environment,
                                              account: context, frame: frame, state: ["presentsMenu": .bool(presentsMenu)]) else { return nil }
        self.screen = screen
        dragBlocker.autoresizingMask = [.width, .height]
        dragBlocker.cover(screen.view.bounds, in: screen.view)
        screen.onEvent = { [weak self] event, arguments in
            switch event {
            case "activate": self?.activate?()
            case "menu": self?.showMenu()
            case "composeMenuSelection":
                if let id = arguments.first { self?.menus.pick(id) }
            default: break
            }
        }
    }

    func update(image: String, label: String, spinning: Bool = false) {
        let presentation = Value.record([
            "image": .string(image),
            "label": .string(label),
            "spinning": .bool(spinning),
        ])
        guard view.runtime.value(of: "presentation") != presentation else { return }
        view.runtime.set("presentation", presentation)
        view.updateNow()
    }

    func updateBackingScale(_ scale: CGFloat) {
        view.runtime.set("retina", .bool(scale == 2))
    }

    private func showMenu() {
        guard let menu = menu?(), !menu.isShown, let anchor = view.popoverAnchor(id: "header-control"), let window = anchor.window else { return }
        let event: NSEvent
        if let current = view.menuEvent ?? NSApp.currentEvent, current.window === window,
           current.type == .leftMouseDown || current.type == .leftMouseUp || current.type == .rightMouseDown || current.type == .rightMouseUp {
            event = current
        } else {
            let center = anchor.convert(CGPoint(x: anchor.bounds.midX, y: anchor.bounds.midY), to: nil)
            guard let synthetic = NSEvent.mouseEvent(with: .leftMouseDown, location: center, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                     windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
            event = synthetic
        }
        var options = LoomMenuOptions(menu, event: event, anchor: anchor)
        options.style = LoomMenuDocument.style(menu.presentation)
        options.onShow = {
            menu.isShown = true
            menu.onShow(menu)
        }
        options.onClose = {
            menu.isShown = false
            menu.onClose()
        }
        menus.present(menu.contextItems, in: view, options: options) { records in
            _ = screen.handle("composeMenuItems", [records])
        }
    }
}
