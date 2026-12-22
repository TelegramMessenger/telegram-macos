import LoomCore
import Foundation
import ChatCore
import ChatDrawnRows
import InputTextView
import Postbox
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import PlatformServices
import ChatModeTypes

public enum ChatCardText {
    case spans(ChatTextSpans)
    case emoji(ChatTextSpans)

    public init(_ text: String, color: PlatformColor, font: LoomFont, entities: [MessageTextEntity] = [],
                associatedMedia: [MediaId: Media] = [:], isPremium _: Bool = false, strike: Bool = false) {
        let source = text as NSString
        let emoji = entities.compactMap { entity -> (range: NSRange, fileId: Int64)? in
            guard case let .CustomEmoji(_, fileId) = entity.type else { return nil }
            let lower = min(max(0, entity.range.lowerBound), source.length)
            let upper = min(max(lower, entity.range.upperBound), source.length)
            return lower < upper ? (NSRange(location: lower, length: upper - lower), fileId) : nil
        }.sorted { $0.range.location > $1.range.location }
        guard !emoji.isEmpty else {
            self = .spans(ChatTextSpans(segments: [.init(text, strike: strike)], color: color, font: font))
            return
        }
        var placed: [(range: NSRange, fileId: Int64)] = []
        for item in emoji where placed.last.map({ item.range.upperBound <= $0.range.location }) ?? true { placed.append(item) }
        var result = ChatTextSpans("", color: color, font: font)
        var cursor = 0
        for item in placed.reversed() {
            if item.range.location > cursor {
                result = result.appending(ChatTextSpans(segments: [.init(source.substring(with: NSRange(location: cursor, length: item.range.location - cursor)), strike: strike)],
                                                        color: color, font: font))
            }
            let file = associatedMedia[MediaId(namespace: Namespaces.Media.CloudFile, id: item.fileId)] as? TelegramMediaFile
            result = result.appending(ChatTextSpans.customEmoji(item.fileId, file: file, color: color, font: font, text: source.substring(with: item.range)))
            cursor = NSMaxRange(item.range)
        }
        if cursor < source.length {
            result = result.appending(ChatTextSpans(segments: [.init(source.substring(from: cursor), strike: strike)], color: color, font: font))
        }
        self = .emoji(result)
    }

    public var string: String {
        switch self {
        case let .spans(source), let .emoji(source): return source.string
        }
    }
}

public struct ChatCompactTodoCard {
    public struct Option {
        public let item: TelegramMediaTodo.Item
        public let name: ChatDrawnSelectableText
        public let author: ChatDrawnSelectableText?
        public let isSelected: Bool
        public let peer: EnginePeer?
        let row: LoomRecord
    }

    public struct Source {
        public let todo: TelegramMediaTodo
        public let canFinish: Bool
        public let isIncoming: Bool
        public let isBubbled: Bool
        public let title: ChatCardText
        public let type: ChatTextSpans
        public let total: ChatTextSpans
        public let options: [(item: TelegramMediaTodo.Item, name: ChatCardText, author: ChatTextSpans?, isSelected: Bool, peer: EnginePeer?)]
    }

    public static let maxWidth: CGFloat = 320
    public static let leftOptionInset: CGFloat = 46
    private static let layout = ChatPresentationDocument("chat.todo.layout", bundle: .module)
    let plan: LoomRecord
    public static let bubbleContentInset: CGFloat = 11

    public let source: Source
    public let width: CGFloat
    public let title: ChatDrawnSelectableText
    public let type: ChatDrawnSelectableText
    public let total: ChatDrawnSelectableText
    public let options: [Option]
    public let contentSize: CGSize

    public static func canFinish(_ todo: TelegramMediaTodo, message: Message, context: any AccountContextProtocol) -> Bool {
        todo.flags.contains(.othersCanComplete) || message.author?.id == context.peerId
    }

    public static func handles(_ message: Message, context _: any AccountContextProtocol) -> Bool {
        guard let todo = message.media.first as? TelegramMediaTodo, !todo.items.isEmpty, !todo.text.isEmpty else { return false }
        return todo.items.allSatisfy { !$0.text.isEmpty }
    }

