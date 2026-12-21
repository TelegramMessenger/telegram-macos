import ColorPalette
import InputDataUI
import ChatCore
import AppKit
import InputTextView
import LoomCore
import LoomUI
import RichTextEditorCore
import RichTextEditorViews
import TelegramTheme
import LoomAppKit; import FoundationUtils

@available(macOS 12, *)
extension RichTextEditorCoordinator {
    private static let toolbarMenu = ChatPresentationDocument("chat.rich_editor.toolbar-menu", bundle: .module)

    static func formatMenuItems(_ editor: RichTextEditorView, premium: Bool,
                                action: (@escaping () -> Void) -> () -> Void, prompts: [String: () -> Void]) -> [ContextMenuItem] {
        let state = editor.currentFormatState()
        var actions = prompts
        actions["bold"] = action { editor.toggleBold() }
        actions["italic"] = action { editor.toggleItalic() }
        actions["underline"] = action { editor.toggleUnderline() }
        actions["strikethrough"] = action { editor.toggleStrikethrough() }
        actions["code"] = action { editor.toggleInlineCode() }
        actions["spoiler"] = action { editor.toggleSpoiler() }
        for style in ParagraphStyleName.allCases {
            actions[style.rawValue] = action { editor.setParagraphStyle(style) }
        }
        return toolbarItems([
            "kind": "format", "premium": .bool(premium),
            "style": editor.currentParagraphFormatState().style.map { .string($0.rawValue) } ?? .null,
            "bold": .bool(state.bold), "italic": .bool(state.italic), "underline": .bool(state.underline),
            "strikethrough": .bool(state.strikethrough), "code": .bool(state.inlineCode), "spoiler": .bool(state.spoiler),
            "canInsertInlineButton": .bool(editor.canInsertInlineButton), "structuralTableSelection": .bool(editor.hasStructuralTableSelection),
            "canInsertButtonRow": .bool(editor.canInsertButtonRow)
        ], actions: actions)
    }

    static func quoteMenuItems(_ editor: RichTextEditorView, action: (@escaping () -> Void) -> () -> Void) -> [ContextMenuItem] {
        let transforms = [
            "codeBlock": { editor.makeCodeBlock() },
            "pullQuote": { editor.makePullQuote() },
            "blockQuote": { editor.wrapInBlockQuote() }
        ]
        let commands = Dictionary(uniqueKeysWithValues: transforms.keys.map { id in
            (id, action {
                for phase in ["before", "after"] {
                    let step = toolbarMenu.format([
                        "kind": "quoteTransform", "command": .string(id), "phase": .string(phase),
                        "inCodeBlock": .bool(editor.isCaretInCodeBlock),
                        "inPullQuote": .bool(editor.currentParagraphFormatState().isPullQuote)
                    ])?.asString
                    if let step { transforms[step]?() }
                }
            })
        })
        return toolbarItems(["kind": "quote", "inTable": .bool(editor.isCaretInTable)], actions: commands)
    }

    static func attachMenuItems(_ editor: RichTextEditorView, premium: Bool, actions: [String: () -> Void]) -> [ContextMenuItem] {
        toolbarItems(["kind": "attach", "inTable": .bool(editor.isCaretInTable), "premium": .bool(premium)], actions: actions)
    }

    static func listMenuItems(_ editor: RichTextEditorView, premium: Bool, action: (@escaping () -> Void) -> () -> Void) -> [ContextMenuItem] {
        let list: String
        switch editor.currentParagraphFormatState().list {
        case .none: list = "none"
        case let .marker(marker): list = marker.rawValue
        case .mixed: list = "mixed"
        }
        return toolbarItems(
            ["kind": "list", "list": .string(list), "inTable": .bool(editor.isCaretInTable), "premium": .bool(premium)],
            actions: [
                "listNone": { editor.setList(nil) },
                "bullet": { editor.setList(.bullet) },
                "ordered": { editor.setList(.ordered) },
                "checklist": { editor.setList(.checklist) },
                "indent": { editor.indent() },
                "outdent": { editor.outdent() }
            ], action: action
        )
    }

