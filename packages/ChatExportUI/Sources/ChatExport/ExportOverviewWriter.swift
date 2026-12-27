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
        write(fileName, kind: 0, title: title) { text in
            text.put(accountName ?? "")
            text.put(accountAvatarSrc)
            text.put(accountColorIndex)
            text.put(accountInitials)
            text.put(menu) {
                $0.put($1.title)
                $0.put($1.counter)
                $0.put($1.href)
            }
            text.put(chatsHeader)
            text.put(chats, Self.put)
        }
    }

    package func writePersonalInfo(fileName: String, title: String, colorIndex: Int, initials: String, photoSrcs: [String], rows: [ExportInfoRow]) {
        write(fileName, kind: 1, title: title) { text in
            text.put(colorIndex)
            text.put(initials)
            text.put(photoSrcs) { $0.put($1) }
            text.put(rows) {
                $0.put($1.label)
                $0.put($1.value)
            }
        }
    }

    package func writeListPage(fileName: String, title: String, about: String?, entries: [ExportListEntry]) {
        write(fileName, kind: 2, title: title) { text in
            text.put(about)
            text.put(entries, Self.put)
        }
    }

    package func writeStoriesGrid(fileName: String, title: String, about: String?, items: [ExportStoryGridItem]) {
        write(fileName, kind: 3, title: title) { text in
            text.put(about)
            text.put(items) {
                $0.put($1.mediaSrc)
                $0.put($1.thumbSrc)
                $0.put($1.isVideo)
                $0.put($1.caption)
                $0.put($1.dateBadge)
                $0.put($1.colorIndex)
            }
        }
    }

    package func writeChatsPane(fileName: String, title: String, chats: [ExportChatPaneItem]) {
        write(fileName, kind: 4, title: title) { text in
            text.put(chats) {
                $0.put($1.colorIndex)
                $0.put($1.initials)
                $0.put($1.title)
                $0.put($1.subtitle)
                $0.put($1.messagesHref)
                $0.put($1.photoSrc)
            }
        }
    }

    private static func put(_ text: inout ExportText, _ entry: ExportListEntry) {
        text.put(entry.colorIndex)
        text.put(entry.initials)
        text.put(entry.title)
        text.put(entry.subtitle)
        text.put(entry.href)
        text.put(entry.photoSrc)
        text.put(entry.info) { $0.put($1) }
    }

    private func write(_ fileName: String, kind: UInt64, title: String, _ page: (inout ExportText) -> Void) {
        var text = ExportText { $0.put(title) }
        page(&text)
        do {
            try Data(text.answer(telegram_export_overview, kind)).write(to: baseURL.appendingPathComponent(fileName))
        } catch { writeError = writeError ?? error }
    }
}
