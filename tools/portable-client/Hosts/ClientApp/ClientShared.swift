import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

enum ClientSharedKind: String, CaseIterable {
    case media, files, links, music, voice

    var tag: MessageTags {
        switch self {
        case .media: return .photoOrVideo
        case .files: return .file
        case .links: return .webPage
        case .music: return .music
        case .voice: return .voiceOrInstantVideo
        }
    }
}

struct ClientSharedWindow: Equatable {
    static let probe = 3
    static let page = 60

    private(set) var limit = ClientSharedWindow.probe
    private(set) var hasMore = false
    private(set) var isFetching = true
    private var isWaiting = true

    mutating func grow() -> Bool {
        guard hasMore, !isFetching, !isWaiting else { return false }
        limit = limit < Self.page ? Self.page : limit + Self.page
        isWaiting = true
        return true
    }

    mutating func receive(count: Int, earlier: Bool, hole: Bool, loading: Bool) {
        isWaiting = false
        hasMore = earlier || hole
        isFetching = loading || (hole && count < limit)
    }
}

struct ClientSharedStill {
    let resource: ClientResource
    let stretch: Double
    let tiny: Data?

    init?(_ message: Message) {
        guard let found = message.media.lazy.compactMap(Self.pictured).first else { return nil }
        let long = Double(max(found.size.dimensions.width, found.size.dimensions.height)), short = Double(max(1, min(found.size.dimensions.width, found.size.dimensions.height)))
        let reference = MediaResourceReference.media(media: .message(message: MessageReference(message), media: found.media), resource: found.size.resource)
        resource = ClientResource(resource: found.size.resource, reference: reference, type: .image, peerId: message.id.peerId)
        (stretch, tiny) = (min(3, max(1, long / short)), found.tiny)
    }

    private static func pictured(_ media: Media) -> (media: Media, size: TelegramMediaImageRepresentation, tiny: Data?)? {
        switch media {
        case let image as TelegramMediaImage: return chosen(image.representations).map { (image, $0, image.immediateThumbnailData) }
        case let file as TelegramMediaFile: return chosen(file.previewRepresentations).map { (file, $0, file.immediateThumbnailData) }
        case let page as TelegramMediaWebpage:
            guard case let .Loaded(content) = page.content else { return nil }
            return content.image.flatMap(pictured) ?? content.file.flatMap(pictured)
        default: return nil
        }
    }

    static func chosen(_ sizes: [TelegramMediaImageRepresentation]) -> TelegramMediaImageRepresentation? {
        let sorted = sizes.sorted { $0.dimensions.width * $0.dimensions.height < $1.dimensions.width * $1.dimensions.height }
        return sorted.first { min($0.dimensions.width, $0.dimensions.height) >= 280 } ?? sorted.last
    }
}

enum ClientSharedRow {
    static func key(_ id: MessageId) -> String { "\(id.peerId.toInt64()).\(id.namespace).\(id.id)" }

    static func id(_ key: String) -> MessageId? {
        let parts = key.split(separator: ".", maxSplits: 3, omittingEmptySubsequences: false)
        guard parts.count == 3, let peer = Int64(parts[0]), let namespace = Int32(parts[1]), let id = Int32(parts[2]) else { return nil }
        return MessageId(peerId: PeerId(peer), namespace: namespace, id: id)
    }

    static func month(_ timestamp: Int32) -> Int {
        let date = Date(timeIntervalSince1970: Double(timestamp))
        return Int((Calendar.current.dateInterval(of: .month, for: date)?.start ?? date).timeIntervalSince1970)
    }

    static func links(_ message: Message) -> [String] {
        let text = message.text as NSString
        return (message.textEntitiesAttribute?.entities ?? []).compactMap { entity in
            let range = entity.range.clamped(to: 0 ..< text.length)
            switch entity.type {
            case let .TextUrl(url): return url
            case .Url, .Email: return range.isEmpty ? nil : text.substring(with: NSRange(location: range.lowerBound, length: range.count))
            default: return nil
            }
        }
    }

    static func host(_ link: String) -> String {
        let host = URL(string: link.contains("://") ? link : "https://" + link)?.host ?? link
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    static func value(_ message: Message, _ kind: ClientSharedKind, author: String, image: String, restricted: Bool = false) -> Value {
        var fields: [String: Value] = ["id": .string(key(message.id)), "messageId": .int(Int(message.id.id)), "timestamp": .int(Int(message.timestamp)), "month": .int(month(message.timestamp)), "image": .string(restricted ? "" : image)]
        if restricted {
            fields["restricted"] = true
            return .record(LoomRecord(fields))
        }
        func text(_ value: String?) -> Value { value.map { .string($0) } ?? .null }
        let file = message.media.lazy.compactMap { $0 as? TelegramMediaFile }.first
        switch kind {
        case .media: fields["seconds"] = file?.duration.map { .double($0) } ?? .null
        case .files:
            fields["name"] = .string(file?.fileName ?? "")
            fields["bytes"] = file?.size.map { .int(Int($0)) } ?? .null
        case .links:
            var page: TelegramMediaWebpageLoadedContent?
            for case let .Loaded(content) in message.media.lazy.compactMap({ ($0 as? TelegramMediaWebpage)?.content }) { page = page ?? content }
            let link = links(message).first ?? page?.url ?? "", body = page?.text ?? message.text
            fields["link"] = .string(link)
            fields["host"] = .string(host(link))
            fields["name"] = text(page?.title ?? page?.websiteName)
            fields["text"] = .string(body == link ? "" : String(body.prefix(300)))
        case .music:
            fields["fileName"] = text(file?.fileName)
            fields["size"] = file?.size.map { .int(Int($0)) } ?? .null
            fields["duration"] = file?.duration.map { .double($0) } ?? .null
            for case let .Audio(_, _, title, performer, _) in file?.attributes ?? [] { (fields["title"], fields["performer"]) = (text(title), text(performer)) }
        case .voice:
            fields["author"] = .string(author)
            fields["duration"] = file?.duration.map { .double($0) } ?? .null
        }
        return .record(LoomRecord(fields))
    }
}

final class ClientShared {
    private final class Tab {
        var window = ClientSharedWindow()
        var rows: [Value] = []
        var stills: [String: ClientSharedStill] = [:]
        var visible: [String: MessageId] = [:]
        var probed = false
        let view = MetaDisposable()

