import AlbumGeometry
import ChatPollRules
import ClientDownloads
import Foundation
import LoomCore
import Postbox
import Strings
import TelegramCore
import TelegramEngineBackend

struct ClientRegion {
    enum Action {
        case call
        case message(MessageId)
        case peer(PeerId)
        case topic(Int64)
        case play(ClientItem)
        case press(ClientItem)
        case todo(Int)
        case vote(MessageId, Data)
        case submit(MessageId)
        case button(MessageId, ReplyMarkupButton)
    }

    let frame: CGRect
    let action: Action
}

struct ClientAlbum {
    let first: MessageHistoryEntry
    let last: MessageHistoryEntry
    let caption: MessageHistoryEntry
    let items: [ClientItem]
    let failed: Bool
    let sending: Bool

    init?(_ entries: ArraySlice<MessageHistoryEntry>, media: ClientMedia) {
        guard entries.count > 1, let first = entries.first, let last = entries.last else { return nil }
        let captions = entries.filter { !$0.message.text.isEmpty }
        guard captions.count <= 1 else { return nil }
        let items = entries.compactMap { media.item($0.message) }
        guard items.count == entries.count, items.allSatisfy({ $0.kind == .photo || $0.kind == .video }) else { return nil }
        self.first = first
        self.last = last
        self.caption = captions.first ?? first
        self.items = items
        failed = entries.contains { $0.message.flags.contains(.Failed) }
        sending = entries.contains { $0.message.flags.contains(.Unsent) || $0.message.flags.contains(.Sending) }
    }

    func grid(width: CGFloat, scale: CGFloat) -> ChatAlbumGrid {
        ChatAlbumGrid(sizes: items.map(\.size), maxSize: CGSize(width: width, height: width), spacing: 2, minWidth: width, scale: scale)
    }
}

struct ClientRow {
    let key: Int
    let data: Value
    let height: CGFloat
    var regions: [ClientRegion] = []
    var todo: ClientTodo?
    var file: ClientItem?
    var uploads: [MessageId] = []
    var tiles: [(frame: CGRect, id: MessageId)] = []
    var actions: [(title: String, action: ClientRegion.Action)] = []
    var bottom: CGFloat = 0
    var isOwn = false
    var selectable: [MessageId] = []

    func tile(at point: CGPoint) -> MessageId? {
        if let hit = tiles.first(where: { $0.frame.contains(point) }) { return hit.id }
        guard tiles.reduce(CGRect.null, { $0.union($1.frame) }).contains(point) else { return nil }
        return tiles.first { $0.frame.insetBy(dx: -20, dy: 0).contains(point) }?.id
    }
}

struct ClientBubble {
    static let gap: CGFloat = 5
    private static let names = ["Red", "Orange", "Violet", "Green", "Cyan", "LightBlue", "Blue"]

    let screen: Screen
    let labels: ClientLabels
    let account: PeerId
    let width: CGFloat
    let media: ClientMedia
    let avatars: ClientAvatars
    var hidesIncomingLinks = false
    var votes: [MessageId: ChatPollRules.Vote] = [:]
    var textSize: CGFloat = 13

    static func color(_ peer: Peer?) -> String {
        var index = Int(abs(peer?.id.id._internalGetInt64Value() ?? 0) % 7)
        if case let .preset(color)? = peer?.nameColor { index = abs(Int(color.rawValue)) }
        return "palette.groupPeerName" + names[index % names.count]
    }

    static func quoteColor(_ author: Peer?, incoming: Bool, side: String) -> String {
        incoming && author != nil ? color(author) : "palette.chatReplyTitle" + side
    }

    private func number(_ value: CGFloat) -> Value { .double(Double(value)) }

    private func placed(_ frame: CGRect, _ fields: [String: Value]) -> Value {
        .record(LoomRecord(fields.merging(["x": number(frame.minX), "y": number(frame.minY), "w": number(frame.width), "h": number(frame.height)]) { $1 }))
    }

    private func size(_ run: ClientRun, _ limit: CGFloat = .infinity) -> CGSize { screen.text([run.span(screen)], width: Double(limit)).size }

    func service(_ event: ClientEvent, key: Int, kind: String) -> ClientRow {
        let plain = ClientRun(text: event.text, size: 12, weight: "medium", color: "#ffffff")
        var paragraph = ClientParagraph(runs: [plain])
        if let icon = event.icon {
            let runs = event.text.components(separatedBy: ClientRun.object).flatMap { part in [(part, ""), (ClientRun.object, ClientMedia.emoji + String(icon))] }.dropLast()
            paragraph.runs = runs.filter { !$0.0.isEmpty }.map { ClientRun(text: $0, size: plain.size, weight: plain.weight, image: $1, color: plain.color) }
        } else if !event.links.isEmpty {
            let edges = Set(event.links.flatMap { [$0.words.lowerBound, $0.words.upperBound] } + [event.text.startIndex, event.text.endIndex]).sorted()
            paragraph.runs = zip(edges, edges.dropFirst()).map { start, end in
                ClientRun(text: String(event.text[start ..< end]), size: plain.size, weight: plain.weight, link: event.links.first { $0.words.contains(start) }?.target ?? "", color: plain.color)
            }
        }
        let block = paragraph.measure(screen, max(80, width - 60))
        let plate = CGRect(x: ((width - block.size.width - 18) / 2).rounded(), y: 4, width: ceil(block.size.width) + 18, height: ceil(block.size.height) + 7)
        return ClientRow(key: key, data: ["svc": true, "kind": .string(kind), "label": .string(event.line), "layers": [
            placed(plate, ["k": "fill.0", "t": "fill", "c": .string(Self.plate), "r": number(min(11, plate.height / 2))]),
            ["k": "text.0", "t": "text", "x": number(plate.minX + 9), "y": number(plate.minY + 3), "s": paragraph.spans(block)],
        ]], height: plate.maxY + 4)
    }

    func unread(key: Int) -> ClientRow {
        let text = ClientRun(text: labels.text("Messages.UnreadMark"), color: "grayText"), plate = CGRect(x: 0, y: 4, width: width, height: 24), size = size(text)
        return ClientRow(key: key, data: ["svc": true, "kind": "unread", "label": .string(text.text), "layers": [
            placed(plate, ["k": "fill.0", "t": "fill", "c": "background@0.85", "r": 0]),
            ["k": "label", "t": "label", "font": 13, "c": "grayText", "x": number(((width - size.width) / 2).rounded()), "y": number(plate.minY + ((24 - size.height) / 2).rounded())],
        ]], height: 32)
    }

