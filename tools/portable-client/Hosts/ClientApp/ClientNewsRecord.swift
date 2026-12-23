import Foundation
import LoomCompiler
import LoomCore
import Postbox
import TelegramCore

struct ClientNewsRecord {
    private let screen: Screen
    private let labels: ClientLabels
    private let avatars: ClientAvatars
    private let media: ClientMedia
    private let geometry: LoomValuePlan

    init(app: ClientApp, screen: Screen, labels: ClientLabels, avatars: ClientAvatars, media: ClientMedia) throws {
        let options = try app.settings("news.row.measurement")
        guard let file = options.screen else { throw Failure("Missing News row measurement") }
        let document: Document
        if file.pathExtension == "loomb" {
            document = try Document(data: Data(contentsOf: file), limits: .bundled)
        } else {
            let prelude = try Prelude.cached(options.prelude)
            document = try LoomCompiler.compile(String(contentsOf: file, encoding: .utf8), prelude: prelude.text(), libraries: prelude.libraries)
        }
        guard let plan = LoomValuePlan(document: document, input: "metrics") else { throw Failure("Invalid News row measurement") }
        (self.screen, self.labels, self.avatars, self.media, geometry) = (screen, labels, avatars, media, plan)
        screen.draw { [weak screen] name, canvas, rect in
            media.draw(name, canvas, rect, on: screen) || avatars.draw(name, canvas, rect, on: screen)
        }
    }

    private func number(_ value: CGFloat) -> Value { .double(Double(value)) }

    private func size(_ text: String, _ font: CGFloat, weight: String = "regular") -> CGSize {
        screen.text([ClientRun(text: text, size: font, weight: weight, color: "text").span(screen)]).size
    }

    private func paragraphs(_ message: Message) -> [ClientParagraph] {
        let entities = message.textEntitiesAttribute?.entities ?? []
        let spoilers = entities.filter { $0.type == .Spoiler }
        var hidePreview = false
        let visible = entities.filter { entity in
            if entity.type == .BotCommand || entity.type == .Hashtag { return false }
            guard spoilers.contains(where: { $0.range.overlaps(entity.range) }) else { return true }
            switch entity.type {
            case .Url, .TextUrl:
                hidePreview = true
                return false
            case .Mention, .TextMention, .Email, .CustomEmoji: return false
            default: return true
            }
        }
        guard !hidePreview, message.media.first is TelegramMediaWebpage else { return ClientParagraph.read(message.text, visible, side: "incoming") }
        if visible.count == entities.count { return ClientParagraph.read(message, side: "incoming", allowsLinks: true) }
        let attributes = message.attributes.filter { !($0 is TextEntitiesMessageAttribute) } + [TextEntitiesMessageAttribute(entities: visible)]
        return ClientParagraph.read(message.withUpdatedAttributes(attributes), side: "incoming", allowsLinks: true)
    }

    private func spans(_ message: Message, fallback: String, expanded: Bool) -> Value {
        let size: CGFloat = expanded ? 15 : 13
        if message.containsSecretMedia || message.text.isEmpty || !expanded {
            let text = message.containsSecretMedia || message.text.isEmpty ? fallback : labels.veiled(message)
            return text.isEmpty ? [] : [["text": .string(text), "size": number(size)]]
        }
        var result: [Value] = []
        for paragraph in paragraphs(message) {
            if !result.isEmpty { result.append(["text": "\n", "size": number(size)]) }
            for var run in paragraph.runs {
                run.size = size
                if run.spoiler {
                    run.link = ""
                    run.image = ""
                    run.text = labels.veiled(run.text, [MessageTextEntity(range: 0 ..< run.text.utf16.count, type: .Spoiler)])
                } else if run.image.hasPrefix(ClientMedia.emoji),
                          let id = Int64(run.image.dropFirst(ClientMedia.emoji.count).prefix { $0 != ":" }) {
                    _ = media.custom(id, message)
                }
                run.color = run.link.isEmpty ? "text" : "accent"
                result.append(run.value(run.image.isEmpty ? run.text : ClientRun.object))
            }
        }
        return .list(result)
    }

