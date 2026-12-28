import ExportArchive
import Foundation
import Postbox
import TelegramCore
import TelegramRust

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
        var text: String { count > 1 ? "\(count) votes" : count == 1 ? "1 vote" : "No votes" }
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
        guard answers.indices.contains(index), answers[index].votes.count > 0 else { return "" }
        return answers[index].votes.text + (answers[index].isChosen ? ", chosen vote" : "")
    }
}

struct ExportMessageModel {
    public var id: Int32
    var timestamp: Int32
    var authorId: PeerId? = nil
    var authorName: String = ""
    var colorIndex: Int = 0
    var initials: String = ""
    var textHtml: String = ""
    var forwardedFrom: String? = nil
    var replyToId: Int32? = nil
    var replyToPeerId: PeerId? = nil
    var viaBot: String? = nil
    var editedSuffix: String? = nil
    var media: [ExportMediaRender] = []
    var reactions: [(emoji: String, count: Int32)] = []
    public var signature: String? = nil
    var avatarSrc: String? = nil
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

    private let dividerFormatter = DateFormatter(), timeFormatter = DateFormatter(), fullTimeFormatter = DateFormatter()

    init(baseURL: URL, chatName: String, avatarSrc: String? = nil, colorIndex: Int = 0, initials: String = "", subtitle: String? = nil, messagesPerPage: Int = 5000, themeColors: ExportThemeColors? = nil, locale: Locale = exportLocale) {
        self.baseURL = baseURL
        self.chatName = chatName
        self.headerAvatarSrc = avatarSrc
        self.headerColorIndex = colorIndex
        self.headerInitials = initials
        self.headerSubtitle = subtitle
        self.messagesPerPage = max(1, messagesPerPage)
        self.themeColors = themeColors
        for formatter in [dividerFormatter, timeFormatter, fullTimeFormatter] { formatter.locale = locale }
        dividerFormatter.dateFormat = "d MMMM yyyy"
        timeFormatter.setLocalizedDateFormatFromTemplate("jmm")
        fullTimeFormatter.setLocalizedDateFormatFromTemplate("jmmss")
    }

    func begin() throws {
        try ExportHTMLAssets.write(to: baseURL, colors: themeColors)
        try openPage(0)
    }

    private func pageFileName(_ index: Int) -> String {
        index == 0 ? "messages.html" : "messages\(index + 1).html"
    }

    private func openPage(_ index: Int) throws {
        let url = baseURL.appendingPathComponent(pageFileName(index))
        guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        handle = try FileHandle.openForWriting(to: url)
        var input: [UInt8] = []
        ExportWire.appendString(chatName, to: &input)
        ExportWire.appendOptionalString(headerAvatarSrc, to: &input)
        ExportWire.appendI64(Int64(headerColorIndex), to: &input)
        ExportWire.appendString(headerInitials, to: &input)
        ExportWire.appendOptionalString(headerSubtitle, to: &input)
        guard let bytes = telegram_export_text_chat(0, input, input.count).bytes else { throw CocoaError(.fileWriteUnknown) }
        try write(bytes)
        lastAuthorId = nil
        lastDayKey = ""
    }

    private func closePage(hasNext: Bool) throws {
        defer { handle?.closeFile(); handle = nil }
        var input: [UInt8] = []
        ExportWire.appendU32(currentPageIndex, to: &input)
        ExportWire.appendBool(hasNext, to: &input)
        guard let bytes = telegram_export_text_chat(3, input, input.count).bytes else { throw CocoaError(.fileWriteUnknown) }
        try write(bytes)
    }

    func finish() throws -> URL {
        try closePage(hasNext: false)
        return baseURL.appendingPathComponent(pageFileName(0))
    }

    private func beginMessage(id: Int32?, timestamp: Int32) throws -> Date {
        if messagesInCurrentPage >= messagesPerPage {
            try closePage(hasNext: true)
            currentPageIndex += 1
            messagesInCurrentPage = 0
            try openPage(currentPageIndex)
        }
        let date = Date(timeIntervalSince1970: TimeInterval(timestamp))
        let key = dividerFormatter.string(from: date)
        if key != lastDayKey {
            lastDayKey = key
            try writeServiceBlock(id: nil, html: Self.escapePlain(key, convertNewlines: false))
            lastAuthorId = nil
        }
        if let id { pageIndexByMessageId[id] = currentPageIndex }
        return date
    }