    func topic(_ message: Message, key: Int) -> ClientRow? {
        guard let id = message.threadId, let info = message.associatedThreadInfo, let sizes = labels.events.separatorSize(width: width),
              let height = sizes["height"]?.asDouble.map({ CGFloat($0) }), let limit = sizes["text"]?.asDouble else { return nil }
        let title = shortened(ClientRun(text: info.title, size: 13, weight: "medium", color: "#ffffff"), CGFloat(limit), keeping: 0), text = size(title)
        let facts: [String: Value] = ["w": number(width), "h": number(height), "text": ["w": number(ceil(text.width)), "h": number(ceil(text.height))], "topic": true, "vertical": false, "dark": false, "allowsBlur": false]
        guard let plan = labels.events.topic(facts), let origin = plan["text"]?.asList, origin.count == 2, let line = Self.frame(plan["line"]), let back = Self.frame(plan["background"]),
              let icon = Self.frame(plan["icon"]), let chevron = Self.frame(plan["chevron"]) else { return nil }
        let image = ClientTopicIcon.plain(id, EngineMessageHistoryThread.Info(title: info.title, icon: info.icon, iconColor: info.iconColor))
        return ClientRow(key: key, data: ["svc": true, "kind": "topic", "label": .string(info.title), "layers": [
            placed(line, ["k": "line", "t": "separatorLine", "c": .string(Self.plate)]),
            placed(back, ["k": "back", "t": "topicBackdrop", "s": ["style": plan["style"] ?? "fill", "material": plan["material"] ?? .null, "serviceColor": .string(Self.plate)]]),
            ["k": "title", "t": "text", "x": origin[0], "y": origin[1], "s": [title.value(title.text)]],
            placed(chevron, ["k": "chevron", "t": "img", "s": "theme:Icon_Affiliate_Chevron:#ffffff99"]),
            placed(icon, ["k": "icon", "t": "topicIcon", "s": ["image": .string(image)]]),
        ]], height: height, regions: [ClientRegion(frame: CGRect(x: 0, y: 0, width: width, height: height), action: .topic(id))])
    }

    private static func frame(_ value: Value?) -> CGRect? {
        guard let parts = value?.asList?.compactMap(\.asDouble), parts.count == 4 else { return nil }
        return CGRect(x: parts[0], y: parts[1], width: parts[2], height: parts[3])
    }

    private static let plate = "#00000033"

    func joins(_ message: Message, _ other: Message?) -> Bool {
        guard let other, !ClientTopics.separates(message, after: other), !ClientTopics.separates(other, after: message), ClientCallCard.handles(other) || labels.service(other) == nil, other.author?.id == message.author?.id, abs(other.timestamp - message.timestamp) < 600 else { return false }
        return Calendar.current.isDate(Date(timeIntervalSince1970: Double(other.timestamp)), inSameDayAs: Date(timeIntervalSince1970: Double(message.timestamp)))
    }

    func inAlbum(_ first: MessageHistoryEntry, _ other: MessageHistoryEntry) -> Bool {
        let a = first.message, b = other.message
        if let group = a.groupInfo {
            guard b.groupInfo == group else { return false }
        } else {
            guard b.groupInfo == nil, let key = a.groupingKey, b.groupingKey == key else { return false }
        }
        return a.id.peerId == b.id.peerId && a.threadId == b.threadId && a.effectivelyIncoming(account) == b.effectivelyIncoming(account)
            && !a.containsSecretMedia && !b.containsSecretMedia && joins(a, b)
    }

