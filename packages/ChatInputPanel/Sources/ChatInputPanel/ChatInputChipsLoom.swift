import Foundation
import LoomAppKit
import TelegramTheme
import ChatModeTypes
import InputDataUI
import LoomCore
import LoomUI

extension ChatInputPartScreen {
    static func chips(environment: LoomUIEnvironment, size: NSSize, items: @escaping () -> [ChatCustomInputChip], attachMenu: @escaping () -> LoomMenuHost? = { nil }) -> ChatInputPartScreen? {
        let source = LoomScreenSource.bundled(id: "chat.input.chips", bundle: ChatInputPanelBundle.bundle)
        guard let screen = ChatInputPartScreen(source, environment: environment, frame: NSRect(origin: .zero, size: size), state: ["c": chipRecords(items())]) else { return nil }
        var picks: LoomContextMenuRecords?
        screen.onEvent = { [weak screen] name, args in
            guard let screen, let view = screen.menuView else { return }
            if name == "partPick", let id = args.last { picks?.pick(id); return }
            let menu: LoomMenuHost?
            if name == "partAttach" { menu = attachMenu() }
            else {
                let chips = items()
                guard let i = args.last?.asInt, chips.indices.contains(i) else { return }
                if name == "partToggle" { chips[i].toggle?(); return }
                guard name == "partMenu" else { return }
                menu = LoomMenuHost.menu(chips[i].menu())
            }
            picks = nil
            guard let menu else { return }
            let bridge = LoomContextMenuRecords()
            if menu.options.topWindow == nil, menu.options.sideWindow == nil, menu.asyncItemsProvider == nil, menu.loadMore == nil,
               let records = bridge.records(menu.items) {
                picks = bridge
                view.handle("openChipMenu", [.string(screen.key), records])
            } else { view.showMenu(menu.items) }
        }
        return screen
    }

    static func chipRecords(_ chips: [ChatCustomInputChip]) -> Value {
        let records: [Value] = chips.map { chip in
            let icon = chip.symbol.flatMap { ChatInputChipsView.symbol($0, color: .black, size: 12) }
            let size = icon?.systemSize ?? .zero
            return .record([
                "id": .string(chip.id), "title": .string(chip.title), "on": .bool(chip.isOn),
                "icon": .string(icon == nil ? "" : chip.symbol ?? ""), "iconW": loomD(size.width), "iconH": loomD(size.height),
                "toggle": .bool(chip.toggle != nil)
            ])
        }
        return ["chips": .list(records)]
    }
}