    func appendService(id: Int32?, html: String, timestamp: Int32) throws {
        _ = try beginMessage(id: id, timestamp: timestamp)
        try writeServiceBlock(id: id, html: html)
        lastAuthorId = nil
        lastTimestamp = timestamp
        messagesInCurrentPage += 1
    }

    private func writeServiceBlock(id: Int32?, html: String) throws {
        var input: [UInt8] = []
        if let id { ExportWire.appendBool(true, to: &input); ExportWire.appendI32(id, to: &input) } else { ExportWire.appendBool(false, to: &input) }
        ExportWire.appendString(html, to: &input)
        guard let bytes = telegram_export_text_chat(1, input, input.count).bytes else { throw CocoaError(.fileWriteUnknown) }
        try write(bytes)
    }

    func appendMessage(_ message: ExportMessageModel) throws {
        let date = try beginMessage(id: message.id, timestamp: message.timestamp)
        let joined = message.authorId != nil && message.authorId == lastAuthorId && message.viaBot == lastViaBot && (message.timestamp - lastTimestamp) < 15 * 60
        var input: [UInt8] = []
        ExportWire.appendU32(currentPageIndex, to: &input)
        ExportWire.appendBool(joined, to: &input)
        ExportWire.appendI32(message.id, to: &input)
        ExportWire.appendString(message.authorName, to: &input)
        ExportWire.appendI64(Int64(message.colorIndex), to: &input)
        ExportWire.appendString(message.initials, to: &input)
        ExportWire.appendOptionalString(message.avatarSrc, to: &input)
        ExportWire.appendString(lastDayKey + ", " + fullTimeFormatter.string(from: date), to: &input)
        ExportWire.appendString(timeFormatter.string(from: date), to: &input)
        ExportWire.appendOptionalString(message.editedSuffix, to: &input)
        ExportWire.appendOptionalString(message.viaBot, to: &input)
        ExportWire.appendOptionalString(message.forwardedFrom, to: &input)
        if message.replyToPeerId != nil {
            ExportWire.appendU8(1, to: &input)
        } else if let replyId = message.replyToId {
            ExportWire.appendU8(2, to: &input)
            ExportWire.appendI32(replyId, to: &input)
            ExportWire.appendU32(pageIndexByMessageId[replyId] ?? currentPageIndex, to: &input)
        } else {
            ExportWire.appendU8(0, to: &input)
        }
        ExportWire.appendU32(message.media.count, to: &input)
        for item in message.media { Self.encodeMedia(item, unavailable: false, to: &input) }
        ExportWire.appendString(message.textHtml, to: &input)
        ExportWire.appendOptionalString(message.signature, to: &input)
        ExportWire.appendU32(message.reactions.count, to: &input)
        for reaction in message.reactions {
            ExportWire.appendString(reaction.emoji, to: &input)
            ExportWire.appendI32(reaction.count, to: &input)
        }
        guard let bytes = telegram_export_text_chat(2, input, input.count).bytes else { throw CocoaError(.fileWriteUnknown) }
        try write(bytes)
        lastAuthorId = message.authorId
        lastViaBot = message.viaBot
        lastTimestamp = message.timestamp
        messagesInCurrentPage += 1
    }