        deinit { view.dispose() }
    }

    private static let prefix = "client-shared:"

    private let account: Account
    private let peerId: PeerId
    private let labels: ClientLabels
    private let pictures: ClientPictures
    private let savedMedia: Bool
    private let changed: () -> Void
    private let tabs = Dictionary(uniqueKeysWithValues: ClientSharedKind.allCases.map { ($0, Tab()) })

    init(_ peerId: PeerId, account: Account, labels: ClientLabels, pictures: ClientPictures, savedMedia: Bool = false, changed: @escaping () -> Void) {
        (self.peerId, self.account, self.labels, self.pictures, self.savedMedia, self.changed) = (peerId, account, labels, pictures, savedMedia, changed)
        for kind in ClientSharedKind.allCases { load(kind) }
    }

    var kinds: [String] { ClientSharedKind.allCases.filter { tabs[$0]?.rows.isEmpty == false }.map(\.rawValue) }

    var isLoading: Bool { tabs.values.contains { !$0.probed } }

    func message(_ key: String, tab id: String) -> MessageId? {
        ClientSharedKind(rawValue: id).flatMap { tabs[$0]?.visible[key] }
    }

    func value(_ id: String) -> Value {
        guard let tab = ClientSharedKind(rawValue: id).flatMap({ tabs[$0] }) else { return .null }
        return ["rows": .list(tab.rows), "more": .bool(tab.window.hasMore), "loading": .bool(tab.window.isFetching)]
    }

    func open(_ id: String) { if ClientSharedKind(rawValue: id).flatMap({ tabs[$0] })?.window.limit == ClientSharedWindow.probe { more(id) } }

    func more(_ id: String) {
        guard let kind = ClientSharedKind(rawValue: id), tabs[kind]?.window.grow() == true else { return }
        load(kind)
    }

    private func load(_ kind: ClientSharedKind) {
        guard let tab = tabs[kind] else { return }
        let view = account.viewTracker.aroundMessageHistoryViewForLocation(.peer(peerId: peerId, threadId: nil), index: .upperBound, anchorIndex: .upperBound, count: tab.window.limit,
                                                                           ignoreRelatedChats: savedMedia, fixedCombinedReadStates: nil, tag: .tag(kind.tag))
        tab.view.set((view |> deliverOnMainQueue).start(next: { [weak self] in self?.receive($0.0, kind) }))
    }

    private func receive(_ view: MessageHistoryView, _ kind: ClientSharedKind) {
        guard let tab = tabs[kind] else { return }
        let messages = view.entries.reversed().map(\.message)
        tab.window.receive(count: messages.count, earlier: view.earlierId != nil, hole: view.holeEarlier, loading: view.isLoading)
        if !view.isLoading { tab.probed = true }
        if savedMedia || !view.isLoading || !messages.isEmpty {
            tab.stills.removeAll(keepingCapacity: true)
            tab.visible.removeAll(keepingCapacity: true)
            tab.rows = messages.compactMap { message in
                guard !savedMedia || message.id.peerId == peerId else { return nil }
                let key = ClientSharedRow.key(message.id)
                let restricted = savedMedia && (message.containsSecretMedia || ClientMedia.restricted(message) || message.attributes.contains {
                    $0 is RestrictedContentMessageAttribute || $0 is MediaSpoilerMessageAttribute
                } || (kind == .links && message.textEntitiesAttribute?.entities.contains { $0.type == .Spoiler } == true))
                if !restricted {
                    tab.stills[key] = ClientSharedStill(message)
                    if savedMedia { tab.visible[key] = message.id }
                }
                return ClientSharedRow.value(message, kind, author: restricted ? "" : labels.person(message.author), image: tab.stills[key] == nil ? "" : Self.prefix + key, restricted: restricted)
            }
        }
        changed()
    }

    func draw(_ name: String, _ canvas: Canvas, _ rect: CGRect, tab id: String? = nil) -> Bool {
        guard name.hasPrefix(Self.prefix) else { return false }
        let key = String(name.dropFirst(Self.prefix.count))
        let still: ClientSharedStill?
        if let id { still = ClientSharedKind(rawValue: id).flatMap { tabs[$0]?.stills[key] } }
        else { still = tabs.values.lazy.compactMap { $0.stills[key] }.first }
        let edge = Double(max(rect.width, rect.height)) * Screen.scale
        if let still, let image = pictures.image(still.resource, edge: edge * still.stretch) ?? still.tiny.flatMap(pictures.tiny), let whole = Self.cover(rect, image.size) {
            image.draw(canvas, rect, picture: whole)
        } else {
            canvas.fill(rect, Ink(0.5, 0.5, 0.5, 0.25))
        }
        return true
    }

    static func cover(_ rect: CGRect, _ size: CGSize) -> CGRect? {
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = max(rect.width / size.width, rect.height / size.height), width = size.width * scale, height = size.height * scale
        return CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)
    }
}
