public enum LoomSkinThemeKeys {
    public static let derived: [String: String] = [
        "chatName": "text", "chatListHover": "highlight",
        "sidebar": "background", "sidebarSelected": "clear", "sidebarIcon": "text", "sidebarText": "text",
        "sidebarIconSelected": "accent", "sidebarTextSelected": "accent", "sidebarBadge": "accent", "sidebarBadgeMuted": "grayIcon",
        "searchField": "surface", "searchFieldFocused": "surface", "searchFieldBorder": "separator",
        "onlineDot": "accent", "delivery": "accentIcon", "draftLabel": "red",
        "chatListService": "secondary", "chatListPreview": "secondary", "chatListDate": "secondary", "chatListArchiveName": "text",
        "sectionBar": "surface", "sectionBarText": "secondary",
        "serviceBackground": "emptyChatService", "serviceText": "emptyChatServiceText",
        "accentFill": "accent", "panelBackground": "card", "boxTitle": "text", "rowText": "text",
        "controlOff": "grayIcon", "toggleOff": "track", "buttonHover": "highlight", "buttonRipple": "highlight", "dangerHover": "highlight",
        "divider": "background", "shadowLine": "separator",
        "tooltip": "background", "tooltipText": "text", "tooltipBorder": "separator", "toast": "background", "toastText": "text",
        "filledButton": "accent", "filledButtonHover": "accentHighlight", "filledButtonText": "accentText",
    ]

    public static func complete<Color>(_ colors: inout [String: Color], dark: Bool, srgb: (UInt32) -> Color, faded: (Color, Double) -> Color) {
        cascade(&colors)
        if colors["storyUnreadStart"] == nil { colors["storyUnreadStart"] = srgb(0x34C76F) }
        if colors["storyUnreadEnd"] == nil { colors["storyUnreadEnd"] = srgb(0x3DA1FD) }
        if colors["storyRead"] == nil {
            colors["storyRead"] = dark ? colors["secondary"].map { faded($0, 0.5) } : srgb(0xD8D8E1)
        }
    }

    public static func cascade<Color>(_ colors: inout [String: Color]) {
        for (key, base) in derived where colors[key] == nil {
            if let color = colors[base] { colors[key] = color }
        }
    }
}
