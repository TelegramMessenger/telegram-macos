import Foundation
import TelegramCore
import Postbox
import RichTextEditorCore
import RichTextEditorViews
import InputView

private let unsupportedActionKind = "replyMarkupButtonAction"
private let headingStyles: [ParagraphStyleName] = [.heading1, .heading2, .heading3, .heading4, .heading5, .heading6]
private let renderableMediaKinds: Set<String> = ["image", "video", "audio", "file", "map"]

private func bodyParagraph(_ runs: [TextRun] = []) -> ParagraphBlock { ParagraphBlock(id: BlockID.generate(), style: .body, runs: runs) }

func buttonAction(from action: ReplyMarkupButtonAction) -> ButtonAction {
    switch action {
    case let .url(url): return .url(url)
    case let .copyText(payload): return .copyText(payload)
    case .disabled: return .disabled
    case let .openUserProfile(peerId): return .userProfile(peerId: peerId.toInt64())
    case .callback, .urlAuth, .openWebView, .switchInline, .openWebApp, .payment,
         .text, .requestPhone, .requestMap, .setupPoll, .requestPeer:
        let encoder = PostboxEncoder()
        action.encode(encoder)
        return .unsupported(kind: unsupportedActionKind, payload: encoder.makeData().base64EncodedString())
    }
}

public func replyMarkupButtonAction(from action: ButtonAction) -> ReplyMarkupButtonAction {
    switch action {
    case let .url(url): return .url(url)
    case let .copyText(payload): return .copyText(payload: payload)
    case let .userProfile(peerId):
        let peerId = PeerId(peerId)
        return peerId.namespace == Namespaces.Peer.CloudUser ? .openUserProfile(peerId: peerId) : .disabled
    case .disabled: return .disabled
    case let .unsupported(kind, payload):
        guard kind == unsupportedActionKind, let data = Data(base64Encoded: payload), !data.isEmpty else { return .disabled }
        return ReplyMarkupButtonAction(decoder: PostboxDecoder(buffer: MemoryBuffer(data: data)))
    }
}

func buttonColor(from color: ReplyMarkupButton.Style.Color?) -> ButtonColor? {
    color.flatMap { ButtonColor(rawValue: $0.rawValue) }
}

public func replyMarkupColor(from color: ButtonColor?) -> ReplyMarkupButton.Style.Color? {
    color.flatMap { ReplyMarkupButton.Style.Color(rawValue: $0.rawValue) }
}

func buttonRowAlignment(from alignment: InstantPageButtonRowAlignment) -> ButtonRowAlignment {
    ButtonRowAlignment(rawValue: alignment.rawValue) ?? .justify
}

func instantPageRowAlignment(from alignment: ButtonRowAlignment) -> InstantPageButtonRowAlignment {
    InstantPageButtonRowAlignment(rawValue: alignment.rawValue) ?? .justify
}

public func richTextDocument(from message: Message) -> Document {
    if let rich = message.attributes.compactMap({ $0 as? RichTextMessageAttribute }).first {
        return richTextDocument(from: rich.instantPage)
    }
    let entities = message.attributes.compactMap { $0 as? TextEntitiesMessageAttribute }.first?.entities ?? []
    return richTextDocument(text: message.text, entities: entities)
}

public func richTextDocument(text: String, entities: [MessageTextEntity]) -> Document {
    let nsText = text as NSString
    let preSpans: [(range: NSRange, language: String?)] = entities.compactMap { entity in
        guard case let .Pre(language) = entity.type else { return nil }
        let lower = max(0, entity.range.lowerBound), upper = min(nsText.length, entity.range.upperBound)
        return lower < upper ? (NSRange(location: lower, length: upper - lower), language) : nil
    }.sorted { $0.range.location < $1.range.location }

    var blocks: [Block] = []
    var cursor = 0
    var afterCode = false
    func appendParagraphs(upTo end: Int, beforeCode: Bool) {
        guard end > cursor else { return }
        var range = NSRange(location: cursor, length: end - cursor)
        if afterCode, range.length > 0, nsText.character(at: range.location) == 10 { range.location += 1; range.length -= 1 }
        if beforeCode, range.length > 0, nsText.character(at: NSMaxRange(range) - 1) == 10 { range.length -= 1 }
        guard range.length > 0 else { return }
        let segEntities: [MessageTextEntity] = entities.compactMap { entity in
            if case .Pre = entity.type { return nil }
            let lower = max(entity.range.lowerBound, range.location)
            let upper = min(entity.range.upperBound, range.location + range.length)
            return lower < upper ? MessageTextEntity(range: (lower - range.location) ..< (upper - range.location), type: entity.type) : nil
        }
        blocks += richTextParagraphBlocks(text: nsText.substring(with: range), entities: segEntities)
    }
    for span in preSpans where span.range.location >= cursor {
        appendParagraphs(upTo: span.range.location, beforeCode: true)
        let code = nsText.substring(with: span.range).trimmingCharacters(in: .newlines)
        blocks.append(.code(CodeBlock(id: BlockID.generate(), language: span.language?.isEmpty == false ? span.language : nil, runs: [TextRun(text: code)])))
        cursor = NSMaxRange(span.range)
        afterCode = true
    }
    appendParagraphs(upTo: nsText.length, beforeCode: false)
    return Document(blocks: blocks.isEmpty ? [.paragraph(bodyParagraph())] : blocks)
}