    func row(_ entry: MessageHistoryEntry, previous: Message?, next: Message?, album: ClientAlbum? = nil) -> ClientRow {
        let message = entry.message, incoming = message.effectivelyIncoming(account), side = incoming ? "incoming" : "outgoing"
        let grouped = incoming && labels.isGroup(message.peers[message.id.peerId]), joined = joins(album?.last.message ?? message, next)
        let poll = message.media.lazy.compactMap { $0 as? TelegramMediaPoll }.first.map { ChatPollRules($0, vote: votes[message.id] ?? ChatPollRules.Vote()) }
        let left: CGFloat = grouped ? 48 : 10, limit = max(120, min(width - left - 90, poll == nil ? 480 : 290))
        var regions: [ClientRegion] = [], parts: [(run: ClientRun, y: CGFloat)] = [], top: CGFloat = 9, wide: CGFloat = 0, chipsTop: CGFloat = 0

        func headline(_ run: ClientRun) {
            parts.append((run, top))
            wide = max(wide, min(ceil(size(run).width), limit))
            top += 18
        }
        if grouped, !joins(album?.first.message ?? message, previous) { headline(ClientRun(text: labels.person(message.author), weight: "medium", color: Self.color(message.author))) }
        if let forward = message.forwardInfo {
            let name = forward.source.map(labels.person) ?? forward.author.map(labels.person) ?? forward.authorSignature ?? labels.text("Peer.DeletedUser")
            headline(ClientRun(text: labels.text("Chat.Bubbles.ForwardedFrom_New", name), color: incoming ? "palette.linkBubble_incoming" : "palette.linkBubble_outgoing"))
        }
        let reply = replied(album?.first.message ?? message, incoming: incoming)
        if let reply { wide = max(wide, min(ceil(max(size(reply.title).width, size(reply.excerpt).width)) + 20, limit)) }
        let replyTop = top
        if reply != nil { top += 44 }

        var item = album?.items.first ?? media.item(message)
        if let item, item.isFloating {
            return floating(entry, item, left: left, avatar: grouped && !joined, bottom: joined ? 1 : Self.gap, reply: reply, replyWidth: wide)
        }
        let isPicture = item.map { !$0.isCard } ?? false
        let grid = album.map { $0.grid(width: limit + 12, scale: CGFloat(Screen.scale)) }
        if isPicture && grid == nil { item?.shrink(to: limit + 12) }
        let itemTop = !isPicture ? top : parts.isEmpty && reply == nil ? 6 : top - 1
        let card = item.flatMap { $0.kind == .file ? self.card($0, side: side, limit: limit) : nil }
        if let item {
            let size = grid?.size ?? item.size
            wide = max(wide, isPicture ? size.width - 12 : card?.width ?? size.width)
            top = itemTop + size.height + 6
        }

        var call = ClientCallCard(message, labels.events, incoming: incoming)
        let callTop = top
        if let card = call {
            call?.title = shortened(card.title, limit - card.textX, keeping: 0)
            call?.subtitle = shortened(card.subtitle, limit - card.subtitleX, keeping: 0)
            top += card.height
        }

        let entities = message.textEntitiesAttribute?.entities ?? []
        for case let .CustomEmoji(_, id) in entities.map(\.type) { media.custom(id, message) }
        let allowsLinks = !incoming || !hidesIncomingLinks
        let todo = item == nil ? ClientTodo(message) : nil
        var paragraphs = todo?.paragraphs(labels, message: message, side: side) ?? ClientParagraph.read(message, side: side, allowsLinks: allowsLinks)
        let label = item != nil || todo != nil || poll != nil || call != nil ? nil : labels.media(message) ?? (paragraphs.isEmpty && message.text.isEmpty ? labels.text("ChatList.UnsupportedMessage") : nil)
        if let label { paragraphs.insert(ClientParagraph.media(label, message: message, side: side, allowsLinks: allowsLinks), at: 0) }
        if textSize != 13 {
            for index in paragraphs.indices {
                for run in paragraphs[index].runs.indices where paragraphs[index].runs[run].size == 13 { paragraphs[index].runs[run].size = textSize }
            }
        }
        func task(_ index: Int) -> ClientTodo.Item? {
            guard let todo, todo.items.indices.contains(index - 2) else { return nil }
            return todo.items[index - 2]
        }
        if let poll { paragraphs = heading(poll, side: side) + paragraphs + explanation(poll, side: side) }
        let blocks = paragraphs.enumerated().map { index, part in part.measure(screen, task(index) == nil && part.kind == .plain ? limit : limit - 24) }

        let stamp = ClientRun(text: labels.clock(message.timestamp), size: 11, color: "palette.grayTextBubble_" + side), clock = ceil(size(stamp).width)
        let edited = message.attributes.contains { ($0 as? EditedMessageAttribute)?.isHidden == false }
        let edit = ClientRun(text: labels.text("Chat.Message.edited"), size: 11, color: stamp.color), editWidth = edited ? ceil(size(edit).width) + 4 : 0
        let failed = album?.failed ?? message.flags.contains(.Failed)
        let sending = album?.sending ?? (message.flags.contains(.Unsent) || message.flags.contains(.Sending))
        let meta = clock + editWidth + (incoming ? 0 : 20), last = call.map { $0.subtitleX + size($0.subtitle).width } ?? (paragraphs.last?.kind == .plain ? CGFloat(blocks.last?.widths.last ?? 0) : limit)
        let ballot = poll.map { self.ballot($0, side: side, limit: limit, room: meta + 12) }
        let chips = self.chips(message, side: side, limit: isPicture ? max(wide, 120) : limit), hasTail = call != nil || !paragraphs.isEmpty || chips != nil
        let dateGap = call != nil && chips == nil ? ClientCallCard.dateGap : 12
        let line = chips.map(\.line) ?? ballot.map(\.line) ?? last, fits = hasTail && line + dateGap + meta <= limit
        let keyboard = ClientKeyboard.inline(message)
        for buttons in keyboard {
            let widest = buttons.map { ceil(size(Self.title($0.title)).width) + 28 }.max() ?? 0
            wide = max(wide, min(CGFloat(buttons.count) * (widest + ClientKeyboard.gap) - 20, limit))
        }
        wide = max(wide, ballot?.width ?? 0, chips?.size.width ?? 0)
        for (index, block) in blocks.enumerated() {
            wide = max(wide, block.size.width + (task(index) == nil && paragraphs[index].kind == .plain ? 0 : 24))
        }
        if let card, paragraphs.isEmpty { wide = max(wide, card.line + 12 + meta) }
        if let call { wide = max(wide, call.textX + size(call.title).width, last) }
        let content = ceil(max(wide, fits ? line + dateGap + meta : meta)), origin = incoming ? left : width - content - 36, x = origin + (incoming ? 16 : 10), end = x + content

        var boxes: [Value] = [], texts: [Value] = [], checks: [Value] = []
        for (index, (paragraph, block)) in zip(paragraphs, blocks).enumerated() {
            let boxed = paragraph.kind != .plain, height = ceil(block.size.height)
            let option = task(index), inset: CGFloat = option != nil ? 24 : boxed ? 10 : 0
            let rowHeight = option != nil ? max(height, 18) + 10 : height + (boxed ? 6 : 0)
            if let option {
                let area = CGRect(x: x, y: top, width: content, height: rowHeight)
                let circle = CGRect(x: x, y: area.midY.rounded() - 9, width: 18, height: 18)
                if option.checked {
                    checks.append(placed(circle, ["n": "client.done"]))
                } else {
                    boxes.append(placed(circle, ["r": 9, "c": .string("palette.grayTextBubble_" + side)]))
                    boxes.append(placed(circle.insetBy(dx: 1.5, dy: 1.5), ["r": 7.5, "c": .string("palette.bubbleBackground_" + side)]))
                }
                regions.append(ClientRegion(frame: area, action: .todo(index - 2)))
            } else if boxed {
                let ink: Value = .string(paragraph.kind == .quote ? Self.quoteColor(message.forwardInfo.map(\.author) ?? message.author, incoming: incoming, side: "Bubble_" + side) : "palette." + (paragraph.kind == .code ? "webPreviewActivityBubble_" : "linkBubble_") + side), frame = CGRect(x: x, y: top, width: content, height: height + 6)
                boxes.append(placed(frame, ["r": 5, "c": .string("\(ink.asString ?? "")@0.1"), "bar": placed(CGRect(x: 0, y: 0, width: 3, height: frame.height), ["c": ink])]))
            }
            texts.append(["k": .string("p\(index)"), "s": paragraph.spans(block), "x": number(x + inset), "y": number(top + ((rowHeight - height) / 2).rounded()), "f": ["block": .string("p\(index)")]])
            top += rowHeight + (index + 1 < paragraphs.count ? 4 : 0)
        }
        var elements: [Value] = [], actions: [(title: String, action: ClientRegion.Action)] = []
        if let call {
            for (key, run, place) in [("ct", call.title, CGPoint(x: call.textX, y: 0)), ("cs", call.subtitle, CGPoint(x: call.subtitleX, y: size(call.title).height.rounded(.up) + call.lineGap))] {
                texts.append(["k": .string(key), "s": [run.value(run.text)], "x": number(x + place.x), "y": number(callTop + place.y), "f": ["block": .string(key)]])
            }
            checks += call.marks.map { placed($0.frame.offsetBy(dx: x, dy: callTop), ["n": .string($0.name)]) }
            if call.canCall { regions.append(ClientRegion(frame: CGRect(x: x, y: callTop, width: content, height: call.height), action: .call)) }
        }
        if let poll, let ballot {
            top += 4
            for (index, (option, block)) in zip(poll.options, ballot.names).enumerated() {
                let height = max(Self.option, ceil(block.1.size.height) + 14), place = CGRect(x: x, y: top, width: content, height: height), name = top + ((height - ceil(block.1.size.height)) / 2).rounded()
                elements.append(bar(option, index: index, poll: poll, in: place, side: side))
                if let percent = option.percent {
                    let run = Self.percent(percent, side: side)
                    texts.append(["k": .string("v\(index)"), "s": [run.value(run.text)], "x": number(x + Self.lead - 6 - ceil(size(run).width)), "y": number(name + 1), "f": ["block": .string("v\(index)")]])
                }
                texts.append(["k": .string("o\(index)"), "s": block.0.spans(block.1), "x": number(x + Self.lead), "y": number(name), "f": ["block": .string("o\(index)")]])
                regions.append(ClientRegion(frame: place, action: .vote(message.id, option.id)))
                actions.append((option.text, .vote(message.id, option.id)))
                top += height
            }
            let footer = ballot.footer, width = ceil(size(footer).width)
            top += 7
            texts.append(["k": "total", "s": [footer.value(footer.text)], "x": number(x + ((content - width) / 2).rounded()), "y": number(top), "f": ["block": "total"]])
            if poll.collectsAnswers || poll.showsVoters {
                regions.append(ClientRegion(frame: CGRect(x: x, y: top - 6, width: content, height: 28), action: .submit(message.id)))
                if poll.canSend || poll.showsVoters { actions.append((footer.text, .submit(message.id))) }
            }
            top += 16
        }
        if let chips {
            if call != nil || !paragraphs.isEmpty { top += 6 }
            chipsTop = top
            top += chips.size.height
        }
        func tileFrame(_ tile: ChatAlbumGrid.Cell) -> CGRect { tile.layoutFrame.offsetBy(dx: x - 6, dy: itemTop) }
        func ring(_ item: ClientItem, _ place: CGRect) -> CGRect {
            let side: CGFloat = album != nil && item.kind == .video ? min(30, place.width, place.height) : 48
            return CGRect(x: place.midX - side / 2, y: place.midY - side / 2, width: side, height: side)
        }
        let pill = CGRect(x: end - meta - 8, y: top - 28, width: meta + 12, height: 18)
        var over = isPicture && !hasTail
        if over, let album, let grid {
            over = !zip(album.items, grid.cells).contains { item, tile in
                item.kind == .video && pill.intersects(ring(item, tileFrame(tile)))
            }
        }
        let metaY: CGFloat
        if isPicture && !hasTail {
            metaY = over ? pill.minY + 2 : top
        } else {
            metaY = fits ? top - (chips == nil ? 13 : 15) : !hasTail ? top - (item == nil ? 2 : 14) : top + 2
        }
        let frame = CGRect(x: origin, y: 2, width: content + 26, height: over ? top - 4 : metaY + 22)
        let fill: [String: Value] = [
            "assetScale": 2, "direct": true, "fm": .string(screen.hex("palette.bubbleBackground_" + side)), "mask": .string(incoming ? "bubble.in" : "bubble.out"), "slice": "slice 18 20 18 20", "tf": [:], "hb": true,
        ]
        var data = placed(frame, fill).fields ?? [:]
        data["boxes"] = .list(boxes)
        if !checks.isEmpty { data["marks"] = .list(checks) }
        let sent = incoming ? [] : marks(end: over ? end - 2 : end, y: metaY + 1, failed: failed, sending: sending, read: album?.last.isRead ?? entry.isRead, ink: over ? "#ffffff" : "")
        let panel = CGRect(x: frame.minX + (incoming ? 6 : 0), y: frame.maxY + 4, width: frame.width - 6, height: ClientKeyboard.height(keyboard.count))
        let keys = ClientKeyboard.keys(keyboard, in: panel), buttons = keys.enumerated().map { self.button($1, index: $0, of: keys) }, titles = keys.map { key -> Value in
            let run = caption(key)
            return [run.value(run.text)]
        }
        for key in keys where ClientKeyboard.works(key.button.action) {
            regions.append(ClientRegion(frame: key.frame, action: .button(message.id, key.button)))
            actions.append((key.title, .button(message.id, key.button)))
        }
        var uploads: [MessageId] = [], tiles: [(frame: CGRect, id: MessageId)] = []
        if let item {
            let base = data.filter { $0.key != "boxes" }, shift: CGFloat = over ? 2 : 0
            var stamps: [(String, ClientRun, CGFloat)] = [("time", stamp, end - meta + editWidth - shift)]
            if edited { stamps.append(("edit", edit, end - meta - shift)) }
            texts += stamps.map { key, run, x in
                var run = run
                if over { run.color = "#ffffff" }
                return ["k": .string(key), "s": [run.value(run.text)], "x": number(x), "y": number(metaY - run.rise(screen))]
            }
            data = ["boxes": .list(boxes), "marks": .list(sent.map { mark, frame in placed(frame, ["n": .string(mark)]) })]
            if isPicture {
                func picture(_ item: ClientItem, _ place: CGRect, tile: ChatAlbumGrid.Cell? = nil) -> Value {
                    let button = ring(item, place)
                    if item.isUploading, let id = item.message {
                        uploads.append(id)
                        regions.append(ClientRegion(frame: button.intersection(place), action: .press(item)))
                    }
                    if item.kind == .video { regions.append(ClientRegion(frame: place, action: .play(item))) }
                    if tile != nil, let id = item.message { tiles.append((place, id)) }
                    return cell(item, place, ring: button, tile: tile)
                }
                let cells: [Value]
                if let album, let grid {
                    cells = zip(album.items, grid.cells).map { item, tile in
                        picture(item, tileFrame(tile), tile: tile)
                    }
                } else {
                    cells = [picture(item, CGRect(x: x - 6, y: itemTop, width: max(item.size.width, content + 12), height: item.size.height))]
                }
                data.merge(["vm": true, "bd": .record(LoomRecord(base)), "cells": .list(cells), "parts": .list(texts), "plates": [], "timers": [], "mk": .list(buttons), "mkt": .list(titles)]) { $1 }
                if over { data["pill"] = placed(pill, ["r": 9, "blur": true]) }
            } else {
                let place = CGRect(x: x, y: itemTop, width: card == nil ? item.size.width : content, height: 40)
                if let card {
                    let frame = CGRect(x: x + 50, y: itemTop + 1, width: ceil(size(card.name).width), height: 18)
                    texts.append(["k": "fn", "s": [card.name.value(card.name.text)], "x": number(frame.minX), "y": number(frame.minY)])
                    if !item.isUploading { regions.append(ClientRegion(frame: frame, action: .press(item))) }
                }
                data.merge(["bubble": .record(LoomRecord(base)), "audio": audio(item, card, place, row: Int(message.stableId), incoming: incoming, keys: buttons, titles: titles), "texts": .list(texts), "media": []]) { $1 }
            }
        } else {
            data.merge(["blocks": .list(texts), "dx": number(end - meta + editWidth), "dy": number(metaY - stamp.rise(screen)), "time": [stamp.value(stamp.text)]]) { $1 }
            elements += buttons
            if !elements.isEmpty { data.merge(["x5": .list(elements), "x5t": .list(titles)]) { $1 } }
            if edited { data.merge(["edit": [edit.value(edit.text)], "ex": number(end - meta), "ey": number(metaY - edit.rise(screen))]) { $1 } }
            for (index, (name, frame)) in sent.enumerated() {
                let key = index == 0 ? "state" : "read", short = index == 0 ? "s" : "r"
                data[key] = .string(name)
                for (suffix, value) in [("x", frame.minX), ("y", frame.minY), ("w", 12), ("h", 12)] { data[short + suffix] = number(value) }
            }
        }
        if let reply {
            let place = CGRect(x: x, y: replyTop, width: content, height: 38)
            data["reply"] = self.panel(reply, place, &regions)
        }
        var chrome: [String: Value] = [:]
        if !parts.isEmpty { chrome["parts"] = .list(parts.map { ["x": number(x), "y": number($0.y), "s": [$0.run.value($0.run.text)]] }) }
        if grouped, !joined { portrait(message, bottom: frame.maxY, &chrome, &regions) }
        if !chrome.isEmpty { data["chrome"] = .record(LoomRecord(chrome)) }
        if let chips { data["reactions"] = chips.placed(CGPoint(x: x, y: chipsTop)) }
        return ClientRow(key: Int(album?.first.message.stableId ?? message.stableId), data: .record(LoomRecord(data)),
                         height: (keys.isEmpty ? frame.maxY : panel.maxY) + (joined ? 0 : Self.gap - 2) + 1, regions: regions, todo: todo, file: card == nil ? nil : item, uploads: uploads, tiles: tiles, actions: actions, bottom: frame.maxY + 1)
    }

