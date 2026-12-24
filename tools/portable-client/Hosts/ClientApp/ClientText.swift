import Foundation
import LoomCore
import Postbox
import TelegramCore
import TextDetection

struct ClientRun {
    static let object = "\u{fffc}"

    static func side(_ size: CGFloat) -> Double { Double((size * 1.25).rounded(.up)) }

    var text: String
    var size: CGFloat = 13
    var weight = "regular"
    var italic = false
    var mono = false
    var underline = false
    var strike = false
    var spoiler = false
    var link = ""
    var image = ""
    var color: String

    func span(_ screen: Screen) -> Span {
        var font = FontSpec(size: size, weight: weight)
        font.monospaced = mono
        guard image.isEmpty else { return Span(text: Self.object, face: screen.face(font), attachment: Self.side(size)) }
        return Span(text: text, face: screen.face(font), flags: (italic ? 1 : 0) | (underline ? 2 : 0) | (strike ? 4 : 0))
    }

    func value(_ text: String) -> Value {
        var fields: [String: Value] = ["text": .string(text), "size": .double(Double(size)), "weight": .string(weight), "color": .string(color)]
        for (name, on) in [("italic", italic), ("mono", mono), ("underline", underline), ("strike", strike), ("spoiler", spoiler)] where on { fields[name] = true }
        if !link.isEmpty { fields["link"] = .string(link) }
        if !image.isEmpty { fields["image"] = .string(image) }
        return .record(LoomRecord(fields))
    }

    func rise(_ screen: Screen) -> CGFloat {
        var line = self
        line.size = 13
        let baselines = [line, self].compactMap { screen.text([$0.span(screen)], width: .infinity).baselines.first }
        return baselines.count == 2 ? CGFloat(baselines[0] - baselines[1]) : 0
    }
}

struct ClientParagraph {
    enum Kind: Equatable { case plain, quote, code, preview }

    var kind = Kind.plain
    var runs: [ClientRun] = []

    static func read(_ message: Message, side: String, allowsLinks: Bool) -> [ClientParagraph] {
        let entities = message.textEntitiesAttribute?.entities ?? []
        let shown = allowsLinks ? entities : entities.filter { entity in
            if case .BotCommand = entity.type { return false }
            return entity.isShownFromSuspiciousPeer
        }
        var paragraphs = read(message.text, shown, side: side)
        guard allowsLinks, message.media.count == 1, let page = message.media.first as? TelegramMediaWebpage,
              case let .Loaded(content) = page.content, message.adAttribute == nil, !message.containsSecretMedia,
              let url = URL(string: content.url), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host, !host.isEmpty, url.user == nil, !content.url.contains(where: \.isWhitespace) else { return paragraphs }

        let attribute = message.webpagePreviewAttribute
        let target = attribute?.isSafe == true ? content.url : ClientLink.masked + content.url
        let site = line(content.websiteName, 64) ?? host
        let title = line(content.title, 128) ?? line(content.author, 128)
        let card = preview(site, title: title, body: line(content.text, 300), side: side, link: target)
        paragraphs.insert(card, at: attribute?.leadingPreview == true ? 0 : paragraphs.count)
        return paragraphs
    }

    private static func line(_ value: String?, _ limit: Int) -> String? {
        guard let value else { return nil }
        let text = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if text.isEmpty { return nil }
        return text.count > limit ? String(text.prefix(limit)) + "…" : text
    }

    private static func preview(_ heading: String, title: String?, body: String?, side: String, link: String = "") -> ClientParagraph {
        let ink = "palette.textBubble_" + side
        var runs = [ClientRun(text: heading, weight: "medium", link: link, color: link.isEmpty ? ink : "palette.linkBubble_" + side)]
        if let title, title != heading { runs.append(ClientRun(text: "\n" + title, weight: "semibold", link: link, color: ink)) }
        if let body, body != title, body != heading { runs.append(ClientRun(text: "\n" + body, link: link, color: ink)) }
        return ClientParagraph(kind: .preview, runs: runs)
    }

    static func media(_ label: String, message: Message, side: String, allowsLinks: Bool) -> ClientParagraph {
        let fallback = ClientParagraph(runs: [ClientRun(text: label, weight: "medium", color: "palette.textBubble_" + side)])
        guard message.media.count == 1, message.adAttribute == nil, !message.containsSecretMedia else { return fallback }
        if let contact = message.media.first as? TelegramMediaContact {
            let name = line(contact.firstName + " " + contact.lastName, 128)
            let number = contact.phoneNumber
            let phone = number.utf8.count <= 64 && number.contains(where: { $0.isASCII && $0.isNumber }) ? formatPhoneNumber(number) : nil
            guard name != nil || phone != nil else { return fallback }
            var link = ""
            if allowsLinks, let id = contact.peerId, let user = message.peers[id] as? TelegramUser,
               !user.isDeleted, user.restrictionText(platform: "all", contentSettings: .default) == nil {
                link = ClientLink.peer + String(id.toInt64())
            }
            return preview(label, title: name ?? phone, body: phone, side: side, link: link)
        }
        if let map = message.media.first as? TelegramMediaMap, map.liveBroadcastingTimeout == nil,
           (-90 ... 90).contains(map.latitude), (-180 ... 180).contains(map.longitude) {
            let title = line(map.venue?.title, 128)
            let address = line(map.venue?.address, 256) ?? map.address.flatMap { place in
                line([place.street, place.city, place.state, place.country].compactMap { line($0, 64) }.joined(separator: ", "), 256)
            }
            let empty = map.latitude == 0 && map.longitude == 0 && map.accuracyRadius == nil && map.heading == nil
            let position = empty ? nil : String(format: "%.6f, %.6f", map.latitude, map.longitude)
            let details = [address == title ? nil : address, position].compactMap { $0 }.joined(separator: "\n")
            guard title != nil || !details.isEmpty else { return fallback }
            return preview(label, title: title, body: details.isEmpty ? nil : details, side: side)
        }
        return fallback
    }