private func richTextParagraphBlocks(text: String, entities: [MessageTextEntity]) -> [Block] {
    let nsText = text as NSString
    let length = nsText.length
    var unitAttrs = [CharacterAttributes](repeating: .plain, count: length)
    for entity in entities {
        let lower = max(0, entity.range.lowerBound)
        let upper = min(length, entity.range.upperBound)
        guard lower < upper else { continue }
        var entityEmoji: EmojiRef?
        if case let .CustomEmoji(_, fileId) = entity.type {
            entityEmoji = EmojiRef(id: "\(fileId)", instanceID: BlockID.generate().rawValue, altText: nsText.substring(with: NSRange(location: lower, length: upper - lower)))
        }
        for i in lower ..< upper {
            switch entity.type {
            case .Bold: unitAttrs[i].bold = true
            case .Italic: unitAttrs[i].italic = true
            case .Underline: unitAttrs[i].underline = true
            case .Strikethrough: unitAttrs[i].strikethrough = true
            case .Code, .Pre: unitAttrs[i].inlineCode = true
            case .Spoiler: unitAttrs[i].spoiler = true
            case let .TextUrl(url): unitAttrs[i].link = url
            case let .TextMention(peerId):
                if peerId.namespace == Namespaces.Peer.CloudUser { unitAttrs[i].link = "tg://user?id=\(peerId.id._internalGetInt64Value())" }
            case let .FormattedDate(format, date): unitAttrs[i].link = ChatInputRichTextEditorLink.dateLink(date, format)
            case .CustomEmoji: unitAttrs[i].emoji = entityEmoji
            default: break
            }
        }
    }

    var blocks: [Block] = []
    var runs: [TextRun] = []
    func flushParagraph() {
        blocks.append(.paragraph(bodyParagraph(runs)))
        runs = []
    }
    var i = 0
    while i < length {
        if nsText.character(at: i) == 10 {
            flushParagraph()
            i += 1
            continue
        }
        let startAttr = unitAttrs[i]
        var j = i + 1
        while j < length, nsText.character(at: j) != 10, unitAttrs[j] == startAttr { j += 1 }
        let runText = startAttr.emoji != nil ? "\u{FFFC}" : nsText.substring(with: NSRange(location: i, length: j - i))
        runs.append(TextRun(text: runText, attributes: startAttr))
        i = j
    }
    flushParagraph()
    return blocks
}

public func richTextDocument(from instantPage: InstantPage) -> Document {
    let blocks = instantPage.blocks.flatMap { coreBlocks(from: $0) }
    return Document(blocks: blocks.isEmpty ? [.paragraph(bodyParagraph())] : blocks)
}

private func buttonRef(from button: InstantPageButton) -> ButtonRef {
    ButtonRef(label: runs(from: button.text), action: buttonAction(from: button.action),
              color: buttonColor(from: button.color), isLink: button.isLink)
}

private func instantPageButton(from button: ButtonRef) -> InstantPageButton {
    InstantPageButton(text: richText(from: button.label), action: replyMarkupButtonAction(from: button.action),
                      color: replyMarkupColor(from: button.color), isLink: button.isLink)
}

private func runs(from richText: RichText, _ attrs: CharacterAttributes = .plain) -> [TextRun] {
    func styled(_ t: RichText, _ mutate: (inout CharacterAttributes) -> Void) -> [TextRun] {
        var a = attrs; mutate(&a); return runs(from: t, a)
    }
    func atom(_ mutate: (inout CharacterAttributes) -> Void) -> [TextRun] {
        var a = attrs; mutate(&a); return [TextRun(text: "\u{FFFC}", attributes: a)]
    }
    switch richText {
    case .empty, .image: return []
    case let .plain(s): return s.isEmpty ? [] : [TextRun(text: s, attributes: attrs)]
    case let .bold(t): return styled(t) { $0.bold = true }
    case let .italic(t): return styled(t) { $0.italic = true }
    case let .underline(t): return styled(t) { $0.underline = true }
    case let .strikethrough(t): return styled(t) { $0.strikethrough = true }
    case let .fixed(t): return styled(t) { $0.inlineCode = true }
    case let .url(t, url, _): return styled(t) { $0.link = url }
    case let .concat(parts): return parts.flatMap { runs(from: $0, attrs) }
    case let .formula(latex): return atom { $0.formula = latex }
    case let .textCustomEmoji(fileId, alt):
        return atom { $0.emoji = EmojiRef(id: "\(fileId)", instanceID: BlockID.generate().rawValue, altText: alt.isEmpty ? nil : alt) }
    case let .textSpoiler(t): return styled(t) { $0.spoiler = true }
    case let .textMentionName(t, peerId): return styled(t) { $0.link = "tg://user?id=\(peerId)" }
    case let .textDate(t, date, format): return styled(t) { $0.link = ChatInputRichTextEditorLink.dateLink(date, format) }
    case let .textButton(button): return atom { $0.button = buttonRef(from: button) }
    case let .marked(t), let .email(t, _), let .phone(t, _), let .anchor(t, _), let .`subscript`(t), let .superscript(t),
         let .textMention(t), let .textAutoEmail(t), let .textAutoPhone(t), let .textAutoUrl(t), let .textBankCard(t),
         let .textTonAddress(t), let .textBotCommand(t), let .textCashtag(t), let .textHashtag(t):
        return runs(from: t, attrs)
    @unknown default:
        let plain = richText.plainText
        return plain.isEmpty ? [] : [TextRun(text: plain, attributes: attrs)]
    }
}