    private func file(_ item: ClientItem, id: Int) -> Value {
        ["id": .int(id), "isVoice": .bool(item.kind == .voice), "isMusic": .bool(item.kind == .music),
         "duration": .int(Int(item.duration)), "sizeText": .string(item.bytes > 0 ? labels.bytes(item.bytes) : ""),
         "fileName": .string(item.fileName), "title": .string(item.title), "performer": .string(item.performer),
         "thumb": "", "progress": -1]
    }

    func items(_ post: ClientNews.Post) -> [ClientItem] {
        post.messages.compactMap { part -> ClientItem? in
            guard !part.media.isEmpty, !part.containsSecretMedia, part.paidContent == nil,
                  !part.attributes.contains(where: { $0 is MediaSpoilerMessageAttribute }) else { return nil }
            return media.item(part)
        }
    }

    func row(_ post: ClientNews.Post, key: Int, width: CGFloat, expanded: Bool, reactions: Value = .null) -> Value {
        let message = post.body, channel = post.channel
        let name = labels.title(channel), preview = labels.preview(message)
        let status = channel.isScam ? "scam" : channel.isFake ? "fake" : channel.isVerified ? "verified" : ""
        let items = items(post)
        let gallery = items.filter { $0.kind == .photo || $0.kind == .video }
        let files = items.filter(\.isCard).prefix(10).enumerated().map { file($0.element, id: $0.offset) }
        let text = spans(message, fallback: gallery.isEmpty && files.isEmpty ? preview : "", expanded: expanded)
        var row: [String: Value] = [
            "key": .int(key), "identity": .string(post.key), "kind": "post", "mode": expanded ? "expanded" : "compact", "reader": true,
            "name": .string(name), "avatar": .string(avatars.name(channel)), "date": .int(Int(message.timestamp)), "timeDate": .int(Int(post.date)),
            "label": .string(name), "value": .string(preview), "statusKind": .string(status), "statusW": 16, "statusH": 16,
            "width": number(width), "quiet": true, "active": false, "fading": false, "switches": 0, "swipes": false,
        ]
        if expanded {
            let column = max(30, min(660, width - 74))
            let header = number(size("Wg", 15, weight: "semibold").height.rounded(.up))
            let height = screen.type.loomSpanTextSize(text, style: Style(), maxWidth: column, lineLimit: nil)?.size.height ?? 0
            let body: Value = height > 0 ? number(height + 8) : .null
            let sizes: [Value] = gallery.map { ["w": number($0.size.width), "h": number($0.size.height)] }
            let chips = (reactions.fields?["chips"]?.asList ?? []).map { chip -> Value in
                var fields = chip.fields ?? [:]
                fields["w"] = number((size(fields["count"]?.asString ?? "", 13).width + 46).rounded(.up))
                return .record(LoomRecord(fields))
            }
            let reactionHeight = chips.isEmpty ? Value.null : geometry.evaluate([
                "kind": "reactions", "width": number(column), "chips": .list(chips.map { $0.fields?["w"] ?? 0 }),
            ])
            let layout = geometry.evaluate([
                "kind": "expanded", "column": number(column), "reader": true, "header": header, "body": body, "fullBody": body,
                "media": .list(sizes), "files": .int(files.count), "reactions": reactionHeight, "more": false, "inline": false,
            ]).fields ?? [:]
            var detail: [String: Value] = [
                "nameH": header, "columnW": number(column), "statusW": 16, "avatarX": 0, "hasMore": false,
                "username": channel.addressName.map(Value.string) ?? .null, "bar": ["motion": false],
            ]
            if height > 0 {
                detail["body"] = ["s": text, "tx": 0, "ty": 4, "w": number(column), "h": body, "y": layout["bodyY"] ?? 0]
            }
            if !files.isEmpty { detail["files"] = ["y": layout["filesY"] ?? 0, "rows": .list(files)] }
            if !chips.isEmpty, var fields = reactions.fields {
                fields["chips"] = .list(chips)
                fields["y"] = layout["reactionsY"]
                detail["reactions"] = .record(LoomRecord(fields))
            }
            let views = message.attributes.lazy.compactMap { ($0 as? ViewCountMessageAttribute)?.count }.first
            detail["actions"] = ["y": layout["actionsY"] ?? 0, "views": views.map { .int(Int($0)) } ?? .null]
            addGallery(gallery, key: key, width: width, layout: layout, to: &detail)
            row["height"] = layout["height"]
            row["x"] = .record(LoomRecord(detail))
        } else {
            compact(text, width: width, thumbnail: gallery.first, files: files, in: &row)
        }
        return .record(LoomRecord(row))
    }

