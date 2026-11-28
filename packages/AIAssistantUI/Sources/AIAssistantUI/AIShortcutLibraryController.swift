import Cocoa
import Localization
import TGUIKit
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import InputDataUI
import GeneralRows
import LocalAnimations
import LocalAgent

private final class Arguments {
    let menu: (AIShortcut) -> [ContextMenuItem]
    let create: () -> Void

    init(menu: @escaping (AIShortcut) -> [ContextMenuItem], create: @escaping () -> Void) {
        self.menu = menu
        self.create = create
    }
}

private struct State: Equatable {
    var shortcuts: [AIShortcut]
    var starters: [AIShortcut]
    var pinned: Set<String>
    var hasChat: Bool
}

private let _id_new = InputDataIdentifier("_id_new")

private func _id_shortcut(_ id: String) -> InputDataIdentifier {
    return InputDataIdentifier("_id_shortcut_\(id)")
}

struct AIPositionedRow<Content: Equatable>: Equatable {
    let content: Content
    let viewType: GeneralViewType
}

private func shortcutEntry(_ shortcut: AIShortcut, state: State, viewType: GeneralViewType, sectionId: Int32, index: Int32, arguments: Arguments) -> InputDataEntry {
    let content = AIShortcutLibraryRowItem.Content(icon: shortcut.displayIcon, title: shortcut.title, summary: AIShortcutScript.summary(shortcut.script, inChat: false), inChat: state.pinned.contains(shortcut.id))
    return .custom(sectionId: sectionId, index: index, value: .none, identifier: _id_shortcut(shortcut.id), equatable: InputDataEquatable(AIPositionedRow(content: content, viewType: viewType)), comparable: nil, item: { initialSize, stableId in
        return AIShortcutLibraryRowItem(initialSize, stableId: stableId, content: content, viewType: viewType, menu: {
            return arguments.menu(shortcut)
        })
    })
}

private func entries(_ state: State, arguments: Arguments) -> [InputDataEntry] {
    var entries: [InputDataEntry] = []
    var sectionId: Int32 = 0
    var index: Int32 = 0

    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1

    entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_new, data: .init(name: strings().aiShortcutLibraryControllerNewShortcut, color: theme.colors.accent, type: .none, viewType: .singleItem, action: arguments.create)))
    index += 1

    let saved = state.shortcuts
    if !saved.isEmpty {
        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1
        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().aiShortcutLibraryControllerYourShortcuts), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
        index += 1
        for (i, shortcut) in saved.enumerated() {
            entries.append(shortcutEntry(shortcut, state: state, viewType: bestGeneralViewType(saved, for: i), sectionId: sectionId, index: index, arguments: arguments))
            index += 1
        }
    }

    let starters = state.starters
    if !starters.isEmpty {
        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1
        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().aiShortcutLibraryControllerStarters), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
        index += 1
        for (i, shortcut) in starters.enumerated() {
            entries.append(shortcutEntry(shortcut, state: state, viewType: bestGeneralViewType(starters, for: i), sectionId: sectionId, index: index, arguments: arguments))
            index += 1
        }
    }

    entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().aiShortcutLibraryControllerShortcutsHelp), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem)))
    index += 1

    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1
    return entries
}