private func coreBlocks(from singleBlock: InstantPageBlock) -> [Block] {
    var result: [Block] = []
    func emit(_ rt: RichText, style: ParagraphStyleName, list: ListMembership? = nil) {
        result.append(.paragraph(ParagraphBlock(id: BlockID.generate(), style: style, list: list, runs: runs(from: rt))))
    }
    func emitList(_ items: [InstantPageListItem], ordered: Bool, level: Int) {
        func membership(_ checked: Bool?) -> ListMembership {
            checked.map { ListMembership(marker: .checklist, level: level, checked: $0) }
                ?? ListMembership(marker: ordered ? .ordered : .bullet, level: level)
        }
        for item in items {
            switch item {
            case let .text(rt, _, checked): emit(rt, style: .body, list: membership(checked))
            case let .blocks(blocks, _, checked):
                for b in blocks {
                    if case let .list(subItems, subOrdered) = b { emitList(subItems, ordered: subOrdered, level: level + 1) }
                    else if case let .paragraph(t) = b { emit(t, style: .body, list: membership(checked)) }
                    else { handle(b) }
                }
            case .unknown: break
            }
        }
    }
    func handle(_ block: InstantPageBlock) {
        switch block {
        case let .paragraph(text), let .footer(text): emit(text, style: .body)
        case let .heading(text, level): emit(text, style: headingStyles[min(max(Int(level), 1), 6) - 1])
        case let .title(text): emit(text, style: .heading1)
        case let .subheader(text): emit(text, style: .heading2)
        case let .kicker(text): emit(text, style: .heading3)
        case let .blockQuote(blocks, _, collapsed):
            result.append(.blockQuote(BlockQuote(id: BlockID.generate(), children: blocks.flatMap { coreBlocks(from: $0) }, collapsed: collapsed ?? false)))
        case let .pullQuote(text, caption):
            result.append(.pullQuote(PullQuote(id: BlockID.generate(), runs: runs(from: text), author: pullQuoteAuthorRuns(fromCaption: caption))))
        case let .list(items, ordered): emitList(items, ordered: ordered, level: 0)
        case let .table(title, rows, bordered, _, compact):
            if !title.plainText.isEmpty { emit(title, style: .heading3) }
            let columns = (0 ..< (rows.map(\.cells.count).max() ?? 0)).map { _ in ColumnSpec(width: 120) }
            let coreRows = rows.map { row in
                Row(id: BlockID.generate(), isHeader: row.cells.first?.header ?? false, cells: row.cells.map { cell in
                    let h: TextAlignment = cell.alignment == .center ? .center : (cell.alignment == .right ? .right : .left)
                    let v: VerticalAlignment = cell.verticalAlignment == .middle ? .middle : (cell.verticalAlignment == .bottom ? .bottom : .top)
                    return Cell(id: BlockID.generate(), blocks: [.paragraph(bodyParagraph(cell.text.map { runs(from: $0) } ?? []))], horizontalAlignment: h, verticalAlignment: v)
                })
            }
            result.append(.table(TableBlock(id: BlockID.generate(), columns: columns, rows: coreRows, compact: compact, bordered: bordered)))
        case let .preformatted(text, language):
            result.append(.code(CodeBlock(id: BlockID.generate(), language: language, runs: runs(from: text))))
        case let .buttonRow(alignment, buttons):
            result.append(.buttonRow(ButtonRowBlock(id: BlockID.generate(), buttons: buttons.map(buttonRef(from:)), alignment: buttonRowAlignment(from: alignment))))
        default: break
        }
    }
    handle(singleBlock)
    return result
}

public func richTextOutgoingHasContent(_ blocks: [RichTextOutgoingBlock]) -> Bool {
    blocks.contains { block in
        switch block {
        case .media: return true
        case let .mediaGroup(_, mediaIDs, _, _): return !mediaIDs.isEmpty
        case let .blockQuote(children, _): return richTextOutgoingHasContent(children)
        case .paragraph, .code, .table, .pullQuote, .buttonRow: return block.coreBlock.map(richTextCoreBlockHasContent) ?? false
        }
    }
}

private func richTextButtonIsBlankPlaceholder(_ button: ButtonRef) -> Bool {
    guard case let .url(url) = button.action else { return false }
    return button.labelText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
}

