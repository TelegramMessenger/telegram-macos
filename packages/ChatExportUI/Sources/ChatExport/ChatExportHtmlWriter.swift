import Foundation
import PlatformServices
import Postbox
import TelegramCore

public enum ExportMediaRender {
    case photo(src: String?, width: Int?, height: Int?)
    case video(thumb: String?, src: String?, duration: String?, width: Int?, height: Int?)
    case gif(thumb: String?, src: String?)
    case roundVideo(thumb: String?, src: String?, duration: String?)
    case sticker(src: String?, thumb: String?, width: Int?, height: Int?, emoji: String?)
    case voice(src: String?, status: String)
    case audio(src: String?, title: String, status: String)
    case file(src: String?, thumb: String?, title: String, status: String)
    case contact(firstName: String, lastName: String, phone: String)
    case location(latitude: Double, longitude: Double, title: String, address: String?)
    case poll(question: String, options: [String], total: String, closed: Bool, anonymous: Bool, results: ExportPollResults? = nil)
    case checklist(title: String, items: [(text: String, completed: Bool)])
    case webpage(siteName: String?, title: String?, text: String?, url: String?, photo: String?, accent: String?)
    case unsupported(title: String, status: String?)
    indirect case unavailable(ExportMediaRender)

    static func poll(_ poll: TelegramMediaPoll) -> ExportMediaRender {
        let results = ExportPollResults(poll)
        return .poll(question: poll.text, options: poll.options.map { $0.text }, total: results.total?.text ?? "", closed: poll.isClosed, anonymous: poll.publicity == .anonymous, results: results)
    }

    static func checklist(_ todo: TelegramMediaTodo) -> ExportMediaRender {
        let completed = Set(todo.completions.map { $0.id })
        return .checklist(title: todo.text, items: todo.items.map { ($0.text, completed.contains($0.id)) })
    }
}

public struct ExportPollResults {
    struct Votes {
        let count: Int32

        var text: String {
            return count > 1 ? "\(count) votes" : count == 1 ? "1 vote" : "No votes"
        }
    }

    let total: Votes?
    let answers: [(votes: Votes, isChosen: Bool)]

    init(_ poll: TelegramMediaPoll) {
        total = poll.results.totalVoters.map { Votes(count: $0) }
        guard let voters = poll.results.voters, voters.contains(where: { $0.count != nil }) else {
            answers = []
            return
        }
        answers = poll.options.map { option in
            let voter = voters.first { $0.opaqueIdentifier == option.opaqueIdentifier }
            return (Votes(count: voter?.count ?? 0), voter?.selected == true)
        }
    }

    func details(_ index: Int) -> String {
        guard answers.indices.contains(index), answers[index].votes.count > 0 else {
            return ""
        }
        return answers[index].votes.text + (answers[index].isChosen ? ", chosen vote" : "")
    }
}

struct ExportMessageModel {
    public var id: Int32
    var timestamp: Int32
    var authorId: PeerId?
    var authorName: String
    var colorIndex: Int
    var initials: String
    var textHtml: String
    var forwardedFrom: String?
    var replyToId: Int32?
    var replyToPeerId: PeerId?
    var viaBot: String?
    var editedSuffix: String?
    var media: [ExportMediaRender]
    var reactions: [(emoji: String, count: Int32)]
    public var signature: String?
    var avatarSrc: String?

    init(id: Int32, timestamp: Int32, authorId: PeerId?, authorName: String, colorIndex: Int, initials: String, textHtml: String, forwardedFrom: String?, replyToId: Int32?, replyToPeerId: PeerId? = nil, viaBot: String?, editedSuffix: String?, media: [ExportMediaRender], reactions: [(emoji: String, count: Int32)], signature: String?, avatarSrc: String? = nil) {
        self.id = id
        self.timestamp = timestamp
        self.authorId = authorId
        self.authorName = authorName
        self.colorIndex = colorIndex
        self.initials = initials
        self.textHtml = textHtml
        self.forwardedFrom = forwardedFrom
        self.replyToId = replyToId
        self.replyToPeerId = replyToPeerId
        self.viaBot = viaBot
        self.editedSuffix = editedSuffix
        self.media = media
        self.reactions = reactions
        self.signature = signature
        self.avatarSrc = avatarSrc
    }
}

final class ChatExportHtmlWriter {
    let baseURL: URL
    private let chatName: String
    private let headerAvatarSrc: String?
    private let headerColorIndex: Int
    private let headerInitials: String
    private let headerSubtitle: String?
    private let messagesPerPage: Int
    private let themeColors: ExportThemeColors?

    private var currentPageIndex: Int = 0
    private var messagesInCurrentPage: Int = 0
    private var pageIndexByMessageId: [Int32: Int] = [:]
    var handle: FileHandle?

    private var lastAuthorId: PeerId?
    private var lastViaBot: String?
    private var lastTimestamp: Int32 = 0
    private var lastDayKey: String = ""

    private let dayFormatter: DateFormatter
    private let dividerFormatter: DateFormatter
    private let timeFormatter: DateFormatter
    private let fullDateFormatter: DateFormatter

    init(baseURL: URL, chatName: String, avatarSrc: String? = nil, colorIndex: Int = 0, initials: String = "", subtitle: String? = nil, messagesPerPage: Int = 5000, themeColors: ExportThemeColors? = nil, locale: Locale = SystemLanguage.formats) {
        self.baseURL = baseURL
        self.chatName = chatName
        self.headerAvatarSrc = avatarSrc
        self.headerColorIndex = colorIndex
        self.headerInitials = initials
        self.headerSubtitle = subtitle
        self.messagesPerPage = max(1, messagesPerPage)
        self.themeColors = themeColors

        let day = DateFormatter()
        day.dateFormat = "yyyy-MM-dd"
        self.dayFormatter = day

        let divider = DateFormatter()
        divider.locale = locale
        divider.dateFormat = "d MMMM yyyy"
        self.dividerFormatter = divider

        let time = DateFormatter()
        time.locale = locale
        time.dateFormat = "HH:mm"
        self.timeFormatter = time

        let full = DateFormatter()
        full.locale = locale
        full.dateFormat = "d MMMM yyyy, HH:mm:ss"
        self.fullDateFormatter = full
    }