    static func tableMenuItems(_ editor: RichTextEditorView, premium: Bool, action: (@escaping () -> Void) -> () -> Void) -> [ContextMenuItem] {
        let highlight = cellHighlightColor
        return toolbarItems(
            ["kind": "table", "inTable": .bool(editor.isCaretInTable), "premium": .bool(premium),
             "bordered": .bool(editor.isCaretTableBordered), "compact": .bool(editor.isCaretTableCompact)],
            actions: [
                "insertTable": { editor.insertTable(rows: 2, cols: 2) },
                "insertAbove": { editor.insertTableRowAbove() },
                "insertBelow": { editor.insertTableRowBelow() },
                "insertLeft": { editor.insertTableColumnLeft() },
                "insertRight": { editor.insertTableColumnRight() },
                "highlight": { editor.setTableCellHighlight(highlight) },
                "removeHighlight": { editor.removeTableCellHighlight() },
                "alignLeft": { editor.setTableColumnAlignment(.left) },
                "alignCenter": { editor.setTableColumnAlignment(.center) },
                "alignRight": { editor.setTableColumnAlignment(.right) },
                "toggleBorders": { editor.toggleTableBordered() },
                "toggleCompact": { editor.toggleTableCompact() },
                "deleteRow": { editor.deleteTableRow() },
                "deleteColumn": { editor.deleteTableColumn() }
            ], action: action
        )
    }

    private static func toolbarItems(_ facts: Value, actions: [String: () -> Void],
                                     action: (@escaping () -> Void) -> () -> Void = { $0 }) -> [ContextMenuItem] {
        let rows = toolbarMenu.format(facts)?.asList ?? []
        return menuItems(rows, actions: actions.mapValues(action), presentation: presentation.colors)
    }

    private static func menuItems(_ rows: [Value], actions: [String: () -> Void], presentation: ColorPalette) -> [ContextMenuItem] {
        rows.compactMap { row in
            if row == .string("separator") { return ContextMenuItem.separator() }
            guard case let .record(entry) = row, let id = entry["id"]?.asString,
                  let title = entry["title"]?.asString else { return nil }
            let image = entry["icon"]?.asString.flatMap(TelegramThemeImage.init(rawValue:)).map(menuIcon)
            if let children = entry["children"]?.asList {
                let submenu = LoomMenuHost.menu(menuItems(children, actions: actions, presentation: presentation), presentation: presentation)
                let item = ContextMenuItem(title, image: image)
                item.templateImage = image
                item.documentSubmenu = submenu
                return item
            }
            guard let handler = actions[id] else { return nil }
            let state: NSControl.StateValue? = entry["checked"] == .bool(true) ? .on : nil
            let locked = entry["locked"] == .bool(true)
            let item: ContextMenuItem
            if let image, let spans = entry["spans"], let height = entry["height"] {
                item = HeadingMenuItem(title, spans: spans, height: height, handler: handler, state: state, templateImage: image, locked: locked)
            } else {
                let animation = entry["animation"]?.asString
                item = ContextMenuItem(title, handler: handler, image: image, state: state,
                                       destructive: entry["destructive"] == .bool(true), itemImage: animation, locked: locked)
                item.templateImage = image
            }
            item.isEnabled = entry["enabled"] != .bool(false)
            if item.locked { item.lockImage = TelegramThemeHooks.shared.image(.iconMenuStar) }
            return item
        }
    }
}

private final class HeadingMenuItem: ContextMenuItem {
    private let height: Value

    init(_ title: String, spans: Value, height: Value, handler: @escaping () -> Void, state: NSControl.StateValue?, templateImage: NSImage, locked: Bool) {
        self.height = height
        super.init(title, handler: handler, image: templateImage, state: state, titleSpans: spans, locked: locked)
        self.templateImage = templateImage
    }

    override var rowFields: [String: Any] { ["height": height] }
}