    private func addGallery(_ gallery: [ClientItem], key: Int, width: CGFloat, layout: [String: Value], to detail: inout [String: Value]) {
        let grid = layout["gallery"]?.fields ?? [:], isGrid = grid["grid"]?.isTruthy == true
        let mediaWidth = CGFloat(grid["width"]?.asDouble ?? 0)
        detail["grid"] = .bool(isGrid)
        detail["gridW"] = number(mediaWidth)
        detail["galleryW"] = number(isGrid ? mediaWidth : max(width, mediaWidth + 74))
        detail["galleryH"] = grid["height"]
        detail["galleryY"] = layout["galleryY"]
        detail["tiles"] = .list(zip(gallery, grid["tiles"]?.asList ?? []).enumerated().map { index, pair in
            let (item, tile) = pair
            var fields = tile.fields ?? [:]
            if !isGrid {
                fields["x"] = .double((fields["x"]?.asDouble ?? 0) + 60)
                fields["y"] = nil
            }
            fields["id"] = .int(index)
            fields["match"] = .string("news_tile_\(key)_\(index)")
            fields["image"] = .string(item.name)
            fields["protected"] = .bool(item.isGuarded)
            fields["duration"] = .string(item.kind == .video ? labels.length(item.duration) : "")
            fields["mediaKind"] = item.kind == .video ? "video" : "photo"
            return .record(LoomRecord(fields))
        })
    }

    private func compact(_ text: Value, width: CGFloat, thumbnail: ClientItem?, files: [Value], in row: inout [String: Value]) {
        let line = size("Wg", 13, weight: "medium").height.rounded(.up), header = number(max(18, line))
        let layout = geometry.evaluate(["kind": "compactMetrics", "header": header, "line": number(line), "tokens": [:]])
        let metrics = layout.fields
        let reserve = thumbnail == nil ? 0 : metrics?["reserve"]?.asDouble ?? 0
        let available = max(30, width - CGFloat(2 * (metrics?["inset"]?.asDouble ?? 14) + reserve))
        let lines = thumbnail == nil ? 3 : metrics?["lines"]?.asInt ?? 3
        let height = screen.type.loomSpanTextSize(text, style: Style(), maxWidth: available, lineLimit: lines)?.size.height ?? 0
        row["header"] = header
        row["compact"] = layout
        row["text"] = text
        row["fontSize"] = 13
        row["files"] = .list(files)
        row["thumb"] = .string(thumbnail?.name ?? "")
        row["thumbDuration"] = .string(thumbnail?.kind == .video ? labels.length(thumbnail?.duration ?? 0) : "")
        row["thumbProtected"] = .bool(thumbnail?.isGuarded == true)
        row["thumbKind"] = thumbnail?.kind == .video ? "video" : "photo"
        row["height"] = geometry.evaluate(["header": header, "body": height > 0 ? number(height) : .null,
                                           "thumbnail": .bool(thumbnail != nil), "file": .bool(!files.isEmpty), "layout": layout])
    }
}
