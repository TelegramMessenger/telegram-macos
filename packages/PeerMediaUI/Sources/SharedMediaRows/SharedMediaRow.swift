import Foundation
import FoundationUtils
import LoomCore
import MessageTypes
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

    public static func covered(_ shown: (text: String, entities: [MessageTextEntity]), webpage: TelegramMediaWebpage?, firstPage: @autoclosure () -> TelegramMediaWebpage?) -> (text: String, links: [Link], webpage: TelegramMediaWebpage?) {
        let covers = shown.entities.filter { $0.type == .Spoiler }.map(\.range)
        guard !covers.isEmpty else { return (shown.text, links(shown), webpage) }
        let text = covers.reduce(shown.text) { $0.spoiler(NSRange($1)) }, open = shown.entities.filter { mark in !covers.contains(where: mark.range.overlaps) }
        let visible = resolveFormattedDateEntities(text, entities: open), visibleLinks = links(visible)
        let original = links(shown)
        if visibleLinks.count < original.count {
            guard case let .Loaded(page)? = firstPage()?.content, case let .Loaded(preview)? = webpage?.content,
                  page.url == preview.url else { return (visible.text, visibleLinks, nil) }
            let key = pageKey(page.url)
            let visibleCount = visibleLinks.filter { !$0.isEmail && pageKey($0.url) == key }.count
            if visibleCount == 0 || visibleCount != original.filter({ pageKey($0.url) == key }).count {
                return (visible.text, visibleLinks, nil)
            }
        }
        return (visible.text, visibleLinks, webpage)
    }

    public static func links(_ shown: (text: String, entities: [MessageTextEntity])) -> [Link] {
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

    private static func pageKey(_ url: String) -> String {
        let base = url.prefix { $0 != "#" }
        let lower = base.lowercased()
        let rest = lower.hasPrefix("http://") ? base.dropFirst(7) : lower.hasPrefix("https://") ? base.dropFirst(8) : base
        let end = rest.firstIndex { "/?".contains($0) } ?? rest.endIndex
        guard !rest[..<end].isEmpty, !rest[..<end].contains("@"), !rest[..<end].hasSuffix(":") else { return url }
        let tail = !rest[end...].contains("?") && rest[end...].hasSuffix("/") ? rest[end...].dropLast() : rest[end...]
        return rest[..<end].lowercased() + tail
    }

    static func host(_ url: String) -> String? {
        var host = URL(string: url)?.host
        let parts = url.prefix { !"/?#".contains($0) }.split(separator: ":", omittingEmptySubsequences: false)
        if host == nil, let name = parts.first, !name.isEmpty, !name.contains("@"), parts.count == 1 || (parts.count == 2 && name.contains(".") && Int(parts[1]) != nil) { host = String(name) }
        return host.map { $0.lowercased().hasPrefix("www.") ? String($0.dropFirst(4)) : $0 }
    }

    public static func hasInstantPage(_ webpage: TelegramMediaWebpage?) -> Bool {
        guard case let .Loaded(content)? = webpage?.content else { return false }
        return content.showsInstantViewMark
    }

    public func fields(_ file: TelegramMediaFile?, attributes: [EngineMessage.Attribute] = [], author: String = "") -> [String: Value] {
        guard let file else { return ["kind": "unsupported"] }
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
        case .link: return ["kind": "unsupported"]
        case .voice:
            fields["author"] = .string(author)
            fields["duration"] = file.duration.map(Value.double)
            fields["consumed"] = attributes.lazy.compactMap { $0 as? ConsumableContentMessageAttribute }.first.map { .bool($0.consumed) }
            fields["instantVideo"] = .bool(file.isInstantVideo)
        }
        return fields
    }

    public static func linkFields(_ row: (text: String, links: [Link], webpage: TelegramMediaWebpage?), webURL: (String) -> String? = { _ in nil }) -> [String: Value] {
        let (text, links, webpage) = row
        let page: TelegramMediaWebpageLoadedContent? = if case let .Loaded(content)? = webpage?.content { content } else { nil }
        let address = page?.url ?? links.first.flatMap { $0.isEmail ? nil : $0.url }
        let records: [Value] = links.enumerated().map { ["id": .int($0), "url": .string($1.url), "label": .string($1.label), "webURL": webURL($1.url).map(Value.string) ?? .null] }
        return ["kind": "link", "message": .string(text), "links": .list(records), "host": address.flatMap(host).map(Value.string) ?? .null,
                "hasPage": .bool(page != nil), "pageURL": (page?.url).map(Value.string) ?? .null, "site": page?.websiteName.map(Value.string) ?? .null,
                "pageTitle": page?.title.map(Value.string) ?? .null, "pageText": page?.text.map(Value.string) ?? .null]
    }
}
