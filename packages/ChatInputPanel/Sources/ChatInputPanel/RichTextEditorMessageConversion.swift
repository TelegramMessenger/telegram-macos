import ChatCore
import Foundation
import TelegramCore
import TelegramRust
import Postbox
import RichTextEditorCore
import RichTextEditorViews
import InputView
import ChatModeTypes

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
    styledRichTextDocument(text: text, entities: entities) ?? Document(blocks: text.components(separatedBy: "\n").map { .paragraph(bodyParagraph($0.isEmpty ? [] : [TextRun(text: $0)])) })
}

private func styledRichTextDocument(text: String, entities: [MessageTextEntity]) -> Document? {
    let nsText = text as NSString
    var input: [UInt8] = [], linkKeys: [String: Int] = [:], links: [Int: String] = [:]
    func putU64(_ value: UInt64) { for s in stride(from: 0, to: 64, by: 8) { input.append(UInt8(truncatingIfNeeded: value >> s)) } }
    input.reserveCapacity(16 + nsText.length * 2 + entities.count * 25)
    putU64(UInt64(nsText.length))
    for u in text.utf16 { input.append(UInt8(u & 0xff)); input.append(UInt8(u >> 8)) }
    putU64(UInt64(entities.count))
    for (index, entity) in entities.enumerated() {
        var kind: UInt8 = 10, key = 0
        switch entity.type {
        case .Bold: kind = 0
        case .Italic: kind = 1
        case .Underline: kind = 2
        case .Strikethrough: kind = 3
        case .Code: kind = 4
        case .Spoiler: kind = 5
        case let .TextUrl(url): kind = 6; links[index] = url; key = linkKeys[url] ?? { let k = linkKeys.count; linkKeys[url] = k; return k }()
        case let .TextMention(peerId) where peerId.namespace == Namespaces.Peer.CloudUser:
            let url = "tg://user?id=\(peerId.id._internalGetInt64Value())"
            kind = 6; links[index] = url; key = linkKeys[url] ?? { let k = linkKeys.count; linkKeys[url] = k; return k }()
        case let .FormattedDate(format, date):
            let url = ChatInputRichTextEditorLink.dateLink(date, format)
            kind = 6; links[index] = url; key = linkKeys[url] ?? { let k = linkKeys.count; linkKeys[url] = k; return k }()
        case .CustomEmoji: kind = 7
        case .BlockQuote: kind = 8
        case .Pre: kind = 9
        default: break
        }
        input.append(kind)
        putU64(UInt64(bitPattern: Int64(entity.range.lowerBound)))
        putU64(UInt64(bitPattern: Int64(entity.range.upperBound)))
        putU64(UInt64(key))
    }
    guard let bytes = telegram_draft_blocks(0, input, input.count).bytes else { return nil }
    var cursor = 0
    func nextInt() -> Int? {
        guard bytes.count - cursor >= 8 else { return nil }
        let v = (0 ..< 8).reduce(UInt64(0)) { $0 | UInt64(bytes[cursor + $1]) << ($1 * 8) }; cursor += 8; return Int(exactly: v)
    }
    guard let blockCount = nextInt() else { return nil }
    enum RawBlock { case quote(mark: Int, children: Range<Int>), code(Range<Int>, mark: Int), paragraph(runs: Range<Int>) }
    var rawBlocks: [RawBlock] = []; rawBlocks.reserveCapacity(blockCount)
    for _ in 0 ..< blockCount {
        guard cursor < bytes.count else { return nil }
        let kind = bytes[cursor]; cursor += 1
        guard let lo = nextInt(), let hi = nextInt(), lo <= hi else { return nil }
        switch kind {
        case 0: guard let m = nextInt(), let c0 = nextInt(), let c1 = nextInt(), c0 <= c1 else { return nil }; rawBlocks.append(.quote(mark: m, children: c0 ..< c1))
        case 1: guard let m = nextInt() else { return nil }; rawBlocks.append(.code(lo ..< hi, mark: m))
        case 2: guard let r0 = nextInt(), let r1 = nextInt(), r0 <= r1 else { return nil }; rawBlocks.append(.paragraph(runs: r0 ..< r1))
        default: return nil
        }
    }
    guard let runCount = nextInt() else { return nil }
    struct EmojiKey: Hashable { let mark, lo, hi: Int }
    var emojiRefs: [EmojiKey: EmojiRef] = [:], runs: [TextRun] = []
    runs.reserveCapacity(runCount)
    for _ in 0 ..< runCount {
        guard cursor < bytes.count else { return nil }
        let flags = bytes[cursor]; cursor += 1
        guard let lo = nextInt(), let hi = nextInt(), lo <= hi else { return nil }
        var attrs = CharacterAttributes.plain
        attrs.bold = flags & 1 != 0; attrs.italic = flags & 2 != 0; attrs.underline = flags & 4 != 0
        attrs.strikethrough = flags & 8 != 0; attrs.inlineCode = flags & 16 != 0; attrs.spoiler = flags & 32 != 0
        if flags & 64 != 0 { guard let m = nextInt() else { return nil }; attrs.link = links[m] }
        if flags & 128 != 0 {
            guard let m = nextInt(), let a0 = nextInt(), let a1 = nextInt(), m < entities.count, case let .CustomEmoji(_, fileId) = entities[m].type else { return nil }
            let key = EmojiKey(mark: m, lo: a0, hi: a1)
            attrs.emoji = emojiRefs[key] ?? {
                let ref = EmojiRef(id: "\(fileId)", instanceID: BlockID.generate().rawValue, altText: nsText.substring(with: NSRange(location: a0, length: a1 - a0)))
                emojiRefs[key] = ref; return ref
            }()
        }
        runs.append(TextRun(text: attrs.emoji != nil ? "\u{FFFC}" : nsText.substring(with: NSRange(location: lo, length: hi - lo)), attributes: attrs))
    }
    func build(_ range: Range<Int>) -> [Block] {
        var result: [Block] = [], i = range.lowerBound
        while i < range.upperBound {
            switch rawBlocks[i] {
            case let .quote(mark, children):
                let collapsed = mark < entities.count && { if case let .BlockQuote(c) = entities[mark].type { return c }; return false }()
                result.append(.blockQuote(BlockQuote(id: BlockID.generate(), children: build(children), collapsed: collapsed)))
                i = children.upperBound
            case let .code(textRange, mark):
                let language: String? = mark < entities.count ? { if case let .Pre(l) = entities[mark].type, l?.isEmpty == false { return l }; return nil }() : nil
                result.append(.code(CodeBlock(id: BlockID.generate(), language: language, runs: [TextRun(text: nsText.substring(with: NSRange(location: textRange.lowerBound, length: textRange.count)))])))
                i += 1
            case let .paragraph(runRange):
                result.append(.paragraph(bodyParagraph(Array(runs[runRange]))))
                i += 1
            }
        }
        return result
    }
    let blocks = build(0 ..< rawBlocks.count)
    return Document(blocks: blocks.isEmpty ? [.paragraph(bodyParagraph())] : blocks)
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
    switch RichTextMeaning.of(richText) {
    case .empty: return []
    case let .text(s): return s.isEmpty ? [] : [TextRun(text: s, attributes: attrs)]
    case let .parts(parts): return parts.flatMap { runs(from: $0, attrs) }
    case let .styled(style, inner): return styled(inner) { applyEditorStyle(style, to: &$0) }
    case let .linked(link, inner): return styled(inner) { attributes in
        if case let .date(date, format) = link {
            attributes.link = ChatInputRichTextEditorLink.dateLink(date, format)
        } else if link.isWritten, let target = link.target {
            attributes.link = target
        }
    }
    case let .anchored(_, inner, _), let .transparent(inner): return runs(from: inner, attrs)
    case let .atom(kind):
        switch kind {
        case let .formula(latex): return atom { $0.formula = latex }
        case let .customEmoji(fileId, alt): return atom { $0.emoji = EmojiRef(id: "\(fileId)", instanceID: BlockID.generate().rawValue, altText: alt.isEmpty ? nil : alt) }
        case let .button(button): return atom { $0.button = buttonRef(from: button) }
        case .image: return []
        }
    }
}

