import Foundation
import LoomCore

public final class LoomSuggestionCache<Item: Equatable, Payload> {
    private struct Snapshot {
        let item: Item
        let height: Double?
        let revision: Int64?
        let payload: Payload?
    }

    private var last: [String: Snapshot] = [:]
    public init() {}
    public func reset() { last.removeAll() }

    public func update(_ items: [Item], identity: (Item) -> String, height: (Item) -> Double?, revision: (Item) -> Int64?,
                       build: (Item, String, Double?, Int64?) -> Payload?, emit: (String, Item, Payload) -> Void) {
        var next = [String: Snapshot](minimumCapacity: items.count)
        var duplicates = [String: Int]()
        for item in items {
            let base = identity(item)
            var id = base
            while next[id] != nil {
                duplicates[base, default: 0] += 1
                id = base + "." + String(duplicates[base, default: 0])
            }
            let size = height(item)
            let previous = last[id].flatMap { $0.item == item ? $0 : nil }
            let row: Snapshot
            if let previous, previous.height == size {
                row = previous
            } else {
                let version = previous?.revision ?? revision(item)
                row = Snapshot(item: item, height: size, revision: version, payload: build(item, id, size, version))
            }
            next[id] = row
            if let payload = row.payload { emit(id, item, payload) }
        }
        last = next
    }
}

public final class LoomSuggestionViewport {
    private let runtime: LoomRule
    private var more: (() -> Void)?
    public var changed: (() -> Void)?

    public init(document: Document) { runtime = LoomRule(document: document, trust: .app) }

    public func prepare(offset: Value, overlap: Bool, continuation: Bool, more: (() -> Void)?) -> Bool {
        self.more = more
        return runtime.run("prepare", [offset, .bool(overlap), .bool(continuation)], reading: "resetTop")?.isTruthy == true
    }

    public func finish(offset: Value, heights: Value) {
        if runtime.run("finish", [offset, heights], reading: "notify")?.isTruthy == true { changed?() }
    }

    public func clear() {
        more = nil
        _ = runtime.handle("clear")
    }

    public func scroll(_ offset: Value, viewport: Value, paging: Bool, time: Double = ProcessInfo.processInfo.systemUptime) {
        guard runtime.handle("scrollChanged", [offset, .bool(paging), viewport, .double(time), .bool(more != nil)]) else { return }
        let notify = runtime.value(of: "notify")?.isTruthy == true
        if runtime.value(of: "requestPage")?.isTruthy == true { more?() }
        if notify { changed?() }
    }
}

public protocol LoomSuggestionTarget: AnyObject {
    func choose(_ id: String, completing: Bool, replacement: String) -> Bool
    func viewStickerSet(_ id: String)
}

extension LoomSuggestionTarget {
    public func bindSuggestions(_ libraries: LoomLibraries) {
        libraries.implementAction("ui.chooseSuggestion") { [weak self] args, call in
            var decoder = AppDataDecoder(args)
            guard args.count == 3, case let .string(id) = decoder.value(), case let .bool(complete) = decoder.value(),
                  case let .string(text) = decoder.value() else { return }
            if self?.choose(id, completing: complete, replacement: text) == true { call.send("slowModeTooltipShown", []) }
        }
        libraries.implementAction("app.openStickerSet") { [weak self] args, _ in
            if args.count == 1, case let .string(id)? = args.first { self?.viewStickerSet(id) }
        }
    }
}

public enum LoomSuggestion {
    case peer(String, String?, Bool, Bool, Bool)
    case message(String, String, Int?, Int, Double, Value)
    case shortcut(String, String, Value, Int)
    case replies
    case command(String, String)
    case hashtag(String)
    case quickHashtag(String, Bool, String?)
    case restricted(String)
    case switchPeer(String)
    case webView(String)
    case inline(String?, String?, String?, Bool, String?, String)
    case widget(String?, String, Int, Int, Double?, String)
    case emoji([String], [Value], Bool)
    case grid([Value], Double, Int?, Double)