private func richTextRunsHaveContent(_ runs: [TextRun]) -> Bool {
    runs.contains { run in
        !(run.attributes.formula?.isEmpty ?? true)
            || run.attributes.emoji != nil
            || !run.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

private func richTextCoreBlockHasContent(_ block: Block) -> Bool {
    switch block {
    case let .paragraph(p): return richTextRunsHaveContent(p.runs)
    case let .code(c): return richTextRunsHaveContent(c.runs)
    case let .table(t): return t.rows.contains { $0.cells.contains { $0.blocks.contains(where: richTextCoreBlockHasContent) } }
    case .media: return true
    case let .pullQuote(pq): return richTextRunsHaveContent(pq.runs)
    case let .blockQuote(bq): return bq.children.contains(where: richTextCoreBlockHasContent)
    case let .details(d): return richTextRunsHaveContent(d.title) || d.children.contains(where: richTextCoreBlockHasContent)
    case let .buttonRow(row): return row.buttons.contains { !richTextButtonIsBlankPlaceholder($0) }
    }
}

public func richTextOutgoing(from page: InstantPage) -> (blocks: [RichTextOutgoingBlock], media: [String: Media]) {
    var out: [RichTextOutgoingBlock] = []
    var mediaMap: [String: Media] = [:]
    func register(_ media: Media) -> String {
        let id = "reopen-\(mediaMap.count + 1)"
        mediaMap[id] = media
        return id
    }
    func emitMedia(_ kind: String, id: MediaId, caption: InstantPageCaption, spoiler: Bool = false) {
        guard let media = page.media[id]?._asMedia() else { return }
        out.append(.media(kind: kind, mediaID: register(media), caption: runs(from: caption.text), spoiler: spoiler))
    }
    func emitGroup(_ kind: String, items: [InstantPageBlock], caption: InstantPageCaption) {
        let items: [(String, Bool)] = items.compactMap { item in
            switch item {
            case let .image(id, _, _, _, spoiler), let .video(id, _, _, _, spoiler):
                return page.media[id].map { (register($0._asMedia()), spoiler) }
            default: return nil
            }
        }
        guard !items.isEmpty else { return }
        out.append(.mediaGroup(kind: kind, mediaIDs: items.map(\.0), caption: runs(from: caption.text), spoilers: items.map(\.1)))
    }
    for block in page.blocks {
        switch block {
        case let .image(id, caption, _, _, spoiler): emitMedia("image", id: id, caption: caption, spoiler: spoiler)
        case let .video(id, caption, _, _, spoiler): emitMedia("video", id: id, caption: caption, spoiler: spoiler)
        case let .audio(id, caption): emitMedia("audio", id: id, caption: caption)
        case let .document(id, caption): emitMedia("file", id: id, caption: caption)
        case let .map(latitude, longitude, _, _, caption):
            let media = TelegramMediaMap(latitude: latitude, longitude: longitude, heading: nil, accuracyRadius: nil, venue: nil, liveBroadcastingTimeout: nil, liveProximityNotificationRadius: nil)
            out.append(.media(kind: "map", mediaID: register(media), caption: runs(from: caption.text), spoiler: false))
        case let .collage(items, caption): emitGroup("collage", items: items, caption: caption)
        case let .slideshow(items, caption): emitGroup("slideshow", items: items, caption: caption)
        default: out.append(contentsOf: coreBlocks(from: block).compactMap(RichTextOutgoingBlock.init(core:)))
        }
    }
    return (out, mediaMap)
}

public func composeRichMessage(from blocks: [RichTextOutgoingBlock], media: [String: Media]) -> ComposedRichMessage {
    let normalized = normalizedBlocks(blocks, media: media)
    guard !normalized.isEmpty else { return .empty }
    if documentNeedsRichLayout(normalized) { return .rich(instantPage: buildInstantPage(from: normalized, media: media)) }
    let message = buildEntityMessage(from: normalized)
    return message.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .empty : .plain(text: message.text, entities: message.entities)
}

public func richTextInstantPage(from blocks: [RichTextOutgoingBlock], media: [String: Media]) -> InstantPage? {
    let normalized = normalizedBlocks(blocks, media: media)
    return normalized.isEmpty ? nil : buildInstantPage(from: normalized, media: media)
}

public func outgoingBlocks(fromSelection blocks: [Block]) -> [RichTextOutgoingBlock] { blocks.compactMap(RichTextOutgoingBlock.init(core:)) }

public func coreBlocks(fromOutgoing blocks: [RichTextOutgoingBlock]) -> [Block] {
    blocks.compactMap { block in
        switch block {
        case .paragraph, .table, .code, .pullQuote, .blockQuote, .buttonRow: return block.coreBlock
        case let .media(_, _, caption, _), let .mediaGroup(_, _, caption, _):
            return caption.isEmpty ? nil : .paragraph(bodyParagraph(caption))
        }
    }
}

public func richTextPlainPreview(from page: InstantPage) -> (text: String, entities: [MessageTextEntity]) {
    let (blocks, media) = richTextOutgoing(from: page)
    if case let .plain(text, entities) = composeRichMessage(from: blocks, media: media) { return (text, entities) }
    var lines: [String] = []
    var entities: [MessageTextEntity] = []
    var offset = 0
    func append(_ line: String, pre: Bool = false) {
        let len = (line as NSString).length
        if pre { entities.append(MessageTextEntity(range: offset ..< offset + len, type: .Pre(language: nil))) }
        lines.append(line)
        offset += len + 1
    }
    func flatten(_ blocks: [RichTextOutgoingBlock]) {
        for block in blocks {
            switch block {
            case let .paragraph(p): append(p.runs.map(\.text).joined())
            case let .pullQuote(pq): append(pq.text)
            case let .blockQuote(children, _): flatten(children)
            case let .code(c): append(c.text, pre: true)
            case let .table(t):
                for row in t.rows {
                    append(row.cells.map { cell in
                        cell.blocks.compactMap { if case let .paragraph(p) = $0 { return p.runs.map(\.text).joined() }; return nil }.joined(separator: " ")
                    }.joined(separator: "\t"))
                }
            case let .media(_, _, caption, _), let .mediaGroup(_, _, caption, _):
                if !caption.isEmpty { append(caption.map(\.text).joined()) }
            case let .buttonRow(row): append(row.buttons.map(\.labelText).joined(separator: " "))
            }
        }
    }
    flatten(blocks)
    return (lines.joined(separator: "\n"), entities)
}

private func normalizedBlocks(_ blocks: [RichTextOutgoingBlock], media: [String: Media]) -> [RichTextOutgoingBlock] {
    var out: [RichTextOutgoingBlock] = []
    for block in blocks {
        switch block {
        case .paragraph, .table, .code, .pullQuote, .blockQuote, .buttonRow: out.append(block)
        case let .media(kind, mediaID, caption, _):
            if renderableMediaKinds.contains(kind), media[mediaID] != nil { out.append(block) }
            else if !caption.isEmpty { out.append(.paragraph(bodyParagraph(caption))) }
        case let .mediaGroup(kind, mediaIDs, caption, spoilers):
            let keep = mediaIDs.indices.filter { media[mediaIDs[$0]] != nil }
            if !keep.isEmpty {
                out.append(.mediaGroup(kind: kind, mediaIDs: keep.map { mediaIDs[$0] }, caption: caption,
                                       spoilers: keep.map { $0 < spoilers.count ? spoilers[$0] : false }))
            } else if !caption.isEmpty {
                out.append(.paragraph(bodyParagraph(caption)))
            }
        }
    }
    return trimmedTrailingEmpty(out)
}

private func trimmedTrailingEmpty(_ blocks: [RichTextOutgoingBlock]) -> [RichTextOutgoingBlock] {
    var out = blocks
    while case let .paragraph(p)? = out.last,
          p.list == nil, p.style == .body, p.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        out.removeLast()
    }
    return out
}

private func paragraphNeedsRichLayout(_ p: ParagraphBlock) -> Bool {
    p.list != nil || (p.style != .body && p.style != .caption)
        || p.runs.contains { $0.attributes.formula != nil || $0.attributes.button != nil }
}

private func documentNeedsRichLayout(_ blocks: [RichTextOutgoingBlock]) -> Bool {
    blocks.contains { block in
        switch block {
        case .table, .media, .mediaGroup, .buttonRow, .pullQuote: return true
        case let .paragraph(p): return paragraphNeedsRichLayout(p)
        case let .blockQuote(children, _):
            return children.contains { child in
                guard case let .paragraph(p) = child else { return true }
                return paragraphNeedsRichLayout(p)
            }
        case let .code(code): return code.runs.contains { $0.attributes.button != nil }
        }
    }
}

private func richText(from run: TextRun) -> RichText? {
    var attributes = run.attributes
    var result: RichText
    if let button = attributes.button {
        if case let .url(url) = button.action, url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard !button.labelText.isEmpty else { return nil }
            result = .plain(button.labelText)
            attributes.highlight = nil
            attributes.link = nil
        } else {
            result = .textButton(instantPageButton(from: button))
        }
    } else if let latex = attributes.formula, !latex.isEmpty {
        return .formula(latex: latex)
    } else if let emoji = attributes.emoji {
        let alt = emoji.altText ?? ""
        if let fileId = Int64(emoji.id) { return .textCustomEmoji(fileId: fileId, alt: alt) }
        return alt.isEmpty ? nil : .plain(alt)
    } else {
        guard !run.text.isEmpty else { return nil }
        result = .plain(run.text)
    }
    if attributes.inlineCode { result = .fixed(result) }
    if attributes.strikethrough { result = .strikethrough(result) }
    if attributes.underline { result = .underline(result) }
    if attributes.italic { result = .italic(result) }
    if attributes.bold { result = .bold(result) }
    if attributes.highlight != nil { result = .marked(result) }
    if let link = attributes.link { result = ChatInputRichTextEditorLink.parse(link).richText(result) }
    if attributes.spoiler { result = .textSpoiler(text: result) }
    return result
}

