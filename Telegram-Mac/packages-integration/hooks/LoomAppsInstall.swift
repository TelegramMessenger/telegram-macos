#if !APP_STORE
import AppKit
import AppWiring
import LoomAppKit
import PlatformServices
import SettingsUI
import SwiftSignalKit

extension TelegramLoomApps {
    private static let menuTarget = TelegramLoomAppsMenu()
    private static var menuItem: NSMenuItem?

    static func activate(_ application: AuthorizedApplicationContext?, passcode: Signal<Bool, NoError>) {
        LoomDeveloperHooks.appTool = application.map { _ in { perform($0, $1, completion: $2) } }
        activate(application?.context, passcode: passcode, question: ask, menuChanged: updateMenu)
    }

    private static func ask(_ window: HandlerWindow, _ title: String, _ text: String, _ done: @escaping (Bool) -> Void) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: L.loomApps.allow)
        alert.addButton(withTitle: L.modal.cancel)
        if let window = window as? NSWindow, window.attachedSheet == nil {
            window.makeKeyAndOrderFront(nil)
            alert.beginSheetModal(for: window) { done($0 == .alertFirstButtonReturn) }
        } else {
            done(alert.runModal() == .alertFirstButtonReturn)
        }
    }

    private static func updateMenu() {
        guard let main = Platform.current.application.nativeMainMenu?.item(at: 0)?.submenu else { return }
        if menuItem == nil {
            let item = NSMenuItem(title: L.loomApps.menu, action: nil, keyEquivalent: "")
            let submenu = NSMenu(title: L.loomApps.menu)
            submenu.delegate = menuTarget
            item.submenu = submenu
            let anchor = main.items.firstIndex { $0.keyEquivalent == "," }.map { $0 + 1 } ?? min(1, main.numberOfItems)
            main.insertItem(item, at: anchor)
            menuItem = item
        }
        menuItem?.isHidden = menu == nil
    }
}

private final class TelegramLoomAppsMenu: NSObject, NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for row in TelegramLoomApps.menu?.children ?? [] {
            guard !row.isSeparator else { menu.addItem(.separator()); continue }
            let item = menu.addItem(withTitle: row.title, action: row.action == nil ? nil : #selector(choose(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = row.action
            item.state = row.isChecked ? .on : .off
        }
    }

    @objc func choose(_ sender: NSMenuItem) {
        (sender.representedObject as? () -> Void)?()
    }
}
#endif