    func renderMedia(_ media: ExportMediaRender, unavailable: String? = nil) throws -> String {
        var input: [UInt8] = []
        Self.encodeMedia(media, unavailable: unavailable != nil, to: &input)
        guard let bytes = telegram_export_text_chat(4, input, input.count).bytes else { throw CocoaError(.fileReadCorruptFile) }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func encodeMedia(_ media: ExportMediaRender, unavailable: Bool, to out: inout [UInt8]) {
        if case let .unavailable(inner) = media {
            encodeMedia(inner, unavailable: true, to: &out)
            return
        }
        ExportWire.appendBool(unavailable, to: &out)
        switch media {
        case let .photo(src, w, h):
            ExportWire.appendU8(0, to: &out); ExportWire.appendOptionalString(src, to: &out); ExportWire.appendOptionalInt64(w, to: &out); ExportWire.appendOptionalInt64(h, to: &out)
        case let .video(thumb, src, duration, w, h):
            ExportWire.appendU8(1, to: &out); ExportWire.appendOptionalString(thumb, to: &out); ExportWire.appendOptionalString(src, to: &out); ExportWire.appendOptionalString(duration, to: &out); ExportWire.appendOptionalInt64(w, to: &out); ExportWire.appendOptionalInt64(h, to: &out)
        case let .gif(thumb, src):
            ExportWire.appendU8(2, to: &out); ExportWire.appendOptionalString(thumb, to: &out); ExportWire.appendOptionalString(src, to: &out)
        case let .roundVideo(thumb, src, duration):
            ExportWire.appendU8(3, to: &out); ExportWire.appendOptionalString(thumb, to: &out); ExportWire.appendOptionalString(src, to: &out); ExportWire.appendOptionalString(duration, to: &out)
        case let .sticker(src, thumb, w, h, emoji):
            ExportWire.appendU8(4, to: &out); ExportWire.appendOptionalString(src, to: &out); ExportWire.appendOptionalString(thumb, to: &out); ExportWire.appendOptionalInt64(w, to: &out); ExportWire.appendOptionalInt64(h, to: &out); ExportWire.appendOptionalString(emoji, to: &out)
        case let .voice(src, status):
            ExportWire.appendU8(5, to: &out); ExportWire.appendOptionalString(src, to: &out); ExportWire.appendString(status, to: &out)
        case let .audio(src, title, status):
            ExportWire.appendU8(6, to: &out); ExportWire.appendOptionalString(src, to: &out); ExportWire.appendString(title, to: &out); ExportWire.appendString(status, to: &out)
        case let .file(src, thumb, title, status):
            ExportWire.appendU8(7, to: &out); ExportWire.appendOptionalString(src, to: &out); ExportWire.appendOptionalString(thumb, to: &out); ExportWire.appendString(title, to: &out); ExportWire.appendString(status, to: &out)
        case let .contact(first, last, phone):
            ExportWire.appendU8(8, to: &out); ExportWire.appendString(first, to: &out); ExportWire.appendString(last, to: &out); ExportWire.appendString(phone, to: &out)
        case let .location(lat, lon, title, address):
            ExportWire.appendU8(9, to: &out); ExportWire.appendString("\(lat),\(lon)", to: &out); ExportWire.appendString(String(format: "%.6f, %.6f", lat, lon), to: &out); ExportWire.appendString(title, to: &out); ExportWire.appendOptionalString(address, to: &out)
        case let .poll(question, options, total, closed, anonymous, results):
            ExportWire.appendU8(10, to: &out); ExportWire.appendString(question, to: &out); ExportWire.appendString(total, to: &out); ExportWire.appendBool(closed, to: &out); ExportWire.appendBool(anonymous, to: &out); ExportWire.appendU32(options.count, to: &out)
            for (i, option) in options.enumerated() { ExportWire.appendString(option, to: &out); ExportWire.appendString(results?.details(i) ?? "", to: &out) }
        case let .checklist(title, items):
            ExportWire.appendU8(11, to: &out); ExportWire.appendString(title, to: &out); ExportWire.appendU32(items.count, to: &out)
            for item in items { ExportWire.appendString(item.text, to: &out); ExportWire.appendBool(item.completed, to: &out) }
        case let .webpage(site, title, text, url, photo, accent):
            ExportWire.appendU8(12, to: &out); ExportWire.appendOptionalString(site, to: &out); ExportWire.appendOptionalString(title, to: &out); ExportWire.appendOptionalString(text, to: &out); ExportWire.appendOptionalString(url, to: &out); ExportWire.appendOptionalString(photo, to: &out); ExportWire.appendOptionalString(accent, to: &out)
        case let .unsupported(title, status):
            ExportWire.appendU8(13, to: &out); ExportWire.appendString(title, to: &out); ExportWire.appendOptionalString(status, to: &out)
        case .unavailable:
            break
        }
    }

    static func checklistJSON(title: String, items: [(text: String, completed: Bool)]) -> [String: Any] {
        ["todo_list": ["title": title, "answers": items.map { ["text": $0.text, "completed": $0.completed] as [String: Any] }] as [String: Any]]
    }

    static func unsupportedJSON(title: String, status: String?) -> [String: Any] {
        var object: [String: Any] = ["media_type": "unsupported", "title": title]
        if let status { object["status"] = status }
        return object
    }

    private static func encodeEntities(text: String, entities: [MessageTextEntity]) -> [UInt8] {
        var out: [UInt8] = []
        ExportWire.appendString(text, to: &out)
        for entity in entities {
            ExportWire.appendI32(Int32(clamping: entity.range.lowerBound), to: &out)
            ExportWire.appendI32(Int32(clamping: entity.range.upperBound), to: &out)
            switch entity.type {
            case .Bold: out.append(0)
            case .Italic: out.append(1)
            case .Underline: out.append(2)
            case .Strikethrough: out.append(3)
            case .Spoiler: out.append(4)
            case .BlockQuote: out.append(5)
            case .Code: out.append(6)
            case let .Pre(lang): out.append(7); ExportWire.appendString(lang ?? "", to: &out)
            case let .TextUrl(url): out.append(8); ExportWire.appendString(url, to: &out)
            case .Url: out.append(9)
            case .Email: out.append(10)
            case .PhoneNumber: out.append(11)
            case .Mention: out.append(12)
            case let .TextMention(peerId): out.append(13); ExportWire.appendI64(chatExportPeerId(peerId), to: &out)
            case .Hashtag: out.append(14)
            case .BotCommand: out.append(15)
            case .BankCard: out.append(16)
            case let .CustomEmoji(_, fileId): out.append(17); ExportWire.appendI64(fileId, to: &out)
            default: out.append(18)
            }
        }
        return out
    }

    static func renderEntities(text: String, entities: [MessageTextEntity]) -> String {
        guard !text.isEmpty else { return "" }
        let input = encodeEntities(text: text, entities: entities)
        guard let bytes = telegram_export_text_chat(5, input, input.count).bytes else { return "" }
        return String(decoding: bytes, as: UTF8.self)
    }

    static func textEntitiesJSON(text: String, entities: [MessageTextEntity]) -> [[String: Any]] {
        guard !text.isEmpty else { return [] }
        let input = encodeEntities(text: text, entities: entities)
        guard let bytes = telegram_export_text_chat(6, input, input.count).bytes else { return [] }
        var cursor = 0
        guard let count = ExportWire.readU32(bytes, &cursor) else { return [] }
        var runs: [[String: Any]] = []
        runs.reserveCapacity(count)
        for _ in 0 ..< count {
            guard let kind = ExportWire.readString(bytes, &cursor),
                  let piece = ExportWire.readString(bytes, &cursor),
                  cursor < bytes.count else { break }
            var object: [String: Any] = ["type": kind, "text": piece]
            let extraTag = bytes[cursor]; cursor += 1
            if extraTag == 1, let k = ExportWire.readString(bytes, &cursor), let v = ExportWire.readString(bytes, &cursor) {
                object[k] = v
            } else if extraTag == 2, let k = ExportWire.readString(bytes, &cursor), let v = ExportWire.readI64(bytes, &cursor) {
                object[k] = v
            }
            guard cursor < bytes.count else { break }
            let emojiTag = bytes[cursor]; cursor += 1
            if emojiTag == 1, let id = ExportWire.readI64(bytes, &cursor) { object["document_id"] = id }
            runs.append(object)
        }
        return runs
    }

    static func renderInstantPage(_ page: InstantPage) -> String {
        renderInstantPage(page) { _ in "" }
    }

    static func renderInstantPage(_ page: InstantPage, media: (InstantPageBlock) throws -> String) rethrows -> String {
        try decodeRich(page, media: media).0
    }

    static func instantPageText(_ page: InstantPage) -> String {
        decodeRich(page, media: { _ in "" }).1
    }

    private static func decodeRich(_ page: InstantPage, media: (InstantPageBlock) throws -> String) rethrows -> (String, String) {
        var input: [UInt8] = []
        ExportWire.appendBool(page.isComplete, to: &input)
        try encodeRichBlocks(page.blocks, media: media, to: &input)
        guard let bytes = telegram_export_text_chat(7, input, input.count).bytes else { return ("", "") }
        var cursor = 0
        guard let html = ExportWire.readString(bytes, &cursor), let text = ExportWire.readString(bytes, &cursor) else { return ("", "") }
        return (html, text)
    }

    private static func encodeRichBlocks(_ blocks: [InstantPageBlock], media: (InstantPageBlock) throws -> String, to out: inout [UInt8]) rethrows {
        ExportWire.appendU32(blocks.count, to: &out)
        for block in blocks { try encodeRichBlock(block, media: media, to: &out) }
    }

    private static func encodeRichBlock(_ block: InstantPageBlock, media: (InstantPageBlock) throws -> String, to out: inout [UInt8]) rethrows {
        switch block {
        case let .title(t): out.append(0x48); ExportWire.appendI32(1, to: &out); encodeRichText(t, to: &out)
        case let .header(t): out.append(0x48); ExportWire.appendI32(2, to: &out); encodeRichText(t, to: &out)
        case let .subtitle(t), let .subheader(t): out.append(0x48); ExportWire.appendI32(3, to: &out); encodeRichText(t, to: &out)
        case let .kicker(t): out.append(0x48); ExportWire.appendI32(4, to: &out); encodeRichText(t, to: &out)
        case let .heading(t, level): out.append(0x48); ExportWire.appendI32(level, to: &out); encodeRichText(t, to: &out)
        case let .paragraph(t): out.append(0x50); encodeRichText(t, to: &out)
        case let .thinking(t), let .footer(t), let .authorDate(t, _): out.append(0x4E); encodeRichText(t, to: &out)
        case let .preformatted(t, _): out.append(0x46); ExportWire.appendString(t.plainText, to: &out)
        case let .formula(latex): out.append(0x46); ExportWire.appendString(latex, to: &out)
        case .divider: out.append(0x2D)
        case let .list(items, ordered):
            out.append(0x4C); ExportWire.appendBool(ordered, to: &out); ExportWire.appendU32(items.count, to: &out)
            for item in items {
                switch item {
                case .unknown: out.append(0)
                case let .text(t, num, checked):
                    out.append(1); ExportWire.appendString(num ?? "", to: &out); out.append(checked == nil ? 0 : checked! ? 2 : 1); encodeRichText(t, to: &out)
                case let .blocks(bs, num, checked):
                    out.append(2); ExportWire.appendString(num ?? "", to: &out); out.append(checked == nil ? 0 : checked! ? 2 : 1); try encodeRichBlocks(bs, media: media, to: &out)
                }
            }
        case let .blockQuote(bs, cap, _): out.append(0x51); try encodeRichBlocks(bs, media: media, to: &out); encodeRichText(cap, to: &out)
        case let .pullQuote(t, cap): out.append(0x52); encodeRichText(t, to: &out); encodeRichText(cap, to: &out)
        case let .table(title, rows, _, _, _):
            out.append(0x54); encodeRichText(title, to: &out); ExportWire.appendU32(rows.count, to: &out)
            for row in rows {
                ExportWire.appendU32(row.cells.count, to: &out)
                for cell in row.cells {
                    ExportWire.appendBool(cell.header, to: &out); ExportWire.appendI32(cell.colspan, to: &out); ExportWire.appendI32(cell.rowspan, to: &out); encodeRichText(cell.text ?? .empty, to: &out)
                }
            }
        case let .details(title, bs, expanded): out.append(0x44); ExportWire.appendBool(expanded, to: &out); encodeRichText(title, to: &out); try encodeRichBlocks(bs, media: media, to: &out)
        case let .cover(inner): try encodeRichBlock(inner, media: media, to: &out)
        case let .image(_, cap, _, _, _), let .video(_, cap, _, _, _), let .audio(_, cap), let .document(_, cap), let .map(_, _, _, _, cap):
            out.append(0x4D); ExportWire.appendString(try media(block), to: &out); encodeRichText(cap.text, to: &out); encodeRichText(cap.credit, to: &out)
        case let .collage(items, cap), let .slideshow(items, cap):
            out.append(0x47); try encodeRichBlocks(items, media: media, to: &out); encodeRichText(cap.text, to: &out); encodeRichText(cap.credit, to: &out)
        case let .webEmbed(url, _, _, cap, _, _, _):
            out.append(0x57); ExportWire.appendOptionalString(url, to: &out); encodeRichText(cap.text, to: &out); encodeRichText(cap.credit, to: &out)
        case let .postEmbed(url, _, _, author, _, bs, cap):
            out.append(0x45); ExportWire.appendString(url, to: &out); ExportWire.appendString(author, to: &out); try encodeRichBlocks(bs, media: media, to: &out); encodeRichText(cap.text, to: &out); encodeRichText(cap.credit, to: &out)
        case let .relatedArticles(title, articles):
            out.append(0x41); encodeRichText(title, to: &out); ExportWire.appendU32(articles.count, to: &out)
            for a in articles { ExportWire.appendString(a.title ?? "", to: &out); ExportWire.appendString(a.url, to: &out) }
        default:
            out.append(0x50); out.append(0x30)
        }
    }

    private static func encodeRichText(_ text: RichText, to out: inout [UInt8]) {
        switch text {
        case .empty: out.append(0x30)
        case let .plain(s): out.append(0x74); ExportWire.appendString(s, to: &out)
        case let .formula(s): out.append(0x66); ExportWire.appendString(s, to: &out)
        case let .textCustomEmoji(_, alt): out.append(0x65); ExportWire.appendString(alt, to: &out)
        case let .concat(parts):
            out.append(0x2B); ExportWire.appendU32(parts.count, to: &out)
            for p in parts { encodeRichText(p, to: &out) }
        case let .bold(i): out.append(0x62); encodeRichText(i, to: &out)
        case let .italic(i): out.append(0x69); encodeRichText(i, to: &out)
        case let .underline(i): out.append(0x75); encodeRichText(i, to: &out)
        case let .strikethrough(i): out.append(0x73); encodeRichText(i, to: &out)
        case let .fixed(i): out.append(0x63); encodeRichText(i, to: &out)
        case let .subscript(i): out.append(0x64); encodeRichText(i, to: &out)
        case let .superscript(i): out.append(0x70); encodeRichText(i, to: &out)
        case let .marked(i): out.append(0x6D); encodeRichText(i, to: &out)
        case let .textSpoiler(i): out.append(0x68); encodeRichText(i, to: &out)
        case let .url(i, url, _): out.append(0x6C); encodeRichText(i, to: &out); ExportWire.appendString(url, to: &out)
        case let .textAutoUrl(i): out.append(0x4C); encodeRichText(i, to: &out)
        case let .email(i, email): out.append(0x61); encodeRichText(i, to: &out); ExportWire.appendString(email, to: &out)
        case let .textAutoEmail(i): out.append(0x41); encodeRichText(i, to: &out)
        case let .phone(i, phone): out.append(0x6E); encodeRichText(i, to: &out); ExportWire.appendString(phone, to: &out)
        case let .textAutoPhone(i): out.append(0x4E); encodeRichText(i, to: &out)
        case let .anchor(i, _), let .textBankCard(i), let .textTonAddress(i), let .textBotCommand(i),
             let .textCashtag(i), let .textHashtag(i), let .textMention(i), let .textMentionName(i, _), let .textDate(i, _, _):
            encodeRichText(i, to: &out)
        case let .textButton(button): encodeRichText(button.text, to: &out)
        default: out.append(0x30)
        }
    }

    static func mediaBlocks(_ blocks: [InstantPageBlock]) -> [InstantPageBlock] {
        blocks.flatMap { block -> [InstantPageBlock] in
            switch block {
            case .image, .video, .audio, .document, .map: return [block]
            case let .cover(inner): return mediaBlocks([inner])
            case let .collage(items, _), let .slideshow(items, _): return mediaBlocks(items)
            case let .blockQuote(blocks, _, _), let .details(_, blocks, _), let .postEmbed(_, _, _, _, _, blocks, _): return mediaBlocks(blocks)
            case let .list(items, _):
                return items.flatMap { if case let .blocks(blocks, _, _) = $0 { return mediaBlocks(blocks) }; return [] }
            default: return []
            }
        }
    }

    static func richCaptionJSON(_ block: InstantPageBlock) -> [String: Any]? {
        switch block {
        case let .image(_, caption, _, _, _), let .video(_, caption, _, _, _), let .audio(_, caption), let .document(_, caption), let .map(_, _, _, _, caption):
            let (text, credit) = (caption.text.plainText, caption.credit.plainText)
            return text.isEmpty && credit.isEmpty ? nil : ["text": text, "credit": credit]
        default: return nil
        }
    }

    static func escapePlain(_ string: String, convertNewlines: Bool) -> String {
        ExportHTMLAssets.escapePlain(string, convertNewlines: convertNewlines)
    }

    static func escapeAttribute(_ string: String) -> String {
        ExportHTMLAssets.escapeRust(string, marks: 3)
    }

    static func escapeJavaScriptString(_ string: String) -> String {
        ExportHTMLAssets.escapeRust(string, marks: 5)
    }

    static func safeHref(_ url: String) -> String? {
        let utf8 = Array(url.utf8)
        guard let bytes = telegram_export_text_chat(8, utf8, utf8.count).bytes, bytes.first == 1 else { return nil }
        return url
    }

    private func write(_ bytes: [UInt8]) throws {
        guard let handle else { throw CocoaError(.fileWriteUnknown) }
        try ExportFiles.writeBytes(bytes, to: handle)
    }
}