let editorMarkedHighlight = RGBAColor(red: 1.0, green: 0.86, blue: 0.2, alpha: 0.5)
let editorSuperscriptOffset = 6.0, editorSubscriptOffset = -4.0, editorMinimumScriptOffset = 1.0

private func applyEditorStyle(_ style: RichTextMeaning.Style, to attributes: inout CharacterAttributes) {
    switch style {
    case .bold: attributes.bold = true
    case .italic: attributes.italic = true
    case .underline: attributes.underline = true
    case .strikethrough: attributes.strikethrough = true
    case .fixed: attributes.inlineCode = true
    case .spoiler: attributes.spoiler = true
    case .marked: attributes.highlight = editorMarkedHighlight
    case .superscript: attributes.baselineOffset = editorSuperscriptOffset
    case .subscript: attributes.baselineOffset = editorSubscriptOffset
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
                    else if case let .formula(latex) = b { emit(.formula(latex: latex), style: .body, list: membership(checked)) }
                    else { handle(b) }
                }
            case .unknown: break
            }
        }
    }
    func handle(_ block: InstantPageBlock) {
        switch block {
        case let .paragraph(text), let .footer(text): emit(text, style: .body)
        case let .formula(latex): emit(.formula(latex: latex), style: .body)
        case let .heading(text, level): emit(text, style: headingStyles[min(max(Int(level), 1), 6) - 1])
        case let .title(text): emit(text, style: .heading1)
        case let .subheader(text): emit(text, style: .heading2)
        case let .kicker(text): emit(text, style: .heading3)
        case let .blockQuote(blocks, caption, collapsed):
            let author = runs(from: caption)
            result.append(.blockQuote(BlockQuote(id: BlockID.generate(), children: blocks.flatMap { coreBlocks(from: $0) } + (author.isEmpty ? [] : [.paragraph(bodyParagraph(author))]),
                                                 collapsed: collapsed ?? false)))
        case let .details(title, blocks, _):
            if !title.plainText.isEmpty { emit(.bold(title), style: .body) }
            blocks.forEach(handle)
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
    func emitMedia(_ kind: String, _ block: InstantPageBlock, caption: InstantPageCaption, spoiler: Bool = false) {
        guard let media = page.attachedMedia(block).first else { return }
        out.append(.media(kind: kind, mediaID: register(media), caption: runs(from: caption.text), spoiler: spoiler))
    }
    func emitGroup(_ kind: String, items: [InstantPageBlock], caption: InstantPageCaption) {
        let items: [(String, Bool)] = items.compactMap { item in
            switch item {
            case let .image(_, _, _, _, spoiler), let .video(_, _, _, _, spoiler):
                return page.attachedMedia(item).first.map { (register($0), spoiler) }
            default: return nil
            }
        }
        guard !items.isEmpty else { return }
        out.append(.mediaGroup(kind: kind, mediaIDs: items.map(\.0), caption: runs(from: caption.text), spoilers: items.map(\.1)))
    }
    func append(_ block: InstantPageBlock) {
        switch block {
        case let .image(_, caption, _, _, spoiler): emitMedia("image", block, caption: caption, spoiler: spoiler)
        case let .video(_, caption, _, _, spoiler): emitMedia("video", block, caption: caption, spoiler: spoiler)
        case let .audio(_, caption): emitMedia("audio", block, caption: caption)
        case let .document(_, caption): emitMedia("file", block, caption: caption)
        case let .map(_, _, _, _, caption): emitMedia("map", block, caption: caption)
        case let .collage(items, caption): emitGroup("collage", items: items, caption: caption)
        case let .slideshow(items, caption): emitGroup("slideshow", items: items, caption: caption)
        case let .details(title, blocks, expanded):
            out += outgoingBlocks(fromSelection: coreBlocks(from: .details(title: title, blocks: [], expanded: expanded)))
            blocks.forEach(append)
        default: out += outgoingBlocks(fromSelection: coreBlocks(from: block))
        }
    }
    page.blocks.forEach(append)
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
    func plain(_ runs: [TextRun]) -> String {
        runs.map { $0.attributes.formula ?? $0.attributes.emoji.map { $0.altText ?? "" } ?? $0.attributes.button.map { plain($0.label) } ?? $0.text }.joined()
    }
    func flatten(_ blocks: [RichTextOutgoingBlock]) {
        for block in blocks {
            switch block {
            case let .paragraph(p): append(plain(p.runs))
            case let .pullQuote(pq):
                append(plain(pq.runs))
                if !pq.author.isEmpty { append(plain(pq.author)) }
            case let .blockQuote(children, _): flatten(children)
            case let .code(c): append(c.text, pre: true)
            case let .table(t):
                for row in t.rows {
                    append(row.cells.map { cell in
                        cell.blocks.compactMap { if case let .paragraph(p) = $0 { return plain(p.runs) }; return nil }.joined(separator: " ")
                    }.joined(separator: "\t"))
                }
            case let .media(_, _, caption, _), let .mediaGroup(_, _, caption, _):
                if !caption.isEmpty { append(plain(caption)) }
            case let .buttonRow(row): append(row.buttons.map { plain($0.label) }.joined(separator: " "))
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
            return documentNeedsRichLayout(children) || children.contains { if case .blockQuote = $0 { return true } else { return false } }
        case let .code(code): return code.runs.contains { $0.attributes.button != nil }
        }
    }
}

private func richText(from run: TextRun) -> RichText? {
    var attributes = run.attributes
    var result: RichText
    var isAtom = true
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
        result = .formula(latex: latex)
    } else if let emoji = attributes.emoji {
        let alt = emoji.altText ?? ""
        guard let fileId = Int64(emoji.id) else { return alt.isEmpty ? nil : .plain(alt) }
        result = .textCustomEmoji(fileId: fileId, alt: alt)
    } else {
        guard !run.text.isEmpty else { return nil }
        result = .plain(run.text)
        isAtom = false
    }
    if attributes.inlineCode { result = .fixed(result) }
    if attributes.strikethrough { result = .strikethrough(result) }
    if attributes.underline { result = .underline(result) }
    if attributes.italic { result = .italic(result) }
    if attributes.bold { result = .bold(result) }
    if attributes.highlight != nil { result = .marked(result) }
    if !isAtom, let offset = attributes.baselineOffset, abs(offset) >= editorMinimumScriptOffset { result = offset > 0 ? .superscript(result) : .subscript(result) }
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
    if let latex = paragraph.standaloneFormulaLatex { return .formula(latex: latex) }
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
                            switch inner {
                            case let .paragraph(value): runs.append(contentsOf: value.runs)
                            case let .code(value): runs.append(contentsOf: value.runs)
                            default: break
                            }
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
            let content = attrs.emoji.map { $0.altText ?? "" } ?? run.text
            guard !content.isEmpty else { continue }
            let start = text.length
            text.append(content)
            let range = start ..< text.length
            if let fileId = attrs.emoji.flatMap({ Int64($0.id) }) { attributes.append(.animated(range, "\(UInt32.random(in: .min ... .max))", fileId, nil, nil)) }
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
    func append(_ blocks: [RichTextOutgoingBlock]) {
        for block in blocks {
            switch block {
            case let .paragraph(paragraph):
                nextBlock()
                appendRuns(paragraph.runs)
            case let .blockQuote(children, collapsed):
                nextBlock()
                let start = text.length
                isFirst = true
                append(children)
                isFirst = false
                if text.length > start { attributes.append(.quote(start ..< text.length, collapsed)) }
            case let .code(code):
                nextBlock()
                let start = text.length
                text.append(code.text)
                if text.length > start { attributes.append(.pre(start ..< text.length, code.language)) }
            case .table, .media, .mediaGroup, .pullQuote, .buttonRow: break
            }
        }
    }
    append(blocks)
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