private func richText(from runs: [TextRun]) -> RichText {
    let parts = runs.compactMap(richText(from:))
    if parts.isEmpty { return .empty }
    return parts.count == 1 ? parts[0] : .concat(parts)
}

private func instantCaption(_ runs: [TextRun]) -> InstantPageCaption { InstantPageCaption(text: richText(from: runs), credit: .empty) }

private func pullQuoteAuthorCaption(_ author: [TextRun]) -> RichText {
    richText(from: author.map { var r = $0; r.attributes.bold = true; r.attributes.italic = true; return r })
}

private func pullQuoteAuthorRuns(fromCaption caption: RichText) -> [TextRun] {
    runs(from: caption).map { var r = $0; r.attributes.bold = false; r.attributes.italic = false; return r }
}

private func buildInstantPage(from blocks: [RichTextOutgoingBlock], media: [String: Media]) -> InstantPage {
    var pageMedia: [MediaId: Media] = [:]
    let pageBlocks = buildPageBlocks(from: blocks, media: media, pageMedia: &pageMedia)
    return InstantPage(blocks: pageBlocks, media: pageMedia.mapValues(EngineMedia.init), isComplete: true, rtl: false, url: "", views: nil)
}

private func buildPageBlocks(from blocks: [RichTextOutgoingBlock], media: [String: Media], pageMedia: inout [MediaId: Media]) -> [InstantPageBlock] {
    var pageBlocks: [InstantPageBlock] = []
    var index = 0
    while index < blocks.count {
        switch blocks[index] {
        case let .paragraph(paragraph):
            if paragraph.list != nil {
                var run: [ParagraphBlock] = []
                while index < blocks.count, case let .paragraph(next) = blocks[index], next.list != nil {
                    run.append(next)
                    index += 1
                }
                pageBlocks.append(contentsOf: buildListBlocks(from: run[...]))
                continue
            }
            pageBlocks.append(headingOrParagraphBlock(paragraph))
        case let .table(table): pageBlocks.append(tableBlock(table))
        case let .code(code): pageBlocks.append(.preformatted(text: richText(from: code.runs), language: code.language))
        case let .pullQuote(pq): pageBlocks.append(.pullQuote(text: richText(from: pq.runs), caption: pullQuoteAuthorCaption(pq.author)))
        case let .blockQuote(children, collapsed):
            pageBlocks.append(.blockQuote(blocks: buildPageBlocks(from: children, media: media, pageMedia: &pageMedia), caption: .empty, collapsed: collapsed))
        case let .buttonRow(row):
            let configured = row.buttons.filter { !richTextButtonIsBlankPlaceholder($0) }
            if !configured.isEmpty {
                pageBlocks.append(.buttonRow(alignment: instantPageRowAlignment(from: row.alignment), buttons: configured.map(instantPageButton(from:))))
            }
        case let .media(kind, mediaID, caption, spoiler):
            if let block = singleMediaBlock(kind: kind, media: media[mediaID], caption: instantCaption(caption), spoiler: spoiler, pageMedia: &pageMedia) {
                pageBlocks.append(block)
            }
        case let .mediaGroup(kind, mediaIDs, caption, spoilers):
            let items = mediaIDs.enumerated().compactMap { i, mid in
                let kind = (media[mid] as? TelegramMediaFile)?.isVideo == true ? "video" : "image"
                return singleMediaBlock(kind: kind, media: media[mid], caption: instantCaption([]),
                                        spoiler: i < spoilers.count ? spoilers[i] : false, pageMedia: &pageMedia)
            }
            if !items.isEmpty {
                let cap = instantCaption(caption)
                pageBlocks.append(kind == "slideshow" ? .slideshow(items: items, caption: cap) : .collage(items: items, caption: cap))
            }
        }
        index += 1
    }
    return pageBlocks
}