    static func read(_ text: String, _ entities: [MessageTextEntity], side: String) -> [ClientParagraph] {
        let source = text as NSString, all = 0 ..< source.length
        let marks = entities.compactMap { entity -> (range: Range<Int>, type: MessageTextEntityType)? in
            let range = entity.range.clamped(to: all)
            return range.isEmpty ? nil : (range, entity.type)
        }
        let cuts = Set(marks.flatMap { [$0.range.lowerBound, $0.range.upperBound] } + [0, source.length]).sorted()
        var result: [ClientParagraph] = [], owner: Int?
        for (start, end) in zip(cuts, cuts.dropFirst()) {
            var run = ClientRun(text: source.substring(with: NSRange(location: start, length: end - start)), color: "palette.textBubble_" + side), kind = Kind.plain, block: Int?
            for (index, mark) in marks.enumerated() where mark.range.contains(start) {
                switch mark.type {
                case .BlockQuote: (kind, block) = (.quote, index)
                case .Pre: (kind, block, run.mono) = (.code, index, true)
                default: run.apply(mark.type, side: side, whole: source.substring(with: NSRange(location: mark.range.lowerBound, length: mark.range.count)))
                }
            }
            if result.isEmpty || owner != block {
                if !result.isEmpty { result[result.count - 1].trimEnd() }
                if !result.isEmpty, run.text.hasPrefix("\n") { run.text.removeFirst() }
                result.append(ClientParagraph(kind: kind))
                owner = block
            }
            if !run.text.isEmpty { result[result.count - 1].runs.append(run) }
        }
        return result.filter { !$0.runs.isEmpty }
    }

    private mutating func trimEnd() {
        guard let last = runs.indices.last, runs[last].text.hasSuffix("\n") else { return }
        runs[last].text.removeLast()
        if runs[last].text.isEmpty { runs.removeLast() }
    }

    func measure(_ screen: Screen, _ width: CGFloat) -> TextBlock { screen.text(runs.map { $0.span(screen) }, width: Double(width)) }

    func spans(_ block: TextBlock) -> Value {
        let starts = Set((0 ..< block.lines).dropFirst().map(block.start))
        var offset = 0, last: UInt8 = 0, lines: [[UInt8]] = []
        for run in runs {
            var line: [UInt8] = []
            for byte in (run.image.isEmpty ? run.text : ClientRun.object).utf8 {
                if starts.contains(offset), last != 10 {
                    if line.isEmpty, !run.image.isEmpty, !lines.isEmpty { lines[lines.count - 1].append(10) } else { line.append(10) }
                }
                line.append(byte)
                last = byte
                offset += 1
            }
            lines.append(line)
        }
        return .list(zip(runs, lines).map { $0.value(String(decoding: $1, as: UTF8.self)) })
    }
}

extension ClientRun {
    mutating func apply(_ type: MessageTextEntityType, side: String, whole: String) {
        switch type {
        case .Bold: weight = "semibold"
        case .Italic: italic = true
        case .Underline: underline = true
        case .Strikethrough: strike = true
        case .Spoiler: spoiler = true
        case .Code: mono = true
        case .Url: link = ClientLink.address(whole)
        case let .TextUrl(url): link = ClientLink.masked + url
        case .Email: link = "mailto:" + whole
        case .Mention: link = ClientLink.name + whole.dropFirst()
        case let .TextMention(peerId): link = ClientLink.peer + String(peerId.toInt64())
        case .Hashtag: link = ClientLink.search + whole
        case let .CustomEmoji(_, id):
            image = ClientMedia.emoji + String(id)
            if whole.utf16.count <= 16, whole.count == 1, whole.unicodeScalars.first?.properties.isEmoji == true { image += ":" + whole }
        case .BotCommand: link = ClientLink.command + whole
        default: break
        }
        if !link.isEmpty { color = "palette.linkBubble_" + side }
    }
}

enum ClientLink {
    static let masked = "masked:"
    static let name = "name:"
    static let peer = "peer:"
    static let search = "search:"
    static let command = "command:"
    static let person = "person:"
    static let address = TextDetector.webAddress

    static func message(_ id: MessageId) -> String { "message:\(id.peerId.toInt64()):\(id.namespace):\(id.id)" }

    static func message(_ link: String) -> MessageId? {
        let parts = link.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 4, parts[0] == "message", let peer = Int64(parts[1]), let space = Int32(parts[2]), let id = Int32(parts[3]) else { return nil }
        return MessageId(peerId: PeerId(peer), namespace: space, id: id)
    }
}