    private static let option: CGFloat = 40, lead: CGFloat = 36

    private struct Ballot {
        let names: [(ClientParagraph, TextBlock)]
        let footer: ClientRun
        let line: CGFloat
        let width: CGFloat
    }

    private static func percent(_ value: Int, side: String) -> ClientRun { ClientRun(text: "\(value)%", size: 12, weight: "medium", color: "palette.textBubble_" + side) }

    private func heading(_ poll: ChatPollRules, side: String) -> [ClientParagraph] {
        let question = ClientParagraph.read(poll.poll.text, poll.poll.textEntities, side: side).map { paragraph in
            ClientParagraph(kind: paragraph.kind, runs: paragraph.runs.map { run in
                var run = run
                if run.weight == "regular" { run.weight = "medium" }
                return run
            })
        }
        return question + [ClientParagraph(runs: [ClientRun(text: labels.kind(poll), size: 12, color: "palette.grayTextBubble_" + side)])]
    }

    private func explanation(_ poll: ChatPollRules, side: String) -> [ClientParagraph] {
        guard let solution = poll.solution, !solution.text.isEmpty else { return [] }
        let title = ClientRun(text: labels.text("ChatPoll.Explanation") + "\n", weight: "medium", color: "palette.linkBubble_" + side)
        return [ClientParagraph(kind: .quote, runs: [title] + ClientParagraph.read(solution.text, solution.entities, side: side).flatMap(\.runs))]
    }