    public static func source(_ message: Message, context: any AccountContextProtocol, presentation: TelegramPresentationTheme, isIncoming: Bool, isBubbled: Bool = true) -> Source? {
        guard handles(message, context: context), let todo = message.media.first as? TelegramMediaTodo else { return nil }
        let chat = presentation.chat
        let textColor = chat.bubble(isIncoming, isBubbled).text
        let grayColor = chat.bubble(isIncoming, isBubbled).grayText
        let isGroup = todo.flags.contains(.othersCanComplete)
        let canFinish = canFinish(todo, message: message, context: context)
        let emoji = !LockdownContentPolicy.restricts(message)
        let options = todo.items.map { item in
            let completion = todo.completions.first(where: { $0.id == item.id })
            let name = ChatCardText(item.text, color: textColor, font: .normal(.text), entities: emoji ? item.entities : [],
                                    associatedMedia: message.associatedMedia, isPremium: context.isPremium, strike: !canFinish && completion != nil)
            let author: ChatTextSpans? = isGroup ? completion.flatMap { message.peers[$0.completedBy] }.flatMap { peer in
                peer.displayTitle.isEmpty ? nil : ChatTextSpans(peer.displayTitle, color: grayColor, font: .normal(.small))
            } : nil
            let peer = isGroup ? completion.flatMap { message.peers[$0.completedBy] }.map(EnginePeer.init) : nil
            return (item: item, name: name, author: author, isSelected: completion != nil, peer: peer)
        }
        let type = isGroup ? L.chat.messageTodoTitleGroup : L.chat.messageTodoTitleSingle
        let title = ChatCardText(todo.text, color: textColor, font: .medium(.text), entities: emoji ? todo.textEntities : [],
                                 associatedMedia: message.associatedMedia, isPremium: context.isPremium)
        return Source(todo: todo, canFinish: canFinish, isIncoming: isIncoming, isBubbled: isBubbled,
                      title: title,
                      type: .init(type, color: grayColor, font: .normal(12)),
                      total: .init(L.chat.messageTodoTotal("\(todo.completions.count)", "\(todo.items.count)"), color: grayColor, font: .normal(12)),
                      options: options)
    }

    public static func make(_ source: Source, blockWidth: CGFloat) -> Self? {
        let width = min(blockWidth, maxWidth)
        let textWidth = width - bubbleContentInset
        guard let title = text(source.title, maxWidth: textWidth),
              let type = ChatHostSelectableText(source.type, width: textWidth, lines: 1),
              let total = ChatHostSelectableText(source.total, width: textWidth, lines: 1) else { return nil }
        var labels: [(name: ChatDrawnSelectableText, author: ChatDrawnSelectableText?)] = []
        for option in source.options {
            guard let name = text(option.name, maxWidth: width - leftOptionInset) else { return nil }
            var author: ChatDrawnSelectableText?
            if let string = option.author {
                guard let layout = ChatHostSelectableText(string, width: width - leftOptionInset, lines: 1) else { return nil }
                author = layout
            }
            labels.append((name, author))
        }
        let size = ChatHistoryStatus.size
        let tasks: [Value] = labels.map { ["name": size($0.name.layoutSize), "author": .bool($0.author != nil)] }
        let facts: [Value] = [.double(width), size(title.layoutSize), size(type.layoutSize), .list(tasks), size(total.layoutSize),
                              .double(ChatHistoryMetrics.defaultContentInnerInset), .double(leftOptionInset)]
        guard case let .record(plan)? = layout.value("measure", facts, slot: "plan"),
              case let .list(rows)? = plan["rows"], rows.count == labels.count else { return nil }
        var options: [Option] = []
        for (index, option) in source.options.enumerated() {
            guard case let .record(row) = rows[index] else { return nil }
            options.append(Option(item: option.item, name: labels[index].name, author: labels[index].author,
                                  isSelected: option.isSelected, peer: option.peer, row: row))
        }
        return Self(plan: plan, source: source, width: width, title: title, type: type, total: total, options: options,
                    contentSize: CGSize(width: plan.dimension("w"), height: plan.dimension("h")))
    }

    private static func text(_ source: ChatCardText, maxWidth: CGFloat) -> ChatDrawnSelectableText? {
        guard maxWidth > 0 else { return nil }
        switch source {
        case let .spans(spans): return ChatHostSelectableText(spans, width: maxWidth)
        case let .emoji(spans): return spans.paragraph.layout(width: maxWidth).selectable(alwaysStaticItems: true)
        }
    }

    public func forceRightLine(_ content: CGSize, right: CGSize) -> Bool {
        let size = total.layoutSize
        guard size.width > 0 else { return false }
        return content.width - (content.width / 2 + size.width / 2) < right.width + 10
    }

    public func optionIndex(at point: CGPoint) -> Int? {
        options.firstIndex { option in
            CGRect(x: 0, y: option.row.dimension("hit"), width: contentSize.width, height: option.row.dimension("h")).contains(point)
        }
    }
}
