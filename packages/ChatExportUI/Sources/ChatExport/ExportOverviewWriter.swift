import Foundation
import TelegramRust

package struct ExportInfoRow {
    public let label: String
    package let value: String
    package init(label: String, value: String) {
        self.label = label
        self.value = value
    }
}

package struct ExportListEntry {
    package let colorIndex: Int
    package let initials: String
    public let title: String
    package let subtitle: String?
    public let info: [String]
    package let href: String?
    package let photoSrc: String?
    package init(colorIndex: Int, initials: String, title: String, subtitle: String?, info: [String] = [], href: String? = nil, photoSrc: String? = nil) {
        self.colorIndex = colorIndex
        self.initials = initials
        self.title = title
        self.subtitle = subtitle
        self.info = info
        self.href = href
        self.photoSrc = photoSrc
    }
}

package struct ExportMenuItem {
    public let title: String
    package let counter: String?
    package let href: String
    package init(title: String, counter: String?, href: String) {
        self.title = title
        self.counter = counter
        self.href = href
    }
}

package struct ExportStoryGridItem {
    package let mediaSrc: String?
    package let thumbSrc: String?
    package let isVideo: Bool
    package let caption: String
    package let dateBadge: String
    package let colorIndex: Int
    package init(mediaSrc: String?, thumbSrc: String?, isVideo: Bool, caption: String, dateBadge: String, colorIndex: Int) {
        self.mediaSrc = mediaSrc
        self.thumbSrc = thumbSrc
        self.isVideo = isVideo
        self.caption = caption
        self.dateBadge = dateBadge
        self.colorIndex = colorIndex
    }
}

package struct ExportChatPaneItem {
    package let colorIndex: Int
    package let initials: String
    public let title: String
    package let subtitle: String?
    package let messagesHref: String
    package let photoSrc: String?
    package init(colorIndex: Int, initials: String, title: String, subtitle: String?, messagesHref: String, photoSrc: String?) {
        self.colorIndex = colorIndex
        self.initials = initials
        self.title = title
        self.subtitle = subtitle
        self.messagesHref = messagesHref
        self.photoSrc = photoSrc
    }
}

package final class ExportOverviewWriter {
    package let baseURL: URL
    private let themeColors: ExportThemeColors?
    package private(set) var writeError: Error?

    package init(baseURL: URL, themeColors: ExportThemeColors? = nil) {
        self.baseURL = baseURL
        self.themeColors = themeColors
    }

    package func writeAssets() throws {
        try ExportHTMLAssets.write(to: baseURL, colors: themeColors)
    }

    package func writeIndex(fileName: String, title: String, accountName: String?, accountAvatarSrc: String?, accountColorIndex: Int, accountInitials: String, menu: [ExportMenuItem], chatsHeader: String?, chats: [ExportListEntry]) {
        var input: [UInt8] = []
        ExportWire.appendString(title, to: &input)
        if let accountName {
            ExportWire.appendBool(true, to: &input)
            ExportWire.appendString(accountName, to: &input)
            ExportWire.appendOptionalString(accountAvatarSrc, to: &input)
            ExportWire.appendI64(Int64(accountColorIndex), to: &input)
            ExportWire.appendString(accountInitials, to: &input)
        } else {
            ExportWire.appendBool(false, to: &input)
        }
        ExportWire.appendU32(menu.count, to: &input)
        for item in menu {
            ExportWire.appendString(item.title, to: &input)
            ExportWire.appendOptionalString(item.counter, to: &input)
            ExportWire.appendString(item.href, to: &input)
        }
        ExportWire.appendOptionalString(chatsHeader, to: &input)
        appendEntries(chats, to: &input)
        writePage(fileName: fileName, kind: 0, input: input)
    }

    package func writePersonalInfo(fileName: String, title: String, colorIndex: Int, initials: String, photoSrcs: [String], rows: [ExportInfoRow]) {
        var input: [UInt8] = []
        ExportWire.appendString(title, to: &input)
        ExportWire.appendI64(Int64(colorIndex), to: &input)
        ExportWire.appendString(initials, to: &input)
        ExportWire.appendU32(photoSrcs.count, to: &input)
        for photo in photoSrcs { ExportWire.appendString(photo, to: &input) }
        ExportWire.appendU32(rows.count, to: &input)
        for row in rows {
            ExportWire.appendString(row.label, to: &input)
            ExportWire.appendString(row.value, to: &input)
        }
        writePage(fileName: fileName, kind: 1, input: input)
    }

    package func writeListPage(fileName: String, title: String, about: String?, entries: [ExportListEntry]) {
        var input: [UInt8] = []
        ExportWire.appendString(title, to: &input)
        ExportWire.appendOptionalString(about, to: &input)
        appendEntries(entries, to: &input)
        writePage(fileName: fileName, kind: 2, input: input)
    }

    package func writeStoriesGrid(fileName: String, title: String, about: String?, items: [ExportStoryGridItem]) {
        var input: [UInt8] = []
        ExportWire.appendString(title, to: &input)
        ExportWire.appendOptionalString(about, to: &input)
        ExportWire.appendU32(items.count, to: &input)
        for item in items {
            ExportWire.appendOptionalString(item.mediaSrc, to: &input)
            ExportWire.appendOptionalString(item.thumbSrc, to: &input)
            ExportWire.appendBool(item.isVideo, to: &input)
            ExportWire.appendString(item.caption, to: &input)
            ExportWire.appendString(item.dateBadge, to: &input)
            ExportWire.appendI64(Int64(item.colorIndex), to: &input)
        }
        writePage(fileName: fileName, kind: 3, input: input)
    }

    package func writeChatsPane(fileName: String, title: String, chats: [ExportChatPaneItem]) {
        var input: [UInt8] = []
        ExportWire.appendString(title, to: &input)
        ExportWire.appendU32(chats.count, to: &input)
        for chat in chats {
            ExportWire.appendI64(Int64(chat.colorIndex), to: &input)
            ExportWire.appendString(chat.initials, to: &input)
            ExportWire.appendString(chat.title, to: &input)
            ExportWire.appendOptionalString(chat.subtitle, to: &input)
            ExportWire.appendString(chat.messagesHref, to: &input)
            ExportWire.appendOptionalString(chat.photoSrc, to: &input)
        }
        writePage(fileName: fileName, kind: 4, input: input)
    }

    private func appendEntries(_ entries: [ExportListEntry], to out: inout [UInt8]) {
        ExportWire.appendU32(entries.count, to: &out)
        for entry in entries {
            ExportWire.appendI64(Int64(entry.colorIndex), to: &out)
            ExportWire.appendString(entry.initials, to: &out)
            ExportWire.appendString(entry.title, to: &out)
            ExportWire.appendOptionalString(entry.subtitle, to: &out)
            ExportWire.appendU32(entry.info.count, to: &out)
            for item in entry.info { ExportWire.appendString(item, to: &out) }
            ExportWire.appendOptionalString(entry.href, to: &out)
            ExportWire.appendOptionalString(entry.photoSrc, to: &out)
        }
    }

    private func writePage(fileName: String, kind: UInt64, input: [UInt8]) {
        do {
            guard let bytes = telegram_export_text_page(kind, input, input.count).bytes else {
                throw CocoaError(.fileReadCorruptFile)
            }
            try Data(bytes).write(to: baseURL.appendingPathComponent(fileName))
        } catch {
            writeError = writeError ?? error
        }
    }
}