    private func ballot(_ poll: ChatPollRules, side: String, limit: CGFloat, room: CGFloat) -> Ballot {
        let names = poll.options.map { option -> (ClientParagraph, TextBlock) in
            let name = ClientParagraph(runs: ClientParagraph.read(option.text, option.source.entities, side: side).flatMap(\.runs))
            return (name, name.measure(screen, limit - Self.lead))
        }
        let footer = poll.collectsAnswers ? ClientRun(text: labels.text("Chat.Poll.SubmitVote"), weight: "medium", color: poll.canSend ? "palette.linkBubble_" + side : "palette.grayTextBubble_" + side)
            : poll.showsVoters ? ClientRun(text: labels.text("ChatPoll.ViewVotes_other", poll.total), weight: "medium", color: "palette.linkBubble_" + side)
            : ClientRun(text: labels.votes(poll), size: 12, color: "palette.grayTextBubble_" + side)
        let width = ceil(size(footer).width), whole = max(names.map { ceil($0.1.size.width) + Self.lead }.max() ?? 0, 220, min(limit, width + room * 2))
        return Ballot(names: names, footer: footer, line: width + room * 2 <= limit ? width + room - 12 : limit, width: whole)
    }

    private func bar(_ option: ChatPollRules.Option, index: Int, poll: ChatPollRules, in place: CGRect, side: String) -> Value {
        let accent = "palette.webPreviewActivityBubble_" + side, gray = "palette.grayTextBubble_" + side, showsResult = option.percent != nil, thick: CGFloat = 5
        let ink = option.mark == .incorrect ? "palette.redBubble_" + side : option.mark == .correct ? "palette.greenBubble_" + side : accent
        let wide = place.width - Self.lead, line = place.maxY - thick, isBusy = poll.vote.isSending && option.isPicked
        let selection = option.isPicked || option.mark == .chosen ? "client.poll.\(poll.isMultiple ? "checked" : "chosen").\(side)" : "theme:\(poll.isMultiple ? "client.poll.unchecked:\(gray):0.35" : "Icon_SelectionUncheck:\(gray):0.3")"
        return .record(LoomRecord([
            "k": "pollOption", "i": .string("option\(index)"), "s": showsResult ? 1 : 0,
            "bc": .string(gray + "@0.2"), "bw": number(wide), "bh": 1, "bx": number(place.minX + Self.lead), "by": number(place.maxY - 1),
            "tc": .string(ink + "@0.15"), "tw": number(wide), "th": number(thick), "tx": number(place.minX + Self.lead), "ty": number(line),
            "fc": .string(ink), "fw": number(showsResult ? max(thick, wide * CGFloat(option.share ?? 0)) : 0),
            "pn": .string("client.poll.\((option.mark ?? .chosen).rawValue).\(side)"), "sc": 1, "pa": showsResult && option.mark != nil ? 1 : 0, "px": number(place.minX + Self.lead - 18), "py": number(line + thick / 2 - 6),
            "qn": "", "qx": 0, "qy": 0, "nc": isBusy ? .string(accent) : .null, "nx": number(place.minX), "ny": number(place.midY - 9),
            "sn": .string(selection), "sw": 18, "sh": 18, "sa": showsResult || isBusy ? 0 : 1, "sx": number(place.minX), "sy": number(place.midY - 9),
        ]))
    }

    private struct Chips {
        var items: [(frame: CGRect, fields: [String: Value])] = []
        var size = CGSize.zero
        var line: CGFloat = 0

        func placed(_ origin: CGPoint) -> Value {
            .list(items.map { frame, fields in
                .record(LoomRecord(fields.merging(["x": .double(Double(origin.x + frame.minX)), "y": .double(Double(origin.y + frame.minY)), "w": .double(Double(frame.width)), "h": .double(Double(frame.height))]) { $1 }))
            })
        }
    }