func AIShortcutLibraryController(context: any AccountContextProtocol, shortcuts: AIAssistantShortcuts, contents: AIAssistantChatContents?) -> InputDataModalController {
    let actionsDisposable = DisposableSet()
    let chat = contents.flatMap { shortcuts.chat($0) }
    let state: () -> State = {
        State(shortcuts: shortcuts.store.shortcuts, starters: shortcuts.store.starters, pinned: Set(shortcuts.store.pinned.map(\.id)), hasChat: chat != nil)
    }
    let statePromise = ValuePromise(state(), ignoreRepeated: true)
    actionsDisposable.add((shortcuts.changes |> deliverOnMainQueue).start(next: { _ in
        statePromise.set(state())
    }))

    var close: (() -> Void)?
    var getController: (() -> InputDataController?)?
    let rowView: (InputDataEntryId) -> NSView? = { id in
        return getController?()?.tableView.item(stableId: id)?.view
    }
    let presentationWindow: () -> Window = { [weak contents] in
        return contents?.floatingWindow ?? context.window
    }

    let arguments = Arguments(menu: { shortcut in
        var items: [ContextMenuItem] = []
        let needsChat = AIShortcutScript.needsChat(shortcut.script)
        if let contents, !needsChat || chat != nil {
            items.append(ContextMenuItem(strings().aiShortcutLibraryControllerRun, handler: {
                close?()
                shortcuts.run(shortcut, contents: contents)
            }, itemImage: MenuAnimation.menu_play.value))
        }
        if shortcuts.store.isPinned(shortcut.id) {
            items.append(ContextMenuItem(strings().aiShortcutLibraryControllerRemoveFromAllChats, handler: {
                shortcuts.store.unpin(shortcut.id)
                shortcuts.changed()
            }, itemImage: MenuAnimation.menu_clear_history.value))
        } else {
            items.append(ContextMenuItem(strings().aiShortcutLibraryControllerAddToAllChats, handler: {
                let saved = shortcuts.store.save(shortcut)
                shortcuts.store.pin(saved.id)
                shortcuts.changed()
            }, itemImage: MenuAnimation.menu_add.value))
        }
        items.append(ContextMenuItem(strings().aiShortcutLibraryControllerEdit, handler: {
            shortcuts.edit(shortcut, window: presentationWindow(), from: rowView(.custom(_id_shortcut(shortcut.id))))
        }, itemImage: MenuAnimation.menu_edit.value))
        items.append(ContextMenuItem(strings().aiShortcutLibraryControllerDuplicate, handler: {
            shortcuts.store.save(AIShortcut(title: shortcut.title + strings().aiShortcutLibraryControllerCopySuffix, icon: shortcut.icon, script: shortcut.script))
            shortcuts.changed()
        }, itemImage: MenuAnimation.menu_copy.value))
        if shortcuts.store.shortcuts.contains(where: { $0.id == shortcut.id }) {
            let window = presentationWindow()
            items.append(ContextSeparatorItem())
            items.append(ContextMenuItem(strings().aiShortcutLibraryControllerDelete, handler: {
                shortcuts.confirmDelete(shortcut, window: window)
            }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value))
        }
        return items
    }, create: {
        shortcuts.edit(nil, window: presentationWindow(), from: rowView(.general(_id_new)))
    })

    let signal = statePromise.get() |> deliverOnPrepareQueue |> map { state in
        return InputDataSignalValue(entries: entries(state, arguments: arguments))
    }

    let controller = InputDataController(dataSignal: signal, title: strings().aiShortcutLibraryControllerShortcuts, afterTransaction: { controller in
        let saved = shortcuts.store.shortcuts.map { InputDataEntryId.custom(_id_shortcut($0.id)) }
        var range = NSMakeRange(NSNotFound, 0)
        controller.tableView.enumerateItems { item in
            if let id = item.stableId.base as? InputDataEntryId, saved.contains(id) {
                if range.location == NSNotFound {
                    range.location = item.index
                }
                range.length += 1
            }
            return true
        }
        guard range.location != NSNotFound, range.length > 1 else {
            controller.tableView.resortController = nil
            return
        }
        let count = range.length
        let resort = TableResortController(resortRange: range, start: { _ in }, resort: { _ in }, complete: { from, to in
            let ids = shortcuts.store.shortcuts.map(\.id)
            let fromIndex = from - range.location
            guard fromIndex >= 0, fromIndex < ids.count, from != to else {
                return
            }
            shortcuts.store.move(ids[fromIndex], to: to - range.location)
            shortcuts.changed()
        }, updateItems: { [weak controller] resortView, items in
            guard let resortController = controller?.tableView.resortController, let hole = resortController.currentHoleIndex, let origin = resortController.resortRow else {
                return
            }
            let holePos = hole - range.location
            let originPos = origin - range.location
            for item in items {
                guard let view = item.view as? GeneralContainableRowView else {
                    continue
                }
                let pos = item.index - range.location
                let isDragged = view === resortView
                var visual = pos
                if isDragged {
                    visual = holePos
                } else if originPos < holePos, pos > originPos, pos <= holePos {
                    visual = pos - 1
                } else if originPos > holePos, pos >= holePos, pos < originPos {
                    visual = pos + 1
                }
                let corners: GeneralViewItemCorners = count == 1 ? .all : visual == 0 ? [.topLeft, .topRight] : visual == count - 1 ? [.bottomLeft, .bottomRight] : []
                view.containerView.setCorners(corners, animated: true)
                view.borderView.isHidden = visual == count - 1 || isDragged
            }
        })
        resort.completeDelay = 0
        controller.tableView.resortController = resort
    })
    getController = { [weak controller] in
        return controller
    }
    controller.onDeinit = {
        actionsDisposable.dispose()
    }

    let modalController = InputDataModalController(controller, size: NSMakeSize(380, 500))
    controller.leftModalHeader = ModalHeaderData(image: theme.icons.modalClose, handler: {
        close?()
    })
    close = { [weak modalController] in
        modalController?.modal?.close()
    }
    return modalController
}

final class AIShortcutLibraryRowItem: GeneralRowItem {
    struct Content: Equatable {
        let icon: String
        let title: String
        let summary: String
        let inChat: Bool
    }

    static let tileSize: CGFloat = 32

    let content: Content
    let menu: () -> [ContextMenuItem]
    let titleLayout: TextViewLayout
    let summaryLayout: TextViewLayout