private func singleMediaBlock(kind: String, media: Media?, caption: InstantPageCaption, spoiler: Bool, pageMedia: inout [MediaId: Media]) -> InstantPageBlock? {
    guard let media else { return nil }
    if kind == "map" {
        guard let map = media as? TelegramMediaMap else { return nil }
        return .map(latitude: map.latitude, longitude: map.longitude, zoom: 15, dimensions: PixelDimensions(width: 640, height: 320), caption: caption)
    }
    guard let id = media.id else { return nil }
    let block: InstantPageBlock
    switch kind {
    case "image": block = .image(id: id, caption: caption, url: nil, webpageId: nil, spoiler: spoiler)
    case "video": block = .video(id: id, caption: caption, autoplay: false, loop: false, spoiler: spoiler)
    case "audio": block = .audio(id: id, caption: caption)
    case "file" where media is TelegramMediaFile: block = .document(id: id, caption: caption)
    default: return nil
    }
    pageMedia[id] = media
    return block
}

private func headingOrParagraphBlock(_ paragraph: ParagraphBlock) -> InstantPageBlock {
    let text = richText(from: paragraph.runs)
    if let level = headingStyles.firstIndex(of: paragraph.style) { return .heading(text: text, level: Int32(level + 1)) }
    return paragraph.style == .pullQuote ? .pullQuote(text: text, caption: .empty) : .paragraph(text)
}

private func buildListBlocks(from paragraphs: ArraySlice<ParagraphBlock>) -> [InstantPageBlock] {
    var result: [InstantPageBlock] = []
    var index = paragraphs.startIndex
    while index < paragraphs.endIndex {
        let baseLevel = paragraphs[index].list?.level ?? 0
        let baseMarker = paragraphs[index].list?.marker ?? .bullet
        var items: [InstantPageListItem] = []
        while index < paragraphs.endIndex,
              (paragraphs[index].list?.level ?? 0) == baseLevel,
              (paragraphs[index].list?.marker ?? .bullet) == baseMarker {
            let text = richText(from: paragraphs[index].runs)
            let checked: Bool? = baseMarker == .checklist ? (paragraphs[index].list?.checked ?? false) : nil
            index += 1
            let childStart = index
            while index < paragraphs.endIndex, (paragraphs[index].list?.level ?? 0) > baseLevel { index += 1 }
            if index > childStart {
                items.append(.blocks([.paragraph(text)] + buildListBlocks(from: paragraphs[childStart ..< index]), nil, checked))
            } else {
                items.append(.text(text, nil, checked))
            }
        }
        result.append(.list(items: items, ordered: baseMarker == .ordered))
    }
    return result
}