    private func chips(_ message: Message, side: String, limit: CGFloat, over: Bool = false) -> Chips? {
        guard let attribute = message.effectiveReactionsAttribute(isTags: message.areReactionsTags(accountPeerId: account)), !attribute.reactions.isEmpty else { return nil }
        let named = attribute.canViewList && attribute.recentPeers.count <= 3 && attribute.reactions.reduce(0) { $0 + Int($1.count) } == attribute.recentPeers.count
        var made = Chips(), x: CGFloat = 0, y: CGFloat = 0
        for reaction in ReactionRules.ordered(attribute.reactions) {
            let peers = attribute.recentPeers.filter { $0.value == reaction.value }.compactMap { message.peers[$0.peerId] }, faces = named && peers.count == Int(reaction.count)
            let isStars = reaction.value == .stars, text = faces ? "" : Int(reaction.count).prettyNumber, run = ClientRun(text: text, color: ""), wide = faces ? CGFloat(peers.count * 12 + 9) : ceil(size(run).width) + 10
            let frame = CGRect(x: 0, y: 0, width: min(limit, 31 + wide), height: 26)
            if x > 0, x + frame.width > limit { (x, y) = (0, y + 31) }
            let outgoing = side == "outgoing" && !over, tint = isStars ? "#ffac04" : outgoing ? "palette.grayTextBubble_outgoing" : "palette.accent"
            var fields: [String: Value] = [
                "id": .string(ReactionRules.id(reaction.value)), "ix": 10, "iw": 16, "inner": 5, "text": .string(text), "count": .int(Int(reaction.count)), "total": .int(Int(reaction.count)), "textHeight": number(ceil(size(run).height)),
                "peerNames": .list(peers.map { .string(labels.person($0)) }), "selected": .bool(reaction.isSelected), "selection": .string(isStars ? "#e78a00" : tint), "bg": .string(tint + (isStars ? "33" : "@0.15")), "ov": .bool(over), "stars": .bool(isStars),
                "fg": .string(reaction.isSelected ? isStars ? "#ffffff" : outgoing ? "palette.bubbleBackground_outgoing" : "accentText" : isStars ? "#e78a00" : tint),
            ]
            fields["emoji"] = .string(ReactionRules.glyph(reaction.value))
            if case let .builtin(emoji) = reaction.value { fields["alt"] = .string(emoji) }
            if case let .custom(id) = reaction.value {
                media.custom(id, message)
                fields["emoji"] = .string(String(id))
            }
            if faces {
                fields["avatars"] = .list(peers.enumerated().map { ["id": .string(avatars.name($1)), "index": .int($0), "overlap": .bool($0 + 1 < peers.count)] })
                fields["avatarSize"] = 20
            }
            made.items.append((frame.offsetBy(dx: x, dy: y), fields))
            x += frame.width + 5
            made.line = x - 5
            made.size = CGSize(width: max(made.size.width, made.line), height: y + 26)
        }
        return made
    }

    private static func title(_ text: String) -> ClientRun { ClientRun(text: text, size: 12, weight: "semibold", color: "emptyChatServiceText") }

    private func caption(_ key: ClientKeyboard.Key) -> ClientRun {
        var run = shortened(Self.title(key.title), key.frame.width - 12)
        if ClientKeyboard.fill(key.button) != nil { run.color = "#ffffff" }
        if !ClientKeyboard.works(key.button.action) { run.color += "@0.5" }
        return run
    }

    private func button(_ key: ClientKeyboard.Key, index: Int, of keys: [ClientKeyboard.Key]) -> Value {
        let text = size(caption(key)), isLast = key.row == keys.last?.row, isTail = index + 1 == keys.count
        var fields: [String: Value] = [
            "k": "markupButton", "i": .string("key\(key.row).\(key.column)"), "c": .string(ClientKeyboard.fill(key.button).map { $0 + "@0.8" } ?? "emptyChatService"), "u": true, "tl": 4, "tr": 4, "bl": isLast && key.column == 0 ? 12 : 4, "br": isTail ? 12 : 4,
            "textIndex": .int(index), "tx": number(((key.frame.width - text.width) / 2).rounded()), "ty": number(((key.frame.height - text.height) / 2).rounded()),
        ]
        if let icon = ClientKeyboard.icon(key.button.action) { fields.merge(["icon": .string("theme:\(icon):emptyChatServiceText"), "iw": 8, "ih": 8]) { $1 } }
        return placed(key.frame, fields)
    }

    private func portrait(_ message: Message, bottom: CGFloat, _ chrome: inout [String: Value], _ regions: inout [ClientRegion]) {
        guard let author = message.author else { return }
        let place = CGRect(x: 10, y: bottom - 34, width: 34, height: 34)
        chrome["av"] = [placed(place, ["n": .string(avatars.name(author)), "bw": 0, "p": 1])]
        regions.append(ClientRegion(frame: place, action: .peer(author.id)))
    }

    private func marks(end: CGFloat, y: CGFloat, failed: Bool, sending: Bool, read: Bool, ink: String) -> [(String, CGRect)] {
        let ink = ink.isEmpty ? "palette." + (sending ? "grayIconBubble_outgoing" : "accentIconBubble_outgoing") : ink
        func mark(_ name: String, _ x: CGFloat) -> (String, CGRect) { ("theme:\(name)" + (failed ? "" : ":" + ink), CGRect(x: x, y: y, width: 12, height: 12)) }
        let state = mark(failed ? "Icon_MessageSentFailed" : sending ? "Icon_ChatStateSending" : "Icon_MessageCheckMark1", end - (failed || sending ? 13 : 16))
        return !failed && !sending && read ? [state, mark("Icon_MessageCheckmark2", end - 11)] : [state]
    }

    private func cell(_ item: ClientItem, _ place: CGRect, ring: CGRect, tile: ChatAlbumGrid.Cell?) -> Value {
        let image = tile?.imageFrame ?? CGRect(origin: .zero, size: place.size)
        func radius(_ corner: ChatAlbumGrid.Corners) -> Value { tile?.corners.contains(corner) == false ? 0 : 12 }
        var fields: [String: Value] = [
            "k": .string(tile == nil ? item.key : item.row), "img": .string(item.name),
            "ix": number(image.minX), "iy": number(image.minY), "iw": number(image.width), "ih": number(image.height),
            "tl": radius(.topLeft), "tr": radius(.topRight), "bl": radius(.bottomLeft), "br": radius(.bottomRight),
            "pc": .bool(item.isGuarded), "ps": "", "pp": 0,
        ]
        fields.merge(["pi": "client.play", "pb": "#00000080", "pd": number(ring.width), "px": number(ring.minX - place.minX), "py": number(ring.minY - place.minY)]) { $1 }
        if item.isUploading, let id = item.message { fields.merge(["ps": "fetching", "pp": .double(max(0.05, media.uploads.share(id)))]) { $1 } }
        guard item.kind == .video || item.kind == .animation else { return placed(place, fields) }
        let player = media.player.flatMap { $0.key == item.key && $0.message == item.message ? $0 : nil }
        if item.kind == .video, !item.isUploading, player?.state != .playing {
            fields.merge(["ps": player?.state == .fetching ? "fetching" : "icon", "pp": 0.1]) { $1 }
        }
        guard tile == nil || place.height > 80 else { return placed(place, fields) }
        let text = item.kind == .animation ? "GIF" : labels.length((player?.duration ?? item.duration) - (player?.position ?? 0))
        let width = ceil(size(ClientRun(text: text, size: 10, color: "#ffffff")).width) + 14
        if tile == nil || width + 12 <= place.width {
            fields["acc"] = ["x": 6, "y": 6, "w": number(width), "h": 18, "r": 9, "blur": true, "c": "#00000040|#00000080", "digits": [["k": "0", "t": .string(text), "x": 7, "y": 3]]]
        }
        return placed(place, fields)
    }

