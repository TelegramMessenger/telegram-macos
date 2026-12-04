import Cocoa
import TGUIKit
import TelegramContext
import TelegramTheme
import ChatModeTypes
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI

final class ChatInputChipsLoomHost {
    final class Actions {
        var chips: [ChatCustomInputChip] = []
        var attachMenu: (() -> ContextMenu?)?
        var legacyMenu: (([ContextMenuItem]) -> Void)?
        let picks = LoomContextMenuRecords.Picks()

        func records(_ menu: ContextMenu?) -> Value {
            guard let menu else { return .list([]) }
            if let records = LoomContextMenuRecords.records(menu, picks: picks, color: theme.colors.text) {
                return records
            }
            legacyMenu?(menu.contextItems)
            return .list([])
        }
    }

    let screen: ChatInputPartScreen
    let actions: Actions
    private let images: ChatLoomImageMap
    private var last: Value

    var view: NSView { screen.view }

    convenience init?(context: any AccountContextProtocol, chips: [ChatCustomInputChip], attach: CGImage?, attachLabel: String, theme: TelegramPresentationTheme, size: NSSize) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        self.init(environment: environment, chips: chips, attach: attach, attachLabel: attachLabel, theme: theme, size: size)
    }

    init?(environment: LoomUIEnvironment, chips: [ChatCustomInputChip], attach: CGImage?, attachLabel: String, theme: TelegramPresentationTheme, size: NSSize) {
        let actions = Actions()
        let images = ChatLoomImageMap(prefix: "chatChips")
        let libraries = LoomLibraries([LoomTelegramLibraries.chatChips])
        libraries.implementAction("chatChips.toggle") { [weak actions] args, _ in
            guard let actions, let index = args.first?.asInt, index >= 0, index < actions.chips.count else { return }
            actions.chips[index].toggle?()
        }
        libraries.implementAction("chatChips.pick") { [weak actions] args, _ in
            guard let id = args.first else { return }
            actions?.picks.pick(id)
        }
        libraries.implement("chatChips.menu") { [weak actions] args in
            guard let actions, let index = args.first?.asInt, index >= 0, index < actions.chips.count else { return .list([]) }
            let menu = ContextMenu()
            actions.chips[index].menu().forEach(menu.addItem)
            return actions.records(menu)
        }
        libraries.implement("chatChips.attachMenu") { [weak actions] _ in
            actions?.records(actions?.attachMenu?()) ?? .list([])
        }
        let (value, names) = Self.record(chips, attach: attach, attachLabel: attachLabel, theme: theme)
        images.images = names
        actions.chips = chips
        let frame = NSRect(origin: .zero, size: size)
        guard let screen = ChatInputPartScreen(.bundled(id: "chat.input.chips", bundle: .module), environment: environment, account: nil, frame: frame, state: ["c": value], libraries: libraries, images: images) else { return nil }
        self.screen = screen
        self.actions = actions
        self.images = images
        self.last = value
        actions.legacyMenu = { [weak screen] items in
            screen?.menuView?.showMenu(items)
        }
    }

    static func color(_ color: NSColor) -> String {
        ChatInputAccessoryLoomContent.color(color)
    }

    func update(_ chips: [ChatCustomInputChip], attach: CGImage?, attachLabel: String, theme: TelegramPresentationTheme) {
        actions.chips = chips
        let (value, names) = Self.record(chips, attach: attach, attachLabel: attachLabel, theme: theme)
        images.images = names
        guard value != last else { return }
        last = value
        _ = screen.handle("update", [value])
    }

    private static func record(_ chips: [ChatCustomInputChip], attach: CGImage?, attachLabel: String, theme: TelegramPresentationTheme) -> (Value, [String: CGImage]) {
        var names: [String: CGImage] = [:]
        let attachName = attach.map { "chatChips:attach:\(UInt(bitPattern: ObjectIdentifier($0).hashValue))" } ?? ""
        if let attach {
            names["chatChips:attach"] = attach
            names[attachName] = attach
        }
        let records: [Value] = chips.map { chip in
            let fg = chip.isOn ? theme.colors.accent : theme.colors.text
            let base = chip.isOn ? theme.colors.accent : theme.colors.grayText
            var icon = ""
            var iconSize = NSSize.zero
            if let symbol = chip.symbol, let image = ChatInputChipsView.symbol(symbol, color: fg, size: 12) {
                icon = "chatChips:sym:\(symbol):\(Self.color(fg))"
                names[icon] = image
                iconSize = image.systemSize
            }
            let textHeight = TextViewLayout(.initialize(string: chip.title, color: fg, font: .medium(.text)), maximumNumberOfLines: 1, truncationType: .end)
            textHeight.measure(width: 180)
            return .record(LoomRecord([
                "id": .string(chip.id),
                "title": .string(chip.title),
                "fg": .string(Self.color(fg)),
                "bg": .string(Self.color(base.withAlphaComponent(0.12))),
                "hover": .string(Self.color(base.withAlphaComponent(0.2))),
                "icon": .string(icon),
                "iconW": .double(Double(iconSize.width)),
                "iconH": .double(Double(iconSize.height)),
                "iconY": .double(Double(floor((28 - iconSize.height) / 2))),
                "textY": .double(Double(floor((28 - textHeight.layoutSize.height) / 2))),
                "toggle": .bool(chip.toggle != nil),
            ]))
        }
        let value: Value = .record(LoomRecord([
            "attach": .string(attachName),
            "attachW": .double(Double(attach?.backingSize.width ?? 0)),
            "attachH": .double(Double(attach?.backingSize.height ?? 0)),
            "attachX": .double(Double((32 - (attach?.backingSize.width ?? 0)) / 2)),
            "attachY": .double(Double((32 - (attach?.backingSize.height ?? 0)) / 2)),
            "attachLabel": .string(attachLabel),
            "chips": .list(records),
        ]))
        return (value, names)
    }
}

final class ChatInputChipsProvider {
    static var height: CGFloat { ChatInputChipsView.height }

    let host: ChatInputChipsLoomHost
    private let role: String
    private(set) var chips: [ChatCustomInputChip] = []
    private var attachLabel = ""

    var screen: ChatInputPartScreen { host.screen }
    var view: NSView { host.view }

    init?(context: any AccountContextProtocol, role: String = "chips") {
        let presentation = TelegramTheme.theme
        guard let host = ChatInputChipsLoomHost(context: context, chips: [], attach: presentation.icons.chat_input_attach, attachLabel: "", theme: presentation, size: NSMakeSize(200, ChatInputChipsView.height)) else { return nil }
        self.host = host
        self.role = role
        host.view.wantsLayer = true
        host.screen.role = role
    }

    func attach(to document: ChatInputDocumentHost) {
        guard !screen.isAttached else { return }
        screen.view.removeFromSuperview()
        screen.attach(to: document, role: role)
    }

    func detach(animated: Bool) {
        screen.detach(fade: animated ? 0.2 : 0)
    }

    func setAttachMenu(_ menu: (() -> ContextMenu?)?, accessibilityLabel: String?) {
        host.actions.attachMenu = menu
        attachLabel = accessibilityLabel ?? ""
        push()
    }

    func update(_ chips: [ChatCustomInputChip]) {
        guard chips != self.chips else { return }
        self.chips = chips
        push()
    }

    func updateLocalizationAndTheme() {
        push()
    }

    private func push() {
        let presentation = TelegramTheme.theme
        host.update(chips, attach: presentation.icons.chat_input_attach, attachLabel: attachLabel, theme: presentation)
    }
}