    public static func emoji(media: String? = nil, tint: String? = nil, custom: String?, sticker: String?, premium: Bool) -> Value {
        var fields: [String: Value] = ["customText": custom.map(Value.string) ?? .null,
                                       "stickerText": sticker.map(Value.string) ?? .null, "requiresPremium": .bool(premium)]
        if let media { fields["media"] = .string(media) } else { fields["text"] = (custom ?? sticker).map(Value.string) ?? .null }
        if let tint { fields["tint"] = .string(tint) }
        return .record(fields)
    }

    public static func cell(revision: Int, width: Double, height: Double, gif: Bool = false, text: String? = nil,
                            set: Bool = false, animated: Bool? = nil, media: String? = nil) -> Value {
        let sticker = text.map(Value.string) ?? .null
        var fields: [String: Value] = ["revision": .string(String(revision)), "width": .double(width), "height": .double(height),
                                       "gif": .bool(gif), "stickerText": sticker, "hasSet": .bool(set),
                                       "sticker": animated.map { ["text": sticker, "animated": .bool($0)] } ?? .null]
        if let media { fields["media"] = .string(media) }
        return .record(fields)
    }

    public func record(_ id: String, avatar: String? = nil) -> Value {
        func row(_ kind: String, _ title: String? = "", _ detail: String = "", _ data: [String: Value] = [:]) -> Value {
            var fields = data
            fields["kind"] = .string(kind)
            fields["id"] = .string(id)
            fields["title"] = title.map(Value.string) ?? .null
            fields["detail"] = .string(detail)
            if let avatar { fields["avatar"] = .string(avatar) }
            return .record(fields)
        }
        switch self {
        case let .peer(title, username, scam, fake, verified):
            return row("peer", title, "", ["username": username.map(Value.string) ?? .null, "scam": .bool(scam), "fake": .bool(fake), "verified": .bool(verified)])
        case let .message(title, text, color, timestamp, difference, dates):
            return row("message", title, text, ["peerColorId": color.map(Value.int) ?? .null, "timestamp": .int(timestamp),
                "timeDifference": .double(difference), "now": .int(Int(Date().timeIntervalSince1970)), "dates": dates])
        case let .shortcut(name, text, spans, count):
            return row("shortcut", "", text, ["shortcut": .string(name), "previewSpans": spans, "totalCount": .int(count)])
        case .replies: return row("quickReplySettings")
        case let .command(text, detail): return row("command", "", detail, ["command": .string(text)])
        case let .hashtag(tag): return row("hashtag", "", "", ["hashtag": .string(tag)])
        case let .quickHashtag(tag, channel, name):
            return row("quickHashtag", "", "", ["hashtag": .string(tag), "channel": .bool(channel), "username": name.map(Value.string) ?? .null])
        case let .restricted(text): return row("restricted", text)
        case let .switchPeer(title): return row("switchPeer", title)
        case let .webView(title): return row("webView", title)
        case let .inline(title, description, fallback, audio, audioID, revision):
            return row("inlineResult", title, description ?? "", ["fallback": fallback.map(Value.string) ?? .null, "audio": .bool(audio),
                "audioID": audioID.map(Value.string) ?? .null, "revision": .string(revision)])
        case let .widget(title, caption, width, height, measured, revision):
            return row("widget", title ?? "", "", ["widgetCaption": .string(caption), "widgetRequestedWidth": .int(width),
                "widgetRequestedHeight": .int(height), "widgetReportedHeight": measured.map(Value.double) ?? .null, "revision": .string(revision)])
        case let .emoji(text, custom, first):
            return row("emoji", "", "", ["firstWord": .bool(first), "customEmoji": .list(custom), "plainEmoji": .list(text.map { ["text": .string($0)] })])
        case let .grid(cells, width, columns, scale):
            return row(columns == nil ? "mediaRow" : "stickerRow", "", "", ["cells": .list(cells), "gridWidth": .double(width),
                "columns": columns.map(Value.int) ?? .null, "gridScale": .double(scale)])
        }
    }
}