    private struct Card {
        let name: ClientRun
        let download: [ClientRun]
        let reveal: [ClientRun]
        let line: CGFloat
        let width: CGFloat
    }

    private func card(_ item: ClientItem, side: String, limit: CGFloat) -> Card {
        let size = item.bytes > 0 ? String.prettySized(with: item.bytes) : ""
        func action(_ key: String) -> [ClientRun] {
            (size.isEmpty ? [] : [ClientRun(text: size + " - ", color: "palette.grayTextBubble_" + side)]) + [ClientRun(text: labels.text(key), link: "file", color: "palette.linkBubble_" + side)]
        }
        func width(_ runs: [ClientRun]) -> CGFloat { runs.reduce(0) { $0 + self.size($1).width } }
        let name = shortened(ClientRun(text: DownloadName(item.fileName).text(), weight: "medium", color: "palette.textBubble_" + side), limit - 50)
        let download = action("Messages.File.State.Remote"), reveal = action("AppDelegate.ShowFolder")
        let line = 50 + max(width(download), width(reveal), width([ClientRun(text: size + " / " + size, color: "")]))
        return Card(name: name, download: download, reveal: reveal, line: line, width: max(line, 50 + width([name])))
    }

    private func shortened(_ run: ClientRun, _ limit: CGFloat, keeping ending: Int = 10) -> ClientRun {
        guard size(run).width > limit else { return run }
        let tail = run.text.suffix(ending)
        var low = 0, high = run.text.count - tail.count, result = run
        while low < high {
            let middle = (low + high + 1) / 2
            result.text = run.text.prefix(middle) + "…" + tail
            if size(result).width > limit { high = middle - 1 } else { low = middle }
        }
        result.text = run.text.prefix(low) + "…" + tail
        return result
    }

    private func audio(_ item: ClientItem, _ card: Card?, _ place: CGRect, row: Int, incoming: Bool, keys: [Value], titles: [Value]) -> Value {
        let accent = incoming ? "palette.fileActivityBackgroundBubble_incoming" : "palette.fileActivityBackgroundBubble_outgoing", side = incoming ? "incoming" : "outgoing", wave = place.width - 50
        let gray = "palette.grayTextBubble_" + side, id = String(row)
        var fields: [String: Value] = ["id": .string(id), "g": .string(id), "cx": number(place.minX), "cy": number(place.minY), "cw": number(place.width), "ch": 40, "bs": 40, "dx": 50, "bg": .string(screen.hex(accent)),
                                       "fg": .string(screen.hex("palette.fileActivityForegroundBubble_" + side)), "cut": false, "l": live(item), "mk": .list(keys), "mkt": .list(titles)]
        if item.kind == .music {
            fields.merge(["kind": "music", "ph": .string(ClientMedia.button + item.key), "mn": [ClientRun(text: item.title, weight: "medium", color: "palette.textBubble_" + side).value(item.title)], "nx": 50, "ny": 4, "dy": 22,
                          "du": [ClientRun(text: item.performer, size: 12, color: gray).value(item.performer.isEmpty ? labels.length(item.duration) : item.performer)]]) { $1 }
        } else if let card {
            func spans(_ runs: [ClientRun]) -> Value { .list(runs.map { $0.value($0.text) }) }
            fields.merge(["kind": "file", "thumb": false, "top": 0, "ax": 50, "ay": 20, "fd": spans(card.download), "ff": spans(card.reveal), "gc": .string(screen.hex(gray))]) { $1 }
        } else {
            let peaks = ClientItem.peaks(item.waveform)
            fields.merge(["kind": "voice", "wx": 50, "wy": 5, "ww": number(wave), "wh": 12, "wp": peaks.isEmpty ? .null : .list(peaks.map { .int($0) }), "wm": .int(peaks.max() ?? 1), "gc": .string(screen.hex(gray)), "wfc": .string(screen.hex("palette.waveformForegroundBubble_" + side)), "wbc": .string(screen.hex("palette.waveformBackgroundBubble_" + side)),
                          "du": [ClientRun(text: labels.length(item.duration), color: gray).value(labels.length(item.duration))], "dy": 21, "play": "client.play", "pause": "client.pause"]) { $1 }
        }
        return .record(LoomRecord(fields))
    }

    func live(_ item: ClientItem) -> Value {
        if item.kind == .file { return transfer(item) }
        let player = media.player.flatMap { $0.key == item.key && $0.message == item.message ? $0 : nil }, state = player?.state
        var fields: [String: Value] = ["g": .string(item.row), "transfer": ["state": state == .fetching ? "fetching" : "local", "progress": 0.1], "consumed": .bool(item.isConsumed)]
        if item.kind == .round { fields["duration"] = .double(item.duration) }
        if item.kind == .voice || player != nil, state != .fetching || item.kind == .voice {
            fields["playback"] = ["state": .string(state == .fetching ? "none" : state?.rawValue ?? "none"), "progress": .double(player?.progress ?? 0), "time": .double(player?.position ?? 0), "width": number(item.size.width - 50), "scale": 2, "consumed": .bool(item.isConsumed)]
        }
        return .record(LoomRecord(fields))
    }

    private func transfer(_ item: ClientItem) -> Value {
        let base: [String: Value] = ["g": .string(item.row), "ic": "client.file"]
        if item.isUploading, let id = item.message {
            return .record(LoomRecord(base.merging(["transfer": ["state": "fetching", "progress": .double(media.uploads.share(id)), "unsent": true], "size": .double(Double(item.bytes))]) { $1 }))
        }
        guard let original = item.original, !item.isGuarded else { return .record(LoomRecord(base.merging(["st": "icon", "p": 0, "a": "text", "at": .string(String.prettySized(with: item.bytes))]) { $1 })) }
        var name = "local", progress = 0.0
        switch media.downloads.state(original.resource) {
        case .local: break
        case .remote: name = "remote"
        case let .fetching(share): (name, progress) = ("fetching", share)
        }
        return .record(LoomRecord(base.merging(["transfer": ["state": .string(name), "progress": .double(progress)], "size": .double(Double(item.bytes))]) { $1 }))
    }

