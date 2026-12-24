import Foundation
import LoomCore
import Postbox
import TelegramCore

public enum SharedMediaRow: String {
    case file, link, music, voice

    public init(_ tags: MessageTags) {
        switch tags {
        case .file: self = .file
        case .webPage: self = .link
        case .music: self = .music
        default: self = .voice
        }
    }

    public struct Link: Equatable {
        public let url: String
        public let label: String
        public let isEmail: Bool
    }

    public static func links(_ message: Message) -> [Link] {
        let text = message.text as NSString
        let marks = message.attributes.lazy.compactMap { $0 as? TextEntitiesMessageAttribute }.first?.entities ?? []
        return marks.compactMap { mark in
            let range = mark.range, isInside = range.lowerBound >= 0 && range.upperBound <= text.length && !range.isEmpty
            let label = isInside ? text.substring(with: NSRange(location: range.lowerBound, length: range.count)) : nil
            switch mark.type {
            case let .TextUrl(url): return Link(url: url, label: label ?? url, isEmail: false)
            case .Url, .Email: return label.map { Link(url: $0, label: $0, isEmail: mark.type == .Email) }
            default: return nil
            }
        }
    }

    static func host(_ url: String) -> String? {
        var host = URL(string: url)?.host
        let parts = url.prefix { !"/?#".contains($0) }.split(separator: ":", omittingEmptySubsequences: false)
        if host == nil, let name = parts.first, !name.isEmpty, !name.contains("@"), parts.count == 1 || (parts.count == 2 && name.contains(".") && Int(parts[1]) != nil) { host = String(name) }
        return host.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 }
    }

    public static func hasInstantPage(_ media: Media?, hasText: (RichText) -> Bool) -> Bool {
        guard case let .Loaded(content)? = (media as? TelegramMediaWebpage)?.content, let page = content.instantPage, content.type != "telegram_album",
              !["instagram", "twitter", "telegram"].contains(content.websiteName?.lowercased() ?? "") else { return false }
        let blocks = page._parse().blocks
        guard blocks.count == 3 else { return true }
        switch blocks[2] {
        case let .collage(_, caption), let .slideshow(_, caption): return hasText(caption.text)
        default: return true
        }
    }

    public func fields(_ message: Message, _ media: Media?, author: String = "", webURL: (String) -> String? = { _ in nil }) -> [String: Value] {
        if self == .link { return Self.linkFields(message, media as? TelegramMediaWebpage, webURL) }
        guard let file = media as? TelegramMediaFile else { return ["kind": "unsupported"] }
        var fields: [String: Value] = ["kind": .string(rawValue)]
        switch self {
        case .file:
            fields["title"] = file.fileName.map(Value.string)
            fields["bytes"] = file.size.map { .int(Int($0)) }
        case .music:
            fields["fileName"] = file.fileName.map(Value.string)
            fields["size"] = file.size.map { .int(Int($0)) }
            fields["duration"] = file.duration.map(Value.double)
            for case let .Audio(_, _, title, performer, _) in file.attributes {
                fields["title"] = title.map(Value.string)
                fields["performer"] = performer.map(Value.string)
                break
            }
        case .voice, .link:
            fields["author"] = .string(author)
            fields["duration"] = file.duration.map(Value.double)
            fields["consumed"] = message.attributes.lazy.compactMap { $0 as? ConsumableContentMessageAttribute }.first.map { .bool($0.consumed) }
            fields["instantVideo"] = .bool(file.isInstantVideo)
        }
        return fields
    }

    private static func linkFields(_ message: Message, _ webpage: TelegramMediaWebpage?, _ webURL: (String) -> String?) -> [String: Value] {
        let links = links(message)
        var title = "", subtitle = "", initial = "H", address: String?
        if case let .Loaded(page)? = webpage?.content {
            let host = host(page.url) ?? ""
            address = page.url
            title = page.title ?? page.websiteName ?? host
            subtitle = page.text ?? ""
            initial = String((host.isEmpty ? page.url : host).prefix(1))
        } else if let link = links.first {
            let host = link.isEmail ? nil : host(link.url)
            title = host ?? link.url
            subtitle = message.text == link.url ? "" : message.text
            initial = host.map { String($0.prefix(1)) } ?? "L"
        }
        let records: [Value] = links.enumerated().map { index, link in
            ["id": .int(index), "url": .string(link.url), "label": .string(link.label), "webURL": webURL(link.url).map(Value.string) ?? .null]
        }
        return ["kind": "link", "message": .string(message.text), "hasPage": .bool(address != nil), "pageURL": address.map(Value.string) ?? .null,
                "title": .string(title), "subtitle": .string(subtitle), "initial": .string(initial), "links": .list(records)]
    }
}
