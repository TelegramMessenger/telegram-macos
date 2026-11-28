import AppKit

public enum AXAgentRole {
    public static let actionable: Set<String> = ["button", "switch", "checkbox", "radio", "tab", "link", "text_field", "search_field", "slider", "stepper", "popup", "menu_item", "row", "cell", "disclosure", "segment"]
    public static let pressable: Set<String> = ["button", "switch", "checkbox", "radio", "tab", "link", "popup", "menu_item", "row", "cell", "disclosure", "segment"]
    public static let editable: Set<String> = ["text_field", "search_field", "slider", "stepper"]
    public static let scrollable: Set<String> = ["list", "table", "scroll"]

    public static func name(role: NSAccessibility.Role?, subrole: NSAccessibility.Subrole?) -> String {
        if let subrole {
            switch subrole {
            case .secureTextField:
                return "secure_field"
            case .searchField:
                return "search_field"
            case .switch, .toggle:
                return "switch"
            case NSAccessibility.Subrole(rawValue: "AXTabButton"):
                return "tab"
            case .closeButton, .minimizeButton, .zoomButton, .fullScreenButton:
                return "window_button"
            case .dialog, .systemDialog, .floatingWindow, .systemFloatingWindow:
                return "dialog"
            default:
                break
            }
        }
        guard let role else {
            return "other"
        }
        switch role {
        case .button:
            return "button"
        case .checkBox:
            return "checkbox"
        case .radioButton:
            return "radio"
        case .tabGroup:
            return "tabs"
        case .textField, .textArea, .comboBox:
            return "text_field"
        case .row:
            return "row"
        case .cell:
            return "cell"
        case .link:
            return "link"
        case .slider:
            return "slider"
        case .incrementor:
            return "stepper"
        case .popUpButton, .menuButton:
            return "popup"
        case .menuItem, .menuBarItem:
            return "menu_item"
        case .menu, .menuBar:
            return "menu"
        case .staticText:
            return "text"
        case NSAccessibility.Role(rawValue: "AXHeading"):
            return "heading"
        case .image:
            return "image"
        case .list:
            return "list"
        case .table, .outline, .grid, .browser:
            return "table"
        case .group, .splitGroup, .layoutArea, .layoutItem, .matte:
            return "group"
        case .scrollArea:
            return "scroll"
        case .sheet, .popover, .drawer:
            return "dialog"
        case .window:
            return "window"
        case .disclosureTriangle:
            return "disclosure"
        case .progressIndicator, .busyIndicator, .levelIndicator, .valueIndicator, .relevanceIndicator:
            return "progress"
        case .toolbar:
            return "toolbar"
        case .radioGroup:
            return "radio_group"
        case .scrollBar, .splitter, .growArea, .handle, .ruler, .rulerMarker, .column:
            return "chrome"
        default:
            let raw = role.rawValue.hasPrefix("AX") ? String(role.rawValue.dropFirst(2)) : role.rawValue
            return raw.lowercased()
        }
    }
}