    private func floating(_ entry: MessageHistoryEntry, _ item: ClientItem, left: CGFloat, avatar: Bool, bottom: CGFloat, reply: Reply?, replyWidth: CGFloat) -> ClientRow {
        let message = entry.message, incoming = message.effectivelyIncoming(account), stamp = ClientRun(text: labels.clock(message.timestamp), size: 11, color: "#ffffff")
        let place = CGRect(x: incoming ? left + 6 : width - item.size.width - 16, y: reply == nil ? 4 : 48, width: item.size.width, height: item.size.height), clock = ceil(size(stamp).width), wide = clock + 12 + (incoming ? 0 : 20)
        let pill = CGRect(x: incoming ? place.maxX + 4 : place.minX - wide - 4, y: place.maxY - 18, width: wide, height: 18), edge = pill.maxX - 5
        let sent = incoming ? [] : marks(end: edge, y: pill.minY + 3, failed: message.flags.contains(.Failed), sending: message.flags.contains(.Unsent) || message.flags.contains(.Sending), read: entry.isRead, ink: "#ffffff")
        var regions: [ClientRegion] = [], chrome: [String: Value] = [:], data: [String: Value]
        if avatar { portrait(message, bottom: place.maxY, &chrome, &regions) }
        if item.kind == .round {
            let time = labels.length(item.duration), badge = ceil(size(ClientRun(text: time, size: 10, color: "#ffffff")).width) + (item.isConsumed ? 12 : 20)
            data = ["audio": ["kind": "round", "id": .string(item.row), "g": .string(item.row), "cx": number(place.minX), "cy": number(place.minY), "cw": number(place.width), "ch": number(place.height), "player": .string(item.name), "ring": "#00000000",
                              "rc": "#ffffff", "tbg": "#00000080", "tfg": "#ffffff", "mute": "client.muted", "muteW": 15, "muteH": 11, "muteSide": 26, "mx": number((place.width - 26) / 2), "my": number(place.height - 34), "px": number(incoming ? 6 : place.width - badge - 6),
                              "pph": 18, "pty": 0, "pbl": true, "l": live(item)],
                    "pill": placed(pill, ["r": 9, "blur": true]), "texts": [["k": "time", "s": [stamp.value(stamp.text)], "x": number(pill.minX + 6), "y": number(pill.minY + 2 - stamp.rise(screen))]], "marks": .list(sent.map { placed($1, ["n": .string($0)]) })]
        } else {
            data = ["sticker": true, "media": [placed(place, ["s": .string(item.name)])], "sx": 0, "ax": 0.5,
                    "pill": ["x": number(pill.minX), "y": number(pill.minY), "w": number(pill.width), "h": 18, "r": 9, "blur": true, "ww": number(width), "wh": number(place.maxY), "ox": 0, "oy": 0, "id": .string("stamp\(message.stableId)"),
                             "parts": [["s": [stamp.value(stamp.text)], "x": number(pill.minX + 6), "y": number(pill.minY + 2 - stamp.rise(screen))]], "marks": .list(sent.map { placed($1, ["n": .string($0)]) })]]
        }
        if let reply {
            let span = min(max(replyWidth, place.width), max(16, width - left - 22))
            let frame = CGRect(x: incoming ? place.minX : place.maxX - span, y: 4, width: span, height: 38)
            let plate = screen.hex("palette.bubbleBackground_incoming")
            data["reply"] = panel(reply, frame, &regions, plate: plate)
        }
        if !chrome.isEmpty { data["chrome"] = .record(LoomRecord(chrome)) }
        var end = place.maxY
        if let chips = chips(message, side: incoming ? "incoming" : "outgoing", limit: max(place.width, 200), over: true) {
            data["reactions"] = chips.placed(CGPoint(x: incoming ? place.minX : place.maxX - chips.size.width, y: place.maxY + 5))
            end += 5 + chips.size.height
        }
        return ClientRow(key: Int(message.stableId), data: .record(LoomRecord(data)), height: end + bottom, regions: regions, bottom: place.maxY + 1)
    }

    private struct Reply {
        let id: MessageId
        let title: ClientRun
        let excerpt: ClientRun
        let ink: String
    }

    private func replied(_ message: Message, incoming: Bool) -> Reply? {
        guard let reply = message.attributes.lazy.compactMap({ $0 as? ReplyMessageAttribute }).first, reply.messageId != reply.threadMessageId || message.associatedMessages[reply.messageId]?.author != nil else { return nil }
        let side = media.item(message)?.isFloating == true ? "" : incoming ? "Bubble_incoming" : "Bubble_outgoing"
        let source = message.associatedMessages[reply.messageId], ink = Self.quoteColor(source?.author, incoming: incoming, side: side)
        let text = reply.quote.flatMap { $0.text.isEmpty ? nil : labels.veiled($0.text, $0.entities) } ?? source.map(labels.preview) ?? labels.text("Messages.DeletedMessage")
        return Reply(id: reply.messageId, title: ClientRun(text: labels.person(source?.author), weight: "medium", color: ink),
                     excerpt: ClientRun(text: text.replacingOccurrences(of: "\n", with: " "), color: "palette.chatReplyTextEnabled" + side), ink: ink)
    }

    private func panel(_ reply: Reply, _ frame: CGRect, _ regions: inout [ClientRegion], plate: String? = nil) -> Value {
        regions.append(ClientRegion(frame: frame, action: .message(reply.id)))
        func line(_ id: String, _ run: ClientRun) -> Value {
            let size = size(run)
            return ["id": .string(id), "s": .string(run.text), "spans": [run.value(run.text)], "lines": 1, "w": number(size.width), "h": number(size.height), "fallbackWidth": number(frame.width - 16)]
        }
        return placed(frame, ["plate": .string(plate ?? "clear"), "main": .string(screen.hex(reply.ink)), "modern": true, "side": .bool(plate != nil), "pg": false, "summarize": false, "bar": ["c": .string(screen.hex(reply.ink)), "mono": false],
                              "metrics": [:], "top": 0, "li": 10, "mi": 0, "th": number(ceil(size(reply.title).height)), "eh": number(ceil(size(reply.excerpt).height)), "scale": 2,
                              "text": [line("title", reply.title), line("excerpt", reply.excerpt)]])
    }
}

extension Screen {
    func hex(_ token: String) -> String {
        let digits = String(ink(token).packed, radix: 16)
        return "#" + String(repeating: "0", count: max(0, 8 - digits.count)) + digits
    }
}
