import Foundation
import FoundationUtils
import LoomCore
import MessageTypes
import Postbox
import TelegramCore
import TelegramRust

public enum SharedMediaRow: String {
    case file, link, music, voice

    public init(_ tags: EngineMessage.Tags) {
        switch tags {
        case .file: self = .file
        case .webPage: self = .link
        case .music: self = .music
        default: self = .voice
        }
    }

    public struct Link: Equatable {
        public let url, label: String
        public let isEmail: Bool
    }

    public static func covered(_ message: Message) -> Message {
        let shown = message.shownText, covers = shown.entities.filter { $0.type == .Spoiler }.map(\.range)
        guard !covers.isEmpty else { return message }
        let text = covers.reduce(shown.text) { $0.spoiler(NSRange($1)) }, open = shown.entities.filter { mark in !covers.contains(where: mark.range.overlaps) }
        let bare = message.withUpdatedText(text).withUpdatedAttributes([TextEntitiesMessageAttribute(entities: open)]), links = links(bare)
        guard links.count < Self.links(shown).count, case let .Loaded(page)? = message.media.lazy.compactMap({ ($0 as? TelegramMediaWebpage)?.content }).first else { return bare }
        return links.contains { [$0.url, "http://" + $0.url, "https://" + $0.url].contains(page.url) } ? bare : bare.withUpdatedMedia([])
    }

    public static func links(_ message: Message) -> [Link] {
        links(message.shownText)
    }

    private static func links(_ shown: (text: String, entities: [MessageTextEntity])) -> [Link] {
        let utf8 = shown.text.utf8
        var input: [UInt8] = [], kept: [MessageTextEntity] = []
        input.reserveCapacity(shown.entities.count * 8 + utf8.count)
        for mark in shown.entities {
            switch mark.type {
            case .Url, .Email, .TextUrl:
                kept.append(mark)
                let lo = UInt32(bitPattern: Int32(clamping: mark.range.lowerBound)), hi = UInt32(bitPattern: Int32(clamping: mark.range.upperBound))
                input.append(UInt8(truncatingIfNeeded: lo)); input.append(UInt8(truncatingIfNeeded: lo >> 8)); input.append(UInt8(truncatingIfNeeded: lo >> 16)); input.append(UInt8(truncatingIfNeeded: lo >> 24))
                input.append(UInt8(truncatingIfNeeded: hi)); input.append(UInt8(truncatingIfNeeded: hi >> 8)); input.append(UInt8(truncatingIfNeeded: hi >> 16)); input.append(UInt8(truncatingIfNeeded: hi >> 24))
            default: break
            }
        }
        guard !kept.isEmpty else { return [] }
        input.append(contentsOf: utf8)
        var out = [Int32](repeating: 0, count: kept.count * 2)
        guard telegram_shared_links_ranges(UInt64(kept.count), input, input.count, &out, out.count * 4) == TELEGRAM_RUST_DONE else { return [] }
        return kept.enumerated().compactMap { i, mark in
            let lo = Int(out[i * 2]), hi = Int(out[i * 2 + 1])
            let label: String? = lo >= 0 ? String(shown.text[utf8.index(utf8.startIndex, offsetBy: lo) ..< utf8.index(utf8.startIndex, offsetBy: hi)])
                : (lo == -2 ? (shown.text as NSString).substring(with: NSRange(location: mark.range.lowerBound, length: mark.range.count)) : nil)
            if case let .TextUrl(url) = mark.type { return Link(url: url, label: label ?? url, isEmail: false) }
            return label.map { Link(url: $0, label: $0, isEmail: mark.type == .Email) }
        }
    }

    static func host(_ url: String) -> String? {
        var host = URL(string: url)?.host
        let parts = url.prefix { !"/?#".contains($0) }.split(separator: ":", omittingEmptySubsequences: false)
        if host == nil, let name = parts.first, !name.isEmpty, !name.contains("@"), parts.count == 1 || (parts.count == 2 && name.contains(".") && Int(parts[1]) != nil) { host = String(name) }
        return host.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 }
    }

    public static func hasInstantPage(_ media: Media?) -> Bool {
        guard case let .Loaded(content)? = (media as? TelegramMediaWebpage)?.content else { return false }
        return content.showsInstantViewMark
    }

    public func fields(_ message: Message, _ media: Media?, author: String = "", webURL: (String) -> String? = { _ in nil }) -> [String: Value] {
        if self == .link { return Self.linkFields(message.shownText, media as? TelegramMediaWebpage, webURL) }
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

    private static func linkFields(_ shown: (text: String, entities: [MessageTextEntity]), _ webpage: TelegramMediaWebpage?, _ webURL: (String) -> String?) -> [String: Value] {
        let links = links(shown), text = shown.text
        var title = "", subtitle = text, initial = "L", address: String?
        if case let .Loaded(page)? = webpage?.content {
            let host = host(page.url) ?? ""
            address = page.url
            title = page.title ?? page.websiteName ?? host
            subtitle = page.text ?? ""
            initial = String((host.isEmpty ? page.url : host).prefix(1))
        } else if let link = links.first {
            let host = link.isEmail ? nil : host(link.url)
            title = host ?? link.url
            subtitle = text == link.url ? "" : text
            initial = host.map { String($0.prefix(1)) } ?? "L"
        }
        let records: [Value] = links.enumerated().map { ["id": .int($0), "url": .string($1.url), "label": .string($1.label), "webURL": webURL($1.url).map(Value.string) ?? .null] }
        return ["kind": "link", "message": .string(text), "hasPage": .bool(address != nil), "pageURL": address.map(Value.string) ?? .null,
                "title": .string(title), "subtitle": .string(subtitle), "initial": .string(initial), "links": .list(records)]
    }
}
