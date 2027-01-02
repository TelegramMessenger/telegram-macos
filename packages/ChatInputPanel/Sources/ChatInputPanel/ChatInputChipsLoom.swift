import Foundation
import TelegramTheme
import ChatModeTypes
import InputDataUI
import LoomApp
import LoomTelegram

private struct ChatInputChipFacts: LoomEncodableRecord {
    let id, title: String, on: Bool, icon: String, iconW, iconH: CGFloat, toggle: Bool
}

extension ChatInputPartScreen {
    static func chips(items: @escaping () -> [ChatCustomInputChip], attachMenu: @escaping () -> LoomMenuHost? = { nil }) -> ChatInputPartScreen {
        let screen = ChatInputPartScreen(kind: "chips", state: ["c": chipRecords(items())], images: nil)
        screen.onEvent = { [weak screen] name, args in
            guard let screen, let view = screen.menuView else { return }
            if name == "partAttach" {
                if let menu = attachMenu() { view.showMenu(menu.items) }
            } else {
                let chips = items()
                guard let i = args.last?.asInt, chips.indices.contains(i) else { return }
                if name == "partToggle" { chips[i].toggle?(); return }
                guard name == "partMenu" else { return }
                view.showMenu(chips[i].menu())
            }
        }
        return screen
    }

    static func chipRecords(_ chips: [ChatCustomInputChip]) -> Value {
        let records = chips.map { chip in
            let icon = chip.symbol.flatMap { Hosts.current.symbol($0, color: .black, size: 12, weight: .medium) }
            let size = icon?.systemSize ?? .zero
            return ChatInputChipFacts(id: chip.id, title: chip.title, on: chip.isOn, icon: icon == nil ? "" : chip.symbol ?? "",
                                      iconW: size.width, iconH: size.height, toggle: chip.toggle != nil)
        }
        return ["chips": records.loomValue]
    }
}
