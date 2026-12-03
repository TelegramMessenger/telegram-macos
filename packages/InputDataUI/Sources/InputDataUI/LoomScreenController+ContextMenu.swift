import Cocoa
import LoomUI
import LoomNative
import LoomTelegram

public extension LoomScreenController {
    func showContextMenu(_ items: [ContextMenuItem]) {
        guard !items.isEmpty, let view = loomView, let event = view.menuEvent ?? NSApp.currentEvent else { return }
        if !contextMenuOnScreen(), items.allSatisfy({ item in
            item.customTextView == nil && item.richTitle == nil && item.submenu == nil && item.overrideWidth == nil
        }) {
            let records = LoomContextMenuRecords(icon: { _ in nil }, spans: { _ in .null })
            if let value = records.records(items),
               view.showMenu(LoomMenuItem.parse(value), context: environment.context, media: nil, hasIcon: { _ in false }, event: event, hover: { records.hover($0.reply) }, pick: { records.pick($0.reply) }) != nil {
                return
            }
        }
        let menu = ContextMenu()
        for item in items {
            menu.addItem(item)
        }
        AppMenu.show(menu: menu, event: event, for: view)
    }
}