    // MARK: - Lifecycle

    func begin() throws {
        try ExportHTMLAssets.write(to: baseURL, colors: themeColors)
        try openPage(0)
    }

    private func pageFileName(_ index: Int) -> String {
        return index == 0 ? "messages.html" : "messages\(index + 1).html"
    }

    private func headerAvatarHtml() -> String {
        return ExportHTMLAssets.userpicHtml(colorIndex: headerColorIndex, initials: headerInitials, photoSrc: headerAvatarSrc, size: 44)
    }

    private func headerSubtitleHtml() -> String {
        guard let subtitle = headerSubtitle, !subtitle.isEmpty else {
            return ""
        }
        return "<div class=\"subtitle details\">\(esc(subtitle))</div>\n"
    }

    private func openPage(_ index: Int) throws {
        let url = baseURL.appendingPathComponent(pageFileName(index))
        guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        handle = try FileHandle.openForWriting(to: url)
        let header = try ExportHTMLTemplate.chatHeader.render([
            "title": esc(chatName),
            "avatar": headerAvatarHtml(),
            "subtitle": headerSubtitleHtml(),
        ])
        try write(header)
        lastAuthorId = nil
        lastDayKey = ""
    }

    private func closePage(hasNext: Bool) throws {
        defer {
            handle?.closeFile()
            handle = nil
        }
        var links: [String] = []
        if currentPageIndex > 0 {
            links.append("<a href=\"\(pageFileName(currentPageIndex - 1))\">Previous messages</a>")
        }
        if hasNext {
            links.append("<a href=\"\(pageFileName(currentPageIndex + 1))\">Next messages</a>")
        }
        let pagination = try links.isEmpty ? "" : ExportHTMLTemplate.pagination.render(["links": links.joined(separator: " &nbsp; ")])
        let footer = try ExportHTMLTemplate.chatFooter.render(["pagination": pagination])
        try write(footer)
    }

    func finish() throws -> URL {
        try closePage(hasNext: false)
        return baseURL.appendingPathComponent(pageFileName(0))
    }

    // MARK: - Appending

    private func rolloverIfNeeded() throws {
        if messagesInCurrentPage >= messagesPerPage {
            try closePage(hasNext: true)
            currentPageIndex += 1
            messagesInCurrentPage = 0
            try openPage(currentPageIndex)
        }
    }

    private func insertDateDividerIfNeeded(_ timestamp: Int32) throws {
        let date = Date(timeIntervalSince1970: TimeInterval(timestamp))
        let key = dayFormatter.string(from: date)
        if key != lastDayKey {
            lastDayKey = key
            let text = dividerFormatter.string(from: date)
            try writeServiceBlock(id: nil, html: esc(text))
            lastAuthorId = nil
        }
    }

    func appendService(id: Int32?, html: String, timestamp: Int32) throws {
        try rolloverIfNeeded()
        try insertDateDividerIfNeeded(timestamp)
        try writeServiceBlock(id: id, html: html)
        if let id = id {
            pageIndexByMessageId[id] = currentPageIndex
        }
        lastAuthorId = nil
        lastTimestamp = timestamp
        messagesInCurrentPage += 1
    }

    private func writeServiceBlock(id: Int32?, html: String) throws {
        let idAttr = id.flatMap { " id=\"message\($0)\"" } ?? ""
        try write(ExportHTMLTemplate.service.render(["idAttribute": idAttr, "html": html]))
    }

