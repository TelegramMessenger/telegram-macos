import Foundation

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

    // MARK: - Pages

    @discardableResult
    package func writeIndex(fileName: String, title: String, accountName: String?, accountAvatarSrc: String?, accountColorIndex: Int, accountInitials: String, menu: [ExportMenuItem], chatsHeader: String?, chats: [ExportListEntry]) -> String {
        var headerOverride: String?
        if let accountName = accountName, !accountName.isEmpty {
            let avatar = ExportHTMLAssets.userpicHtml(colorIndex: accountColorIndex, initials: accountInitials, photoSrc: accountAvatarSrc, size: 44)
            headerOverride = "<div class=\"page_header chat_header\">\n<div class=\"content bubble\">\n\(avatar)<div class=\"body\">\n<div class=\"name bold\">\(esc(accountName))</div>\n<div class=\"subtitle details\">\(esc(title))</div>\n</div>\n</div>\n</div>"
        }

        write(fileName: fileName, title: title, backLink: nil, bodyClass: "list_page", body: try indexBody(menu: menu, chatsHeader: chatsHeader, chats: chats), headerOverride: headerOverride)
        return fileName
    }

    @discardableResult
    package func writePersonalInfo(fileName: String, title: String, colorIndex: Int, initials: String, photoSrcs: [String], rows: [ExportInfoRow]) -> String {
        let avatar = photoSrcs.first.map {
            "<a class=\"photo_wrap\" href=\"\(esc($0))\">\n<img class=\"userpic\" style=\"width: 96px; height: 96px\" src=\"\(esc($0))\"/>\n</a>\n"
        } ?? ExportHTMLAssets.userpicHtml(colorIndex: colorIndex, initials: initials, photoSrc: nil, size: 96)
        let photos = photoSrcs.count > 1
            ? "<div class=\"profile_photos\">\n" + photoSrcs.dropFirst().map {
                "<a class=\"photo_wrap\" href=\"\(esc($0))\">\n<img class=\"profile_photo_thumb\" src=\"\(esc($0))\"/>\n</a>\n"
            }.joined() + "</div>\n"
            : ""
        write(fileName: fileName, title: title, backLink: "export_results.html", bodyClass: nil, body: try ExportHTMLTemplate.profile.render([
            "avatar": avatar,
            "rows": rows.filter { !$0.value.isEmpty }.map {
                try ExportHTMLTemplate.profileRow.render(["label": esc($0.label), "value": escMultiline($0.value)])
            }.joined(),
            "photos": photos,
        ]))
        return fileName
    }

    @discardableResult
    package func writeListPage(fileName: String, title: String, about: String?, entries: [ExportListEntry]) -> String {
        write(fileName: fileName, title: title, backLink: "export_results.html", bodyClass: "list_page", body: try textBlock(about, className: "page_about details") + entryListHtml(entries))
        return fileName
    }

    @discardableResult
    package func writeStoriesGrid(fileName: String, title: String, about: String?, items: [ExportStoryGridItem]) -> String {
        write(fileName: fileName, title: title, backLink: "export_results.html", bodyClass: "list_page", body: try textBlock(about, className: "page_about details") + "<div class=\"stories_grid\">\n" + items.map(storyCell).joined() + "</div>\n")
        return fileName
    }

    @discardableResult
    package func writeChatsPane(fileName: String, title: String, chats: [ExportChatPaneItem]) -> String {
        write(fileName: fileName, template: .chatsPane, fields: [
            "title": esc(title),
            "sidebar": "<div class=\"dialog_list\">\n" + (try chats.enumerated().map { index, chat in
                try ExportHTMLTemplate.dialog.render([
                    "active": index == 0 ? " active" : "",
                    "href": esc(ExportHTMLAssets.localHref(chat.messagesHref)),
                    "avatar": ExportHTMLAssets.userpicHtml(colorIndex: chat.colorIndex, initials: chat.initials, photoSrc: chat.photoSrc, size: 48),
                    "name": esc(chat.title),
                    "subtitle": textBlock(chat.subtitle, className: "subname details"),
                ])
            }.joined()) + "</div>\n",
            "initialPage": esc(ExportHTMLAssets.localHref(chats.first?.messagesHref ?? "")),
        ])
        return fileName
    }

    // MARK: - Building blocks

    private func indexBody(menu: [ExportMenuItem], chatsHeader: String?, chats: [ExportListEntry]) throws -> String {
        let sections = try menu.map { item in
            try ExportHTMLTemplate.menuItem.render([
                "href": esc(item.href),
                "counter": textBlock(item.counter, className: "counter details"),
                "label": esc(item.title),
            ])
        }.joined()
        let recent = try chats.isEmpty ? "" : textBlock(chatsHeader, className: "page_about details with_divider") + entryListHtml(chats)
        return try ExportHTMLTemplate.indexBody.render(["sections": sections, "chats": recent])
    }

    private func storyCell(_ item: ExportStoryGridItem) throws -> String {
        let media = item.mediaSrc
        let thumb = item.thumbSrc ?? media
        let wrapClass = item.isVideo ? " video_file_wrap" : " photo_wrap"
        let classSuffix: String
        let body: String
        if let thumb {
            classSuffix = media == nil ? "" : wrapClass
            let playOverlay = item.isVideo ? "<div class=\"story_play\"></div>\n" : ""
            body = "<img class=\"story_thumb\" src=\"\(esc(thumb))\"/>\n" + playOverlay + textBlock(item.dateBadge, className: "story_date_badge")
        } else {
            classSuffix = " story_placeholder userpic\((item.colorIndex % 8) + 1)"
            body = textBlock(item.isVideo ? "Video" : "Photo", className: "story_type") + textBlock(item.dateBadge, className: "story_date")
        }
        let attributes = media.map {
            " href=\"\(esc($0))\"" + (item.caption.isEmpty ? "" : " data-caption=\"\(esc(item.caption))\"")
        } ?? ""
        return try ExportHTMLTemplate.storyCell.render([
            "tag": media == nil ? "div" : "a",
            "class": classSuffix,
            "attributes": attributes,
            "body": body,
        ])
    }

    private func entryListHtml(_ entries: [ExportListEntry]) throws -> String {
        let rows = try entries.map { entry in
            let details = textBlock(entry.subtitle, className: "subname details") + entry.info.map {
                textBlock($0, className: "info details")
            }.joined()
            return try ExportHTMLTemplate.entry.render([
                "tag": entry.href == nil ? "div" : "a",
                "linkClass": entry.href == nil ? "" : " block_link",
                "href": entry.href.map { " href=\"\(esc(ExportHTMLAssets.localHref($0)))\"" } ?? "",
                "avatar": ExportHTMLAssets.userpicHtml(colorIndex: entry.colorIndex, initials: entry.initials, photoSrc: entry.photoSrc, size: 48),
                "name": esc(entry.title),
                "details": details,
            ])
        }.joined()
        return "<div class=\"entry_list\">\n" + rows + "</div>\n"
    }

    private func textBlock(_ value: String?, className: String) -> String {
        guard let value, !value.isEmpty else { return "" }
        return "<div class=\"\(className)\">\(esc(value))</div>\n"
    }

    private func write(fileName: String, title: String, backLink: String?, bodyClass: String?, body: @autoclosure () throws -> String, headerOverride: String? = nil) {
        let headerBlock: String
        if let headerOverride = headerOverride {
            headerBlock = headerOverride
        } else {
            let headerContent: String
            if let backLink = backLink {
                headerContent = "<a class=\"content\" href=\"\(esc(backLink))\">\n<div class=\"text bold\">\(esc(title))</div>\n</a>"
            } else {
                headerContent = "<div class=\"content\">\n<div class=\"text bold\">\(esc(title))</div>\n</div>"
            }
            headerBlock = "<div class=\"page_header\">\n\(headerContent)\n</div>"
        }
        let bodyClassAttr = bodyClass.map { " \($0)" } ?? ""
        write(fileName: fileName, template: .overview, fields: [
            "title": esc(title),
            "header": headerBlock,
            "bodyClass": bodyClassAttr,
            "body": try body(),
        ])
    }

    private func write(fileName: String, template: ExportHTMLTemplate, fields: @autoclosure () throws -> [String: String]) {
        do {
            try Data(template.render(fields()).utf8).write(to: baseURL.appendingPathComponent(fileName))
        } catch { writeError = writeError ?? error }
    }

    // MARK: - Escaping

    private func esc(_ string: String) -> String {
        return ExportHTMLAssets.escapePlain(string, convertNewlines: false)
    }

    private func escMultiline(_ string: String) -> String {
        return esc(string).replacingOccurrences(of: "\n", with: "<br>")
    }
}
