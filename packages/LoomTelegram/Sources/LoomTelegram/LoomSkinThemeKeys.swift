import Foundation

public enum LoomSkinThemeKeys {
    public static let derived: [String: String] = [
        "chatName": "text", "chatListHover": "highlight",
        "sidebar": "background", "sidebarSelected": "clear", "sidebarIcon": "text", "sidebarText": "text",
        "sidebarIconSelected": "accent", "sidebarTextSelected": "accent", "sidebarBadge": "accent", "sidebarBadgeMuted": "grayIcon",
        "searchField": "surface", "searchFieldFocused": "surface", "searchFieldBorder": "separator",
        "onlineDot": "accent", "delivery": "accentIcon", "draftLabel": "red", "scrollButton": "card", "scrollButtonHover": "highlight", "scrollButtonRipple": "track", "scrollButtonIcon": "grayIcon",
        "chatListService": "secondary", "chatListPreview": "secondary", "chatListDate": "secondary", "chatListArchiveName": "text",
        "sectionBar": "surface", "sectionBarText": "secondary",
        "serviceBackground": "emptyChatService", "serviceText": "emptyChatServiceText",
        "accentFill": "accent", "panelBackground": "card", "boxTitle": "text", "rowText": "text",
        "controlOff": "grayIcon", "toggleOff": "track", "buttonHover": "highlight", "buttonRipple": "highlight", "dangerHover": "highlight",
        "divider": "background", "shadowLine": "separator",
        "tooltip": "background", "tooltipText": "text", "tooltipBorder": "separator", "toast": "background", "toastText": "text", "toastLink": "accent",
        "filledButton": "accent", "filledButtonHover": "accentHighlight", "filledButtonText": "accentText",
    ]

    public static func cascade<Ink>(_ colors: inout [String: Ink]) {
        for (key, base) in derived where colors[key] == nil {
            if let color = colors[base] { colors[key] = color }
        }
    }
}