    func appendMessage(_ message: ExportMessageModel) throws {
        try rolloverIfNeeded()
        try insertDateDividerIfNeeded(message.timestamp)
        pageIndexByMessageId[message.id] = currentPageIndex

        let joined = message.authorId != nil
            && message.authorId == lastAuthorId
            && message.viaBot == lastViaBot
            && (message.timestamp - lastTimestamp) < 15 * 60

        var avatarHtml = ""
        if !joined {
            if let avatar = message.avatarSrc, !avatar.isEmpty {
                avatarHtml = try ExportHTMLTemplate.messagePhoto.render(["photo": esc(avatar)])
            } else {
                avatarHtml = try ExportHTMLTemplate.messageInitials.render([
                    "bucket": String(message.colorIndex + 1),
                    "initials": esc(message.initials),
                ])
            }
        }

        let dateTitle = esc(fullDateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(message.timestamp))))
        let timeText = esc(timeFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(message.timestamp))))
        var dateInner = timeText
        if let edited = message.editedSuffix {
            dateInner = esc(edited) + " " + timeText
        }
        var html = ""

        if !joined {
            var fromName = esc(message.authorName)
            if let via = message.viaBot {
                fromName += " <span class=\"details\">via @\(esc(via))</span>"
            }
            html += "<div class=\"from_name\">\n\(fromName)\n</div>\n"
        }

        if let forwarded = message.forwardedFrom {
            html += "<div class=\"forwarded_from details\">Forwarded from \(esc(forwarded))</div>\n"
        }

        if message.replyToPeerId != nil {
            html += "<div class=\"reply_to details\">In reply to a message in another chat</div>\n"
        } else if let replyId = message.replyToId {
            html += "<div class=\"reply_to details\">In reply to <a \(replyLinkAttributes(replyId))>this message</a></div>\n"
        }

        for media in message.media {
            html += try renderMedia(media)
        }

        if !message.textHtml.isEmpty {
            html += "<div class=\"text\">\n\(message.textHtml)\n</div>\n"
        }

        if let signature = message.signature, !signature.isEmpty {
            html += "<div class=\"signature details\">\(esc(signature))</div>\n"
        }

        if !message.reactions.isEmpty {
            html += "<div class=\"reactions\">\n"
            for reaction in message.reactions {
                html += "<span class=\"reaction\"><span class=\"emoji\">\(esc(reaction.emoji))</span><span class=\"count\">\(reaction.count)</span></span>\n"
            }
            html += "</div>\n"
        }

        try write(ExportHTMLTemplate.message.render([
            "joined": joined ? " joined" : "",
            "id": String(message.id),
            "avatar": avatarHtml,
            "dateTitle": dateTitle,
            "date": dateInner,
            "body": html,
        ]))

        lastAuthorId = message.authorId
        lastViaBot = message.viaBot
        lastTimestamp = message.timestamp
        messagesInCurrentPage += 1
    }

    private func replyLinkAttributes(_ replyId: Int32) -> String {
        if let page = pageIndexByMessageId[replyId], page != currentPageIndex {
            return "href=\"\(pageFileName(page))#go_to_message\(replyId)\""
        }
        return "href=\"#go_to_message\(replyId)\" onclick=\"return GoToMessage(\(replyId))\""
    }

    // MARK: - Media rendering

    private func mediaBlock(type: String, href: String?, thumb: String?, title: String, description: String?, status: String?) throws -> String {
        try ExportHTMLTemplate.media.render([
            "tag": href == nil ? "div" : "a",
            "linkClass": href == nil ? "" : " block_link",
            "type": type,
            "hrefAttribute": href.map { " href=\"\(esc(ExportHTMLAssets.localHref($0)))\"" } ?? "",
            "image": thumb.map { "<img class=\"thumb pull_left\" src=\"\(esc($0))\">\n" } ?? "<div class=\"fill pull_left\"></div>\n",
            "title": esc(title),
            "description": optionalMediaText(description, className: "description"),
            "status": optionalMediaText(status, className: "status details"),
        ])
    }

    private static let notIncluded = "Not included, change data exporting settings to download."

    func renderMedia(_ media: ExportMediaRender, unavailable: String? = nil) throws -> String {
        let missing = unavailable ?? Self.notIncluded
        switch media {
        case let .unavailable(media):
            return try renderMedia(media, unavailable: "Unavailable, please try again later.")
        case let .photo(src, width, height):
            if let src = src {
                let style = sizeStyle(width, height)
                return try imageAttachment(kind: "photo", href: src, source: src, size: style)
            }
            return try mediaBlock(type: "photo", href: nil, thumb: nil, title: "Photo", description: nil, status: missing)
        case let .video(thumb, nil, duration, _, _):
            return try mediaBlock(type: "video", href: nil, thumb: thumb, title: "Video", description: duration, status: missing)
        case let .video(thumb, src?, duration, width, height):
            if let thumb = thumb {
                let style = sizeStyle(width, height)
                return try videoAttachment(href: src, thumb: thumb, size: style, duration: duration)
            }
            return try mediaBlock(type: "video", href: src, thumb: nil, title: "Video", description: nil, status: duration)
        case let .gif(thumb, nil):
            return try mediaBlock(type: "video", href: nil, thumb: thumb, title: "GIF", description: nil, status: missing)
        case let .gif(thumb, src?):
            if let thumb = thumb {
                return try videoAttachment(href: src, thumb: thumb, size: "", gif: true)
            }
            return try mediaBlock(type: "video", href: src, thumb: nil, title: "GIF", description: nil, status: nil)
        case let .roundVideo(thumb, nil, duration):
            return try mediaBlock(type: "video", href: nil, thumb: thumb, title: "Video message", description: duration, status: missing)
        case let .roundVideo(thumb, src?, duration):
            if let thumb = thumb {
                return try videoAttachment(href: src, thumb: thumb, size: " style=\"border-radius: 50%\"", duration: duration, round: true)
            }
            return try mediaBlock(type: "video", href: src, thumb: nil, title: "Video message", description: nil, status: duration)
        case let .sticker(src, thumb, width, height, emoji):
            if let src = src {
                let animated = src.hasSuffix(".tgs") || src.hasSuffix(".webm")
                if let source = animated ? thumb : src {
                    let style = sizeStyle(width ?? 128, height ?? 128)
                    let wrap = src.hasSuffix(".tgs") ? "sticker_file_wrap" : "sticker_wrap"
                    return try imageAttachment(kind: "sticker", wrap: wrap, href: src, source: source, size: style)
                }
            }
            return try mediaBlock(type: "photo", href: src, thumb: src == nil ? thumb : nil, title: "Sticker\(emoji.map { " \($0)" } ?? "")", description: nil, status: src == nil ? unavailable : nil)
        case let .voice(src, status):
            return try mediaBlock(type: "voice_message", href: src, thumb: nil, title: "Voice message", description: nil, status: src == nil ? unavailable ?? status : status)
        case let .audio(src, title, status):
            return try mediaBlock(type: "audio_file", href: src, thumb: nil, title: title, description: nil, status: src == nil ? unavailable ?? status : status)
        case let .file(src, thumb, title, status):
            return try mediaBlock(type: "file", href: src, thumb: thumb, title: title, description: nil, status: src == nil ? unavailable ?? status : status)
        case let .contact(firstName, lastName, phone):
            let name = [firstName, lastName].filter { !$0.isEmpty }.joined(separator: " ")
            return try mediaBlock(type: "contact", href: nil, thumb: nil, title: name.isEmpty ? phone : name, description: nil, status: phone)
        case let .location(latitude, longitude, title, address):
            let coords = String(format: "%.6f, %.6f", latitude, longitude)
            let href = "https://maps.google.com/?q=\(latitude),\(longitude)"
            let status = address.map { "\($0)\n\(coords)" } ?? coords
            return try mediaBlock(type: "location", href: href, thumb: nil, title: title, description: nil, status: status)
        case let .poll(question, options, total, closed, anonymous, results):
            var details = anonymous ? "Anonymous poll" : "Poll"
            if closed {
                details += ", Final results"
            }
            return try ExportHTMLTemplate.poll.render([
                "question": esc(question),
                "details": esc(details),
                "answers": options.enumerated().map { index, option in
                    let votes = results?.details(index) ?? ""
                    return "<div class=\"answer\">- \(esc(option))\(votes.isEmpty ? "" : " <span class=\"details\">\(votes)</span>")</div>\n"
                }.joined(),
                "total": esc(total),
            ])
        case let .checklist(title, items):
            return try ExportHTMLTemplate.poll.render([
                "question": esc(title),
                "details": "Checklist",
                "answers": items.map { "<div class=\"answer\">\(Self.richListPrefix($0.completed))\(esc($0.text))</div>\n" }.joined(),
                "total": "",
            ])
        case let .webpage(siteName, title, text, url, photo, accent):
            let accentStyle = (accent.flatMap { $0.isEmpty ? nil : $0 }).map { " style=\"border-left-color: \(esc($0))\"" } ?? ""
            var body = ""
            if let photo = photo, !photo.isEmpty {
                body += "<img class=\"webpage_photo pull_right\" src=\"\(esc(photo))\"/>\n"
            }
            if let siteName = siteName, !siteName.isEmpty {
                let siteStyle = (accent.flatMap { $0.isEmpty ? nil : $0 }).map { " style=\"color: \(esc($0))\"" } ?? ""
                body += "<div class=\"webpage_site\"\(siteStyle)>\(esc(siteName))</div>\n"
            }
            if let title = title, !title.isEmpty {
                body += "<div class=\"webpage_title bold\">\(esc(title))</div>\n"
            }
            if let text = text, !text.isEmpty {
                body += "<div class=\"webpage_description\">\(esc(text))</div>\n"
            }
            let href = url.flatMap { $0.isEmpty ? nil : ChatExportHtmlWriter.safeHref($0) }
            let hrefAttribute = href.map { " href=\"\(esc($0))\"" } ?? ""
            return try ExportHTMLTemplate.webpage.render([
                "tag": href == nil ? "div" : "a",
                "attributes": hrefAttribute + accentStyle,
                "body": body,
            ])
        case let .unsupported(title, status):
            return try mediaBlock(type: "file", href: nil, thumb: nil, title: title, description: nil, status: status)
        }
    }

    private func imageAttachment(kind: String, wrap: String? = nil, href: String, source: String, size: String) throws -> String {
        try ExportHTMLTemplate.imageAttachment.render([
            "wrap": wrap ?? "\(kind)_wrap",
            "kind": kind,
            "href": esc(ExportHTMLAssets.localHref(href)),
            "source": esc(ExportHTMLAssets.localHref(source)),
            "size": size,
        ])
    }

    private func videoAttachment(href: String, thumb: String, size: String, duration: String? = nil, gif: Bool = false, round: Bool = false) throws -> String {
        try ExportHTMLTemplate.videoAttachment.render([
            "linkClass": gif ? "animated_wrap" : "video_file_wrap",
            "round": round ? " round" : "",
            "href": esc(ExportHTMLAssets.localHref(href)),
            "imageClass": gif ? "animated" : "video_file",
            "thumbnail": esc(ExportHTMLAssets.localHref(thumb)),
            "size": size,
            "play": gif ? "<div class=\"gif_play\">GIF</div>" : "<div class=\"video_play\"></div>",
            "duration": duration.map { "<div class=\"video_duration details\">\(esc($0))</div>" } ?? "",
        ])
    }

    private func optionalMediaText(_ value: String?, className: String) -> String {
        guard let value, !value.isEmpty else { return "" }
        return "<div class=\"\(className)\">\(esc(value))</div>\n"
    }

    private func sizeStyle(_ width: Int?, _ height: Int?) -> String {
        guard let width = width, let height = height, width > 0, height > 0 else {
            return ""
        }
        let maxSide: Double = 320
        let w = Double(width)
        let h = Double(height)
        let scale = min(1.0, min(maxSide / w, maxSide / h))
        return " style=\"width: \(Int(w * scale))px; height: \(Int(h * scale))px\""
    }

    // MARK: - Text

    static func checklistJSON(title: String, items: [(text: String, completed: Bool)]) -> [String: Any] {
        return ["todo_list": ["title": title, "answers": items.map { ["text": $0.text, "completed": $0.completed] as [String: Any] }] as [String: Any]]
    }

    static func unsupportedJSON(title: String, status: String?) -> [String: Any] {
        var object: [String: Any] = ["media_type": "unsupported", "title": title]
        if let status { object["status"] = status }
        return object
    }

    static func textEntitiesJSON(text: String, entities: [MessageTextEntity]) -> [[String: Any]] {
        var runs: [[String: Any]] = []
        for (piece, active) in entitySegments(text: text, entities: entities) {
            let link = active.last(where: { if case .TextUrl = $0.type { return true }; if case .TextMention = $0.type { return true }; return false })
            guard let entity = link ?? active.last else {
                runs.append(["type": "plain", "text": piece])
                continue
            }
            var object: [String: Any] = ["text": piece]
            switch entity.type {
            case .Bold:
                object["type"] = "bold"
            case .Italic:
                object["type"] = "italic"
            case .Underline:
                object["type"] = "underline"
            case .Strikethrough:
                object["type"] = "strikethrough"
            case .Spoiler:
                object["type"] = "spoiler"
            case .BlockQuote:
                object["type"] = "blockquote"
            case .Code:
                object["type"] = "code"
            case let .Pre(language):
                object["type"] = "pre"
                if let language = language, !language.isEmpty {
                    object["language"] = language
                }
            case let .TextUrl(url):
                object["type"] = "text_link"
                object["href"] = url
            case .Url:
                object["type"] = "link"
            case .Email:
                object["type"] = "email"
            case .PhoneNumber:
                object["type"] = "phone"
            case .Mention:
                object["type"] = "mention"
            case let .TextMention(peerId):
                object["type"] = "mention_name"
                object["user_id"] = chatExportPeerId(peerId)
            case .Hashtag:
                object["type"] = (text as NSString).character(at: max(0, entity.range.lowerBound)) == 0x24 ? "cashtag" : "hashtag"
            case .BotCommand:
                object["type"] = "bot_command"
            case .BankCard:
                object["type"] = "bank_card"
            case let .CustomEmoji(_, fileId):
                object["type"] = "custom_emoji"
                object["document_id"] = fileId
            default:
                object["type"] = "plain"
            }
            if link != nil, case let .CustomEmoji(_, fileId)? = active.last(where: { if case .CustomEmoji = $0.type { return true }; return false })?.type {
                object["document_id"] = fileId
            }
            runs.append(object)
        }
        return runs
    }

    private static func entitySegments(text: String, entities: [MessageTextEntity]) -> [(String, [MessageTextEntity])] {
        if text.isEmpty {
            return []
        }
        let ns = text as NSString
        let length = ns.length

        var boundaries = Set<Int>([0, length])
        for entity in entities {
            let lower = max(0, min(length, entity.range.lowerBound))
            let upper = max(0, min(length, entity.range.upperBound))
            if lower < upper {
                boundaries.insert(lower)
                boundaries.insert(upper)
            }
        }
        let sorted = boundaries.sorted()

        var segments: [(String, [MessageTextEntity])] = []
        var i = 0
        while i < sorted.count - 1 {
            let start = sorted[i]
            let end = sorted[i + 1]
            i += 1
            if start >= end {
                continue
            }
            let substring = ns.substring(with: NSRange(location: start, length: end - start))
            let active = entities.filter { $0.range.lowerBound <= start && $0.range.upperBound >= end }
            segments.append((substring, active))
        }
        return segments
    }

    static func renderInstantPage(_ page: InstantPage) -> String {
        return renderInstantPage(page) { _ in "" }
    }

    static func renderInstantPage(_ page: InstantPage, media: (InstantPageBlock) throws -> String) rethrows -> String {
        return try richBlocksToHtml(page.blocks, media) + missingEnd(page)
    }

    private static func missingEnd(_ page: InstantPage) -> String {
        return page.isComplete ? "" : "<p class=\"details\">The app has only the beginning of this message.</p>\n"
    }

    private static func richCaptionToHtml(_ caption: InstantPageCaption) -> String {
        return [caption.text, caption.credit].map { richToHtml($0) }.filter { !$0.isEmpty }.map { "<p class=\"details\">\($0)</p>\n" }.joined()
    }

    private static func richLinkToHtml(_ url: String, title: String?) -> String {
        let text = richEscape(title.flatMap { $0.isEmpty ? nil : $0 } ?? url)
        return safeHref(url).map { "<a href=\"\(escapePlain($0, convertNewlines: false))\">\(text)</a>" } ?? text
    }

    private static func richBlocksToHtml(_ blocks: [InstantPageBlock], _ media: (InstantPageBlock) throws -> String) rethrows -> String {
        return try blocks.map { try richBlockToHtml($0, media) }.joined()
    }

    private static func richBlockToHtml(_ block: InstantPageBlock, _ media: (InstantPageBlock) throws -> String) rethrows -> String {
        switch block {
        case let .title(text):
            return "<h1>\(richToHtml(text))</h1>\n"
        case let .header(text):
            return "<h2>\(richToHtml(text))</h2>\n"
        case let .subtitle(text), let .subheader(text):
            return "<h3>\(richToHtml(text))</h3>\n"
        case let .kicker(text):
            return "<h4>\(richToHtml(text))</h4>\n"
        case let .heading(text, level):
            let clamped = max(1, min(6, Int(level)))
            return "<h\(clamped)>\(richToHtml(text))</h\(clamped)>\n"
        case let .paragraph(text):
            let html = richToHtml(text)
            return html.isEmpty ? "" : "<p>\(html)</p>\n"
        case let .thinking(text), let .footer(text), let .authorDate(text, _):
            let html = richToHtml(text)
            return html.isEmpty ? "" : "<p class=\"details\">\(html)</p>\n"
        case let .preformatted(text, _):
            return "<pre>\(richEscape(text.plainText))</pre>\n"
        case let .formula(latex):
            return "<pre>\(richEscape(latex))</pre>\n"
        case .divider:
            return "<hr>\n"
        case let .list(items, ordered):
            let tag = ordered ? "ol" : "ul"
            var inner = ""
            for item in items {
                let value = ordered ? item.num.flatMap { Int32($0) }.map { " value=\"\($0)\"" } ?? "" : ""
                switch item {
                case .unknown:
                    break
                case let .text(text, _, checked):
                    inner += "<li\(value)>\(richListPrefix(checked))\(richToHtml(text))</li>\n"
                case let .blocks(blocks, _, checked):
                    inner += "<li\(value)>\(richListPrefix(checked))\(try richBlocksToHtml(blocks, media))</li>\n"
                }
            }
            return "<\(tag)>\n\(inner)</\(tag)>\n"
        case let .blockQuote(blocks, caption, _):
            var inner = try richBlocksToHtml(blocks, media)
            let cap = richToHtml(caption)
            if !cap.isEmpty {
                inner += "<p class=\"details\">\(cap)</p>\n"
            }
            return "<blockquote>\n\(inner)</blockquote>\n"
        case let .pullQuote(text, caption):
            var inner = "<p>\(richToHtml(text))</p>\n"
            let cap = richToHtml(caption)
            if !cap.isEmpty {
                inner += "<p class=\"details\">\(cap)</p>\n"
            }
            return "<blockquote>\n\(inner)</blockquote>\n"
        case let .table(title, rows, _, _, _):
            var html = ""
            let heading = richToHtml(title)
            if !heading.isEmpty {
                html += "<h4>\(heading)</h4>\n"
            }
            html += "<table>\n"
            for row in rows {
                html += "<tr>\n"
                for cell in row.cells {
                    let tag = cell.header ? "th" : "td"
                    var attributes = ""
                    if cell.colspan > 1 {
                        attributes += " colspan=\"\(cell.colspan)\""
                    }
                    if cell.rowspan > 1 {
                        attributes += " rowspan=\"\(cell.rowspan)\""
                    }
                    let content = cell.text.map { richToHtml($0) } ?? ""
                    html += "<\(tag)\(attributes)>\(content)</\(tag)>\n"
                }
                html += "</tr>\n"
            }
            html += "</table>\n"
            return html
        case let .details(title, blocks, expanded):
            let open = expanded ? " open" : ""
            return "<details\(open)>\n<summary>\(richToHtml(title))</summary>\n\(try richBlocksToHtml(blocks, media))</details>\n"
        case let .cover(inner):
            return try richBlockToHtml(inner, media)
        case let .image(_, caption, _, _, _), let .video(_, caption, _, _, _), let .audio(_, caption), let .document(_, caption), let .map(_, _, _, _, caption):
            let html = try media(block)
            return (html.isEmpty ? "" : "<div class=\"clearfix\">\n\(html)</div>\n") + richCaptionToHtml(caption)
        case let .collage(items, caption), let .slideshow(items, caption):
            return try richBlocksToHtml(items, media) + richCaptionToHtml(caption)
        case let .webEmbed(url, _, _, caption, _, _, _):
            return (url.map { "<p>\(richLinkToHtml($0, title: nil))</p>\n" } ?? "") + richCaptionToHtml(caption)
        case let .postEmbed(url, _, _, author, _, blocks, caption):
            return "<blockquote>\n<p>\(richLinkToHtml(url, title: author))</p>\n\(try richBlocksToHtml(blocks, media))\(richCaptionToHtml(caption))</blockquote>\n"
        case let .relatedArticles(title, articles):
            let heading = richToHtml(title)
            let links = articles.map { "<li>\(richLinkToHtml($0.url, title: $0.title))</li>\n" }.joined()
            return (heading.isEmpty ? "" : "<h4>\(heading)</h4>\n") + "<ul>\n\(links)</ul>\n"
        default:
            return ""
        }
    }

    static func mediaBlocks(_ blocks: [InstantPageBlock]) -> [InstantPageBlock] {
        return blocks.flatMap { block -> [InstantPageBlock] in
            switch block {
            case .image, .video, .audio, .document, .map:
                return [block]
            case let .cover(inner):
                return mediaBlocks([inner])
            case let .collage(items, _), let .slideshow(items, _):
                return mediaBlocks(items)
            case let .blockQuote(blocks, _, _), let .details(_, blocks, _), let .postEmbed(_, _, _, _, _, blocks, _):
                return mediaBlocks(blocks)
            case let .list(items, _):
                return items.flatMap { item -> [InstantPageBlock] in
                    if case let .blocks(blocks, _, _) = item { return mediaBlocks(blocks) }
                    return []
                }
            default:
                return []
            }
        }
    }

    static func richCaptionJSON(_ block: InstantPageBlock) -> [String: Any]? {
        switch block {
        case let .image(_, caption, _, _, _), let .video(_, caption, _, _, _), let .audio(_, caption), let .document(_, caption), let .map(_, _, _, _, caption):
            let (text, credit) = (caption.text.plainText, caption.credit.plainText)
            return text.isEmpty && credit.isEmpty ? nil : ["text": text, "credit": credit]
        default:
            return nil
        }
    }

    static func instantPageText(_ page: InstantPage) -> String {
        return richBlocksToText(page.blocks)
    }

    private static func richBlocksToText(_ blocks: [InstantPageBlock]) -> String {
        return joinLines(blocks.map { richBlockToText($0) })
    }

    private static func richCaptionToText(_ caption: InstantPageCaption) -> String {
        return joinLines([caption.text.plainText, caption.credit.plainText])
    }

    private static func joinLines(_ lines: [String]) -> String {
        return lines.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private static func richBlockToText(_ block: InstantPageBlock) -> String {
        switch block {
        case let .title(text), let .header(text), let .subtitle(text), let .subheader(text), let .kicker(text),
             let .heading(text, _), let .paragraph(text), let .thinking(text), let .footer(text),
             let .authorDate(text, _), let .preformatted(text, _):
            return text.plainText
        case let .formula(latex):
            return latex
        case let .list(items, ordered):
            return joinLines(items.enumerated().map { index, item in
                let body: String
                switch item {
                case .unknown:
                    return ""
                case let .text(text, _, _):
                    body = text.plainText
                case let .blocks(blocks, _, _):
                    body = richBlocksToText(blocks)
                }
                let number = item.num.flatMap { $0.isEmpty ? nil : $0 } ?? "\(index + 1)"
                let marker = ordered ? "\(number). " : "- "
                let checkbox = item.checked.map { $0 ? "☑ " : "☐ " } ?? ""
                return body.isEmpty ? "" : marker + checkbox + body.replacingOccurrences(of: "\n", with: "\n  ")
            })
        case let .blockQuote(blocks, caption, _):
            return joinLines([richBlocksToText(blocks), caption.plainText])
        case let .pullQuote(text, caption):
            return joinLines([text.plainText, caption.plainText])
        case let .table(title, rows, _, _, _):
            return joinLines([title.plainText] + rows.map { row in
                row.cells.map { ($0.text?.plainText ?? "").replacingOccurrences(of: "\n", with: " ") }.joined(separator: "\t")
            })
        case let .details(title, blocks, _):
            return joinLines([title.plainText, richBlocksToText(blocks)])
        case let .cover(inner):
            return richBlockToText(inner)
        case let .image(_, caption, _, _, _), let .video(_, caption, _, _, _), let .audio(_, caption), let .document(_, caption), let .map(_, _, _, _, caption):
            return richCaptionToText(caption)
        case let .collage(items, caption), let .slideshow(items, caption):
            return joinLines([richBlocksToText(items), richCaptionToText(caption)])
        case let .webEmbed(url, _, _, caption, _, _, _):
            return joinLines([url ?? "", richCaptionToText(caption)])
        case let .postEmbed(url, _, _, author, _, blocks, caption):
            return joinLines([author, url, richBlocksToText(blocks), richCaptionToText(caption)])
        case let .relatedArticles(title, articles):
            return joinLines([title.plainText] + articles.flatMap { [$0.title ?? "", $0.url] })
        default:
            return ""
        }
    }

    private static func richListPrefix(_ checked: Bool?) -> String {
        guard let checked = checked else {
            return ""
        }
        return checked ? "&#9745; " : "&#9744; "
    }

    private static func richToHtml(_ text: RichText) -> String {
        switch text {
        case .empty:
            return ""
        case let .plain(string):
            return richEscape(string).replacingOccurrences(of: "\n", with: "<br>")
        case let .bold(inner):
            return "<strong>\(richToHtml(inner))</strong>"
        case let .italic(inner):
            return "<em>\(richToHtml(inner))</em>"
        case let .underline(inner):
            return "<u>\(richToHtml(inner))</u>"
        case let .strikethrough(inner):
            return "<s>\(richToHtml(inner))</s>"
        case let .fixed(inner):
            return "<code>\(richToHtml(inner))</code>"
        case let .url(inner, url, _):
            guard let href = safeHref(url) else {
                return richToHtml(inner)
            }
            return "<a href=\"\(escapePlain(href, convertNewlines: false))\">\(richToHtml(inner))</a>"
        case let .email(inner, email):
            return "<a href=\"mailto:\(escapePlain(email, convertNewlines: false))\">\(richToHtml(inner))</a>"
        case let .phone(inner, phone):
            return "<a href=\"tel:\(escapePlain(phone, convertNewlines: false))\">\(richToHtml(inner))</a>"
        case let .concat(parts):
            return parts.map { richToHtml($0) }.joined()
        case let .subscript(inner):
            return "<sub>\(richToHtml(inner))</sub>"
        case let .superscript(inner):
            return "<sup>\(richToHtml(inner))</sup>"
        case let .marked(inner):
            return "<mark>\(richToHtml(inner))</mark>"
        case let .formula(latex):
            return "<code>\(richEscape(latex))</code>"
        case let .textCustomEmoji(_, alt):
            return richEscape(alt)
        case let .textAutoUrl(inner):
            guard let href = safeHref(normalizeUrl(inner.plainText)) else {
                return richToHtml(inner)
            }
            return "<a href=\"\(escapePlain(href, convertNewlines: false))\">\(richToHtml(inner))</a>"
        case let .textAutoEmail(inner):
            return "<a href=\"mailto:\(escapePlain(inner.plainText, convertNewlines: false))\">\(richToHtml(inner))</a>"
        case let .textAutoPhone(inner):
            return "<a href=\"tel:\(escapePlain(inner.plainText, convertNewlines: false))\">\(richToHtml(inner))</a>"
        case let .textSpoiler(inner):
            return "<span class=\"spoiler hidden\" onclick=\"ShowSpoiler(this)\"><span>\(richToHtml(inner))</span></span>"
        case let .anchor(inner, _),
             let .textBankCard(inner),
             let .textTonAddress(inner),
             let .textBotCommand(inner),
             let .textCashtag(inner),
             let .textHashtag(inner),
             let .textMention(inner),
             let .textMentionName(inner, _),
             let .textDate(inner, _, _):
            return richToHtml(inner)
        case let .textButton(button):
            return richToHtml(button.text)
        default:
            return ""
        }
    }

    private static func richEscape(_ string: String) -> String {
        return ExportHTMLAssets.escape(string, ["&": "&amp;", "<": "&lt;", ">": "&gt;"])
    }

    static func renderEntities(text: String, entities: [MessageTextEntity]) -> String {
        var html = ""
        var openQuote: Range<Int>?
        for (piece, active) in entitySegments(text: text, entities: entities) {
            let quote = active.first(where: { entity in
                if case .BlockQuote = entity.type {
                    return true
                }
                return false
            })?.range
            if quote != openQuote {
                if openQuote != nil {
                    html += "</blockquote>"
                }
                if quote != nil {
                    html += "<blockquote>"
                }
                openQuote = quote
            }
            html += wrapSegment(piece, entities: active, in: text)
        }
        if openQuote != nil {
            html += "</blockquote>"
        }
        return html
    }

    private static func wrapSegment(_ raw: String, entities: [MessageTextEntity], in text: String) -> String {
        func whole(_ entity: MessageTextEntity, dropping prefix: String = "") -> String {
            let ns = text as NSString
            let lower = max(0, min(ns.length, entity.range.lowerBound))
            let value = ns.substring(with: NSRange(location: lower, length: max(lower, min(ns.length, entity.range.upperBound)) - lower))
            return !prefix.isEmpty && value.hasPrefix(prefix) ? String(value.dropFirst(prefix.count)) : value
        }
        var isPre = false
        var preLanguage: String? = nil
        var isCode = false
        for entity in entities {
            switch entity.type {
            case let .Pre(language):
                isPre = true
                preLanguage = language
            case .Code:
                isCode = true
            default:
                break
            }
        }

        var content = escapePlain(raw, convertNewlines: !isPre && !isCode)

        var openTags: [String] = []
        var closeTags: [String] = []

        func wrap(_ open: String, _ close: String) {
            openTags.append(open)
            closeTags.insert(close, at: 0)
        }

        for entity in entities {
            switch entity.type {
            case .Bold:
                wrap("<strong>", "</strong>")
            case .Italic:
                wrap("<em>", "</em>")
            case .Underline:
                wrap("<u>", "</u>")
            case .Strikethrough:
                wrap("<s>", "</s>")
            case .Spoiler:
                wrap("<span class=\"spoiler hidden\" onclick=\"ShowSpoiler(this)\"><span>", "</span></span>")
            case let .TextUrl(url):
                if let href = safeHref(url) {
                    wrap("<a href=\"\(escapeAttribute(href))\">", "</a>")
                }
            case .Url:
                if let href = safeHref(normalizeUrl(whole(entity))) {
                    wrap("<a href=\"\(escapeAttribute(href))\">", "</a>")
                }
            case .Email:
                wrap("<a href=\"mailto:\(escapeAttribute(whole(entity)))\">", "</a>")
            case .PhoneNumber:
                wrap("<a href=\"tel:\(escapeAttribute(whole(entity).replacingOccurrences(of: " ", with: "")))\">", "</a>")
            case .Mention:
                let username = whole(entity, dropping: "@")
                wrap("<a href=\"https://t.me/\(escapeAttribute(username))\">", "</a>")
            case .TextMention:
                wrap("<a onclick=\"return ShowMentionName()\" href=\"#\">", "</a>")
            case .Hashtag:
                let isCashtag = whole(entity).hasPrefix("$")
                let tag = whole(entity, dropping: isCashtag ? "$" : "#")
                wrap("<a onclick=\"return Show\(isCashtag ? "Cash" : "Hash")tag('\(escapeAttribute(escapeJavaScriptString(tag)))')\" href=\"#\">", "</a>")
            case .BotCommand:
                let command = whole(entity, dropping: "/")
                wrap("<a onclick=\"return ShowBotCommand('\(escapeAttribute(escapeJavaScriptString(command)))')\" href=\"#\">", "</a>")
            default:
                break
            }
        }

        if isCode && !isPre {
            content = "<code>\(content)</code>"
        }
        if isPre {
            let langClass = preLanguage.flatMap { $0.isEmpty ? nil : " class=\"language-\(escapeAttribute($0))\"" } ?? ""
            content = "<pre><code\(langClass)>\(content)</code></pre>"
        }

        return openTags.joined() + content + closeTags.joined()
    }

    private static func hasScheme(_ raw: String) -> Bool {
        guard let separator = raw.range(of: "://"), raw.first?.isLetter == true else { return false }
        return raw[..<separator.lowerBound].allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "+-.".contains($0)) }
    }

    private static func normalizeUrl(_ raw: String) -> String {
        if hasScheme(raw) || raw.hasPrefix("mailto:") || raw.hasPrefix("tel:") {
            return raw
        }
        return "http://" + raw
    }

    // MARK: - Escaping

    private func esc(_ string: String) -> String {
        return ChatExportHtmlWriter.escapePlain(string, convertNewlines: false)
    }

    static func escapePlain(_ string: String, convertNewlines: Bool) -> String {
        return ExportHTMLAssets.escapePlain(string, convertNewlines: convertNewlines)
    }

    static func escapeAttribute(_ string: String) -> String {
        return ExportHTMLAssets.escape(escapePlain(string, convertNewlines: false), ["'": "&#39;"])
    }

    static func escapeJavaScriptString(_ string: String) -> String {
        return ExportHTMLAssets.escape(string, ["\\": "\\\\", "'": "\\'", "\"": "\\\"", "\n": "\\n", "\r": "\\r", "<": "\\x3C", ">": "\\x3E", "\u{2028}": "\\u2028", "\u{2029}": "\\u2029"])
    }

    private static let safeHrefSchemes: Set<String> = ["http", "https", "tg", "ton", "tonsite", "mailto", "tel"]

    static func safeHref(_ url: String) -> String? {
        let scalars: String.UnicodeScalarView = url.unicodeScalars.filter { $0.value > 0x20 && $0.value != 0x7F }
        guard let delimiter = scalars.firstIndex(where: { $0 == ":" || $0 == "/" || $0 == "?" || $0 == "#" }), scalars[delimiter] == ":" else {
            return url
        }
        return safeHrefSchemes.contains(String(scalars[..<delimiter]).lowercased()) ? url : nil
    }

    // MARK: - IO

    private func write(_ string: String) throws {
        guard let handle else {
            throw CocoaError(.fileWriteUnknown)
        }
        try handle.writeUTF8(string)
    }
}