    init(_ initialSize: NSSize, stableId: AnyHashable, content: Content, viewType: GeneralViewType, menu: @escaping () -> [ContextMenuItem]) {
        self.content = content
        self.menu = menu
        self.titleLayout = TextViewLayout(.initialize(string: content.title, color: theme.colors.text, font: .medium(.text)), maximumNumberOfLines: 1)
        self.summaryLayout = TextViewLayout(.initialize(string: content.summary, color: theme.colors.grayText, font: .normal(.small)), maximumNumberOfLines: 1)
        super.init(initialSize, stableId: stableId, viewType: viewType)
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        _ = super.makeSize(width, oldWidth: oldWidth)
        let textWidth = blockWidth - viewType.innerInset.left - viewType.innerInset.right - AIShortcutLibraryRowItem.tileSize - 12 - 30 - (content.inChat ? 24 : 0)
        titleLayout.measure(width: textWidth)
        summaryLayout.measure(width: textWidth)
        return true
    }

    override var height: CGFloat {
        return max(AIShortcutLibraryRowItem.tileSize, titleLayout.layoutSize.height + 2 + summaryLayout.layoutSize.height) + 20
    }

    override func viewClass() -> AnyClass {
        return AIShortcutLibraryRowView.self
    }

    override var accessibilityLabel: String? {
        return [content.title, content.summary, content.inChat ? strings().aiShortcutLibraryControllerInAllChats : ""].filter { !$0.isEmpty }.joined(separator: strings().aiShortcutLibraryControllerListSeparator)
    }
}

private final class AIShortcutLibraryRowView: GeneralContainableRowView {
    private let tile = View(frame: NSMakeRect(0, 0, AIShortcutLibraryRowItem.tileSize, AIShortcutLibraryRowItem.tileSize))
    private let iconView = TextView()
    private let titleView = TextView()
    private let summaryView = TextView()
    private let check = ImageView()
    private let more = ImageView()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        tile.layer?.cornerRadius = 9
        tile.addSubview(iconView)
        addSubview(tile)
        addSubview(titleView)
        addSubview(summaryView)
        check.isAccessibilityDecorative = true
        more.isAccessibilityDecorative = true
        addSubview(check)
        addSubview(more)
        for view in [iconView, titleView, summaryView] {
            view.isSelectable = false
            view.userInteractionEnabled = false
        }
        containerView.set(handler: { [weak self] control in
            self?.showMenu(control)
        }, for: .Click)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func showMenu(_ control: Control) {
        guard let item = item as? AIShortcutLibraryRowItem, let event = Control.currentInteractionEvent else {
            return
        }
        let items = item.menu()
        guard !items.isEmpty else {
            return
        }
        let menu = ContextMenu()
        for entry in items {
            menu.addItem(entry)
        }
        AppMenu.show(menu: menu, event: event, for: more)
    }

    override var additionBorderInset: CGFloat {
        return AIShortcutLibraryRowItem.tileSize + 12
    }

    override func updateColors() {
        super.updateColors()
        containerView.set(background: backdorColor, for: .Normal)
        containerView.set(background: theme.colors.grayHighlight, for: .Highlight)
    }

    override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)
        guard let item = item as? AIShortcutLibraryRowItem else {
            return
        }
        tile.backgroundColor = theme.colors.grayBackground
        let icon = TextViewLayout(.initialize(string: item.content.icon, font: .normal(17)), maximumNumberOfLines: 1)
        icon.measure(width: AIShortcutLibraryRowItem.tileSize)
        iconView.update(icon)
        titleView.update(item.titleLayout)
        summaryView.update(item.summaryLayout)
        check.isHidden = !item.content.inChat
        if #available(macOS 11.0, *) {
            check.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 15, weight: .regular))?.precomposed(theme.colors.accent)
            more.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 14, weight: .semibold))?.precomposed(theme.colors.grayIcon)
        }
        check.sizeToFit()
        more.sizeToFit()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let item = item as? AIShortcutLibraryRowItem else {
            return
        }
        let inset = item.viewType.innerInset
        let height = containerView.frame.height
        tile.setFrameOrigin(NSMakePoint(inset.left, (height - tile.frame.height) / 2))
        iconView.center()
        let x = tile.frame.maxX + 12
        let textHeight = titleView.frame.height + 2 + summaryView.frame.height
        titleView.setFrameOrigin(NSMakePoint(x, (height - textHeight) / 2))
        summaryView.setFrameOrigin(NSMakePoint(x, titleView.frame.maxY + 2))
        more.setFrameOrigin(NSMakePoint(containerView.frame.width - inset.right - more.frame.width, (height - more.frame.height) / 2))
        check.setFrameOrigin(NSMakePoint(more.frame.minX - 8 - check.frame.width, (height - check.frame.height) / 2))
    }
}
