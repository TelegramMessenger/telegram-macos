import Foundation

struct ExportInfoRow {
    public let label: String
    let value: String
    init(label: String, value: String) {
        self.label = label
        self.value = value
    }
}

struct ExportListEntry {
    let colorIndex: Int
    let initials: String
    public let title: String
    let subtitle: String?
    public let info: [String]
    let href: String?
    let photoSrc: String?
    init(colorIndex: Int, initials: String, title: String, subtitle: String?, info: [String] = [], href: String? = nil, photoSrc: String? = nil) {
        self.colorIndex = colorIndex
        self.initials = initials
        self.title = title
        self.subtitle = subtitle
        self.info = info
        self.href = href
        self.photoSrc = photoSrc
    }
}

struct ExportMenuItem {
    public let title: String
    let counter: String?
    let href: String
    init(title: String, counter: String?, href: String) {
        self.title = title
        self.counter = counter
        self.href = href
    }
}

struct ExportStoryGridItem {
    let mediaSrc: String?
    let thumbSrc: String?
    let isVideo: Bool
    let caption: String
    let dateBadge: String
    let colorIndex: Int
    init(mediaSrc: String?, thumbSrc: String?, isVideo: Bool, caption: String, dateBadge: String, colorIndex: Int) {
        self.mediaSrc = mediaSrc
        self.thumbSrc = thumbSrc
        self.isVideo = isVideo
        self.caption = caption
        self.dateBadge = dateBadge
        self.colorIndex = colorIndex
    }
}

struct ExportChatPaneItem {
    let colorIndex: Int
    let initials: String
    public let title: String
    let subtitle: String?
    let messagesHref: String
    let photoSrc: String?
    init(colorIndex: Int, initials: String, title: String, subtitle: String?, messagesHref: String, photoSrc: String?) {
        self.colorIndex = colorIndex
        self.initials = initials
        self.title = title
        self.subtitle = subtitle
        self.messagesHref = messagesHref
        self.photoSrc = photoSrc
    }
}

final class ExportOverviewWriter {
    let baseURL: URL
    private let themeColors: ExportThemeColors?

    init(baseURL: URL, themeColors: ExportThemeColors? = nil) {
        self.baseURL = baseURL
        self.themeColors = themeColors
    }

    func writeAssets() throws {
        try ExportHTMLAssets.write(to: baseURL, colors: themeColors)
    }

    // MARK: - Pages

    @discardableResult
    func writeIndex(fileName: String, title: String, accountName: String?, accountAvatarSrc: String?, accountColorIndex: Int, accountInitials: String, menu: [ExportMenuItem], chatsHeader: String?, chats: [ExportListEntry]) -> String {
        guard let body = try? indexBody(menu: menu, chatsHeader: chatsHeader, chats: chats) else { return fileName }
        var headerOverride: String?
        if let accountName = accountName, !accountName.isEmpty {
            let avatar = ChatExportHtmlWriter.userpicHtml(colorIndex: accountColorIndex, initials: accountInitials, photoSrc: accountAvatarSrc, size: 44)
            headerOverride = "<div class=\"page_header chat_header\">\n<div class=\"content bubble\">\n\(avatar)<div class=\"body\">\n<div class=\"name bold\">\(esc(accountName))</div>\n<div class=\"subtitle details\">\(esc(title))</div>\n</div>\n</div>\n</div>"
        }

        write(fileName: fileName, title: title, backLink: nil, bodyClass: "list_page", body: body, headerOverride: headerOverride)
        return fileName
    }

    @discardableResult
    func writePersonalInfo(fileName: String, title: String, colorIndex: Int, initials: String, photoSrcs: [String], rows: [ExportInfoRow]) -> String {
        let avatar = photoSrcs.first.map {
            "<a class=\"photo_wrap\" href=\"\(esc($0))\">\n<img class=\"userpic\" style=\"width: 96px; height: 96px\" src=\"\(esc($0))\"/>\n</a>\n"
        } ?? ChatExportHtmlWriter.userpicHtml(colorIndex: colorIndex, initials: initials, photoSrc: nil, size: 96)
        let photos = photoSrcs.count > 1
            ? "<div class=\"profile_photos\">\n" + photoSrcs.dropFirst().map {
                "<a class=\"photo_wrap\" href=\"\(esc($0))\">\n<img class=\"profile_photo_thumb\" src=\"\(esc($0))\"/>\n</a>\n"
            }.joined() + "</div>\n"
            : ""
        guard let renderedRows = try? rows.filter({ !$0.value.isEmpty }).map({
            try ExportHTMLTemplate.profileRow.render(["label": esc($0.label), "value": escMultiline($0.value)])
        }).joined(), let body = try? ExportHTMLTemplate.profile.render([
            "avatar": avatar,
            "rows": renderedRows,
            "photos": photos,
        ]) else { return fileName }

        write(fileName: fileName, title: title, backLink: "export_results.html", bodyClass: nil, body: body)
        return fileName
    }

    @discardableResult
    func writeListPage(fileName: String, title: String, about: String?, entries: [ExportListEntry]) -> String {
        guard let content = try? entryListHtml(entries) else { return fileName }
        let body = textBlock(about, className: "page_about details") + content
        write(fileName: fileName, title: title, backLink: "export_results.html", bodyClass: "list_page", body: body)
        return fileName
    }

    @discardableResult
    func writeStoriesGrid(fileName: String, title: String, about: String?, items: [ExportStoryGridItem]) -> String {
        guard let cells = try? items.map(storyCell).joined() else { return fileName }
        let body = textBlock(about, className: "page_about details") + "<div class=\"stories_grid\">\n" + cells + "</div>\n"
        write(fileName: fileName, title: title, backLink: "export_results.html", bodyClass: "list_page", body: body)
        return fileName
    }

    @discardableResult
    func writeChatsPane(fileName: String, title: String, chats: [ExportChatPaneItem]) -> String {
        guard let dialogs = try? chats.enumerated().map({ index, chat in
            try ExportHTMLTemplate.dialog.render([
                "active": index == 0 ? " active" : "",
                "href": esc(chat.messagesHref),
                "avatar": ChatExportHtmlWriter.userpicHtml(colorIndex: chat.colorIndex, initials: chat.initials, photoSrc: chat.photoSrc, size: 48),
                "name": esc(chat.title),
                "subtitle": textBlock(chat.subtitle, className: "subname details"),
            ])
        }).joined() else { return fileName }
        write(fileName: fileName, template: .chatsPane, fields: [
            "title": esc(title),
            "sidebar": "<div class=\"dialog_list\">\n" + dialogs + "</div>\n",
            "initialPage": esc(chats.first?.messagesHref ?? ""),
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
                "href": entry.href.map { " href=\"\(esc($0))\"" } ?? "",
                "avatar": ChatExportHtmlWriter.userpicHtml(colorIndex: entry.colorIndex, initials: entry.initials, photoSrc: entry.photoSrc, size: 48),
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

    private func write(fileName: String, title: String, backLink: String?, bodyClass: String?, body: String, headerOverride: String? = nil) {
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
            "body": body,
        ])
    }

    private func write(fileName: String, template: ExportHTMLTemplate, fields: [String: String]) {
        guard let html = try? template.render(fields) else { return }
        try? Data(html.utf8).write(to: baseURL.appendingPathComponent(fileName))
    }

    // MARK: - Escaping

    private func esc(_ string: String) -> String {
        return ChatExportHtmlWriter.escapePlain(string, convertNewlines: false)
    }

    private func escMultiline(_ string: String) -> String {
        return esc(string).replacingOccurrences(of: "\n", with: "<br>")
    }
}
