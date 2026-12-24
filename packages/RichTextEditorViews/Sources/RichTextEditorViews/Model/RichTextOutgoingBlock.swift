import RichTextEditorCore

public enum RichTextOutgoingBlock: Equatable {
    case paragraph(ParagraphBlock)
    case table(TableBlock)
    case code(CodeBlock)
    case pullQuote(PullQuote)
    indirect case blockQuote(children: [RichTextOutgoingBlock], collapsed: Bool)
    case media(kind: String, mediaID: String, caption: [RichTextEditorCore.TextRun], spoiler: Bool)
    case mediaGroup(kind: String, mediaIDs: [String], caption: [RichTextEditorCore.TextRun], spoilers: [Bool])
    case buttonRow(ButtonRowBlock)
}

public extension RichTextOutgoingBlock {
    init?(core: Block) {
        switch core {
        case .paragraph(let p): self = .paragraph(p)
        case .table(let t): self = .table(t)
        case .code(let c): self = .code(c)
        case .pullQuote(let pq): self = .pullQuote(pq)
        case .blockQuote(let bq):
            self = .blockQuote(children: bq.children.compactMap { RichTextOutgoingBlock(core: $0) }, collapsed: bq.collapsed)
        case .buttonRow(let r): self = .buttonRow(r)
        case .media: return nil
        case .details: return nil
        }
    }

    var coreBlock: Block? {
        switch self {
        case .paragraph(let p): return .paragraph(p)
        case .table(let t): return .table(t)
        case .code(let c): return .code(c)
        case .pullQuote(let pq): return .pullQuote(pq)
        case .blockQuote(let children, let collapsed):
            return .blockQuote(BlockQuote(id: BlockID.generate(), children: children.compactMap { $0.coreBlock }, collapsed: collapsed))
        case .buttonRow(let r): return .buttonRow(r)
        case .media, .mediaGroup: return nil
        }
    }
}