private func tableBlock(_ table: TableBlock) -> InstantPageBlock {
    let rows = table.rows.map { row in
        InstantPageTableRow(cells: row.cells.map { cell in
            let h: TableHorizontalAlignment = cell.horizontalAlignment == .center ? .center : (cell.horizontalAlignment == .right ? .right : .left)
            let v: TableVerticalAlignment = cell.verticalAlignment == .middle ? .middle : (cell.verticalAlignment == .bottom ? .bottom : .top)
            return InstantPageTableCell(text: cellRichText(cell), header: row.isHeader, alignment: h, verticalAlignment: v, colspan: 1, rowspan: 1)
        })
    }
    return .table(title: .empty, rows: rows, bordered: table.bordered, striped: false, compact: table.compact)
}

private func cellRichText(_ cell: Cell) -> RichText {
    let paragraphs = cell.blocks.compactMap { block -> RichText? in
        if case let .paragraph(paragraph) = block { return richText(from: paragraph.runs) }
        return nil
    }
    if paragraphs.isEmpty { return .empty }
    if paragraphs.count == 1 { return paragraphs[0] }
    var joined: [RichText] = []
    for (offset, text) in paragraphs.enumerated() {
        if offset > 0 { joined.append(.plain("\n")) }
        joined.append(text)
    }
    return .concat(joined)
}

public func secretChatRichTextFallback(from blocks: [RichTextOutgoingBlock]) -> (text: String, entities: [MessageTextEntity])? {
    func textRuns(_ runs: [TextRun]) -> [TextRun] {
        runs.compactMap { run in
            guard run.attributes.button == nil else { return nil }
            guard let formula = run.attributes.formula else { return run }
            var updated = run
            updated.text = formula
            updated.attributes.formula = nil
            return updated
        }
    }
    func paragraph(_ runs: [TextRun]) -> [RichTextOutgoingBlock] {
        let runs = textRuns(runs)
        return runs.isEmpty ? [] : [.paragraph(ParagraphBlock(id: .generate(), runs: runs))]
    }
    func flatten(_ blocks: [RichTextOutgoingBlock], inQuote: Bool = false) -> [RichTextOutgoingBlock] {
        blocks.flatMap { block -> [RichTextOutgoingBlock] in
            switch block {
            case let .paragraph(value): return paragraph(value.runs)
            case let .code(value):
                let runs = textRuns(value.runs)
                if inQuote { return paragraph(runs) }
                return runs.isEmpty ? [] : [.code(CodeBlock(id: value.id, language: value.language, runs: runs))]
            case let .pullQuote(value):
                let body = paragraph(value.runs), author = paragraph(value.author)
                return (inQuote || body.isEmpty) ? body + author : [.blockQuote(children: body, collapsed: false)] + author
            case let .blockQuote(children, collapsed):
                let body = flatten(children, inQuote: true)
                return (inQuote || body.isEmpty) ? body : [.blockQuote(children: body, collapsed: collapsed)]
            case let .table(value):
                return value.rows.flatMap { row in
                    var runs: [TextRun] = []
                    for (index, cell) in row.cells.enumerated() {
                        if index > 0 { runs.append(TextRun(text: "\t")) }
                        for (i, inner) in flatten(cell.blocks.compactMap(RichTextOutgoingBlock.init(core:)), inQuote: true).enumerated() {
                            if i > 0 { runs.append(TextRun(text: " ")) }
                            if case let .paragraph(value) = inner { runs.append(contentsOf: value.runs) }
                        }
                    }
                    return paragraph(runs)
                }
            case let .media(_, _, caption, _), let .mediaGroup(_, _, caption, _): return paragraph(caption)
            case .buttonRow: return []
            }
        }
    }
    let result = buildEntityMessage(from: trimmedTrailingEmpty(flatten(blocks)))
    return result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : result
}

private func buildEntityMessage(from blocks: [RichTextOutgoingBlock]) -> (text: String, entities: [MessageTextEntity]) {
    let text = NSMutableString(string: "")
    var attributes: [ChatTextInputAttribute] = []
    var isFirst = true
    func nextBlock() {
        if !isFirst { text.append("\n") }
        isFirst = false
    }
    func appendRuns(_ runs: [TextRun]) {
        for run in runs {
            let attrs = run.attributes
            if attrs.formula != nil || attrs.button != nil { continue }
            if let emoji = attrs.emoji {
                guard let alt = emoji.altText, !alt.isEmpty else { continue }
                let start = text.length
                text.append(alt)
                if let fileId = Int64(emoji.id) { attributes.append(.animated(start ..< text.length, "\(UInt32.random(in: .min ... .max))", fileId, nil, nil)) }
                continue
            }
            guard !run.text.isEmpty else { continue }
            let start = text.length
            text.append(run.text)
            let range = start ..< text.length
            if attrs.bold { attributes.append(.bold(range)) }
            if attrs.italic { attributes.append(.italic(range)) }
            if attrs.inlineCode { attributes.append(.code(range)) }
            if attrs.strikethrough { attributes.append(.strikethrough(range)) }
            if attrs.underline { attributes.append(.underline(range)) }
            if attrs.spoiler { attributes.append(.spoiler(range)) }
            if let link = attrs.link {
                switch ChatInputRichTextEditorLink.parse(link) {
                case let .mention(peerId): attributes.append(.uid(range, peerId.id._internalGetInt64Value()))
                case let .date(date, format): attributes.append(.date(range, date, format: format))
                case let .url(url): attributes.append(.url(range, url))
                }
            }
        }
    }
    for block in blocks {
        switch block {
        case let .paragraph(paragraph):
            nextBlock()
            appendRuns(paragraph.runs)
        case let .blockQuote(children, collapsed):
            nextBlock()
            let start = text.length
            var innerFirst = true
            for child in children {
                guard case let .paragraph(p) = child else { continue }
                if !innerFirst { text.append("\n") }
                innerFirst = false
                appendRuns(p.runs)
            }
            if text.length > start { attributes.append(.quote(start ..< text.length, collapsed)) }
        case let .code(code):
            nextBlock()
            let start = text.length
            text.append(code.text)
            if text.length > start { attributes.append(.pre(start ..< text.length, code.language)) }
        case .table, .media, .mediaGroup, .pullQuote, .buttonRow: break
        }
    }
    let state = ChatTextInputState(inputText: text as String, selectionRange: 0 ..< 0, attributes: attributes)
    return (state.inputText, state.messageTextEntities())
}

public func extractingAIFormulas(_ blocks: [Block]) -> [Block] {
    blocks.map { block in
        switch block {
        case .paragraph(var p): p.runs = extractingFormulaRuns(p.runs); return .paragraph(p)
        case .pullQuote(var pq): pq.runs = extractingFormulaRuns(pq.runs); return .pullQuote(pq)
        case .details(var d): d.title = extractingFormulaRuns(d.title); d.children = extractingAIFormulas(d.children); return .details(d)
        case .blockQuote(var bq): bq.children = extractingAIFormulas(bq.children); return .blockQuote(bq)
        case .table(var t):
            t.rows = t.rows.map { var r = $0; r.cells = r.cells.map { var c = $0; c.blocks = extractingAIFormulas(c.blocks); return c }; return r }
            return .table(t)
        case .media, .code, .buttonRow: return block
        }
    }
}

private func extractingFormulaRuns(_ runs: [TextRun]) -> [TextRun] {
    var out: [TextRun] = []
    for run in runs {
        guard run.attributes.formula == nil, run.attributes.emoji == nil, !run.attributes.inlineCode else { out.append(run); continue }
        let segments = latexSegments(in: run.text)
        guard segments.contains(where: { $0.latex != nil }) else { out.append(run); continue }
        for segment in segments {
            if let latex = segment.latex {
                var a = run.attributes; a.formula = latex
                out.append(TextRun(text: "\u{FFFC}", attributes: a))
            } else if !segment.text.isEmpty {
                out.append(TextRun(text: segment.text, attributes: run.attributes))
            }
        }
    }
    return out
}

private struct LatexSegment {
    let text: String
    let latex: String?
}

private func latexSegments(in text: String) -> [LatexSegment] {
    let chars = Array(text)
    var segments: [LatexSegment] = []
    var plain = ""
    var i = 0
    func flushPlain() {
        if !plain.isEmpty { segments.append(LatexSegment(text: plain, latex: nil)); plain = "" }
    }
    func findCloser(_ first: Character, _ second: Character?, from: Int, allowNewlines: Bool) -> Int? {
        var j = from
        let width = second == nil ? 1 : 2
        while j <= chars.count - width {
            if chars[j] == "\\" && first != "\\" { j += 2; continue }
            if !allowNewlines && chars[j] == "\n" { return nil }
            if chars[j] == first, second == nil || (j + 1 < chars.count && chars[j + 1] == second) { return j }
            j += 1
        }
        return nil
    }
    func isInlineLatex(_ content: String) -> Bool {
        guard !content.isEmpty, content.count <= 200,
              let first = content.first, let last = content.last, !first.isWhitespace, !last.isWhitespace else { return false }
        return content.contains(where: { "\\^_{}=".contains($0) }) || content.count <= 3
    }
    func emitLatex(_ latex: String, next: Int) -> Bool {
        guard !latex.isEmpty else { return false }
        flushPlain()
        segments.append(LatexSegment(text: "", latex: latex))
        i = next
        return true
    }
    while i < chars.count {
        let c = chars[i]
        if c == "\\", i + 1 < chars.count {
            let next = chars[i + 1]
            if (next == "[" || next == "("), let end = findCloser("\\", next == "[" ? "]" : ")", from: i + 2, allowNewlines: true),
               emitLatex(String(chars[(i + 2)..<end]).trimmingCharacters(in: .whitespacesAndNewlines), next: end + 2) { continue }
            if next == "$" { plain.append("\\$"); i += 2; continue }
        } else if c == "$" {
            if i + 1 < chars.count, chars[i + 1] == "$" {
                if let end = findCloser("$", "$", from: i + 2, allowNewlines: true),
                   emitLatex(String(chars[(i + 2)..<end]).trimmingCharacters(in: .whitespacesAndNewlines), next: end + 2) { continue }
            } else if let end = findCloser("$", nil, from: i + 1, allowNewlines: false), end + 1 == chars.count || ![chars[i + 1], chars[end + 1]].allSatisfy(("0" ... "9").contains) {
                let content = String(chars[(i + 1)..<end])
                if isInlineLatex(content), emitLatex(content.trimmingCharacters(in: .whitespaces), next: end + 1) { continue }
            }
        }
        plain.append(c)
        i += 1
    }
    flushPlain()
    return segments
}
