import Cocoa
import InlineStickerLayer
import Localization
import Postbox
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TGUIKit

struct ChatCompactTodoCard {
    struct Option {
        let item: TelegramMediaTodo.Item
        let name: ChatDrawnSelectableText
        let author: ChatDrawnSelectableText?
        let isSelected: Bool
        let peer: EnginePeer?
        let contentSize: CGSize
    }

    struct Source {
        let todo: TelegramMediaTodo
        let message: Message
        let canFinish: Bool
        let isIncoming: Bool
        let isBubbled: Bool
        let title: NSAttributedString
        let type: NSAttributedString
        let total: NSAttributedString
        let options: [(item: TelegramMediaTodo.Item, name: NSAttributedString, author: NSAttributedString?, isSelected: Bool, peer: EnginePeer?)]
    }

    static let maxWidth: CGFloat = 320
    static let leftOptionInset: CGFloat = 46
    static let spaceBetweenOptions: CGFloat = 5
    static let bubbleContentInset: CGFloat = 11

    let source: Source
    let width: CGFloat
    let title: ChatDrawnSelectableText
    let type: ChatDrawnSelectableText
    let total: ChatDrawnSelectableText
    let options: [Option]
    let contentSize: CGSize

    static func canFinish(_ todo: TelegramMediaTodo, message: Message, context: any AccountContextProtocol) -> Bool {
        todo.flags.contains(.othersCanComplete) || message.author?.id == context.peerId
    }

    static func handles(_ message: Message, context: any AccountContextProtocol) -> Bool {
        guard let todo = message.media.first as? TelegramMediaTodo, !todo.items.isEmpty, !todo.text.isEmpty else { return false }
        return todo.items.allSatisfy { !$0.text.isEmpty }
    }

    static func source(_ message: Message, context: any AccountContextProtocol, presentation: TelegramPresentationTheme, isIncoming: Bool, isBubbled: Bool = true) -> Source? {
        guard handles(message, context: context), let todo = message.media.first as? TelegramMediaTodo else { return nil }
        let chat = presentation.chat
        let textColor = chat.textColor(isIncoming, isBubbled)
        let grayColor = chat.grayText(isIncoming, isBubbled)
        let isGroup = todo.flags.contains(.othersCanComplete)
        let canFinish = canFinish(todo, message: message, context: context)
        let emoji = !LockdownContentPolicy.restricts(message)
        let options = todo.items.map { item in
            let completion = todo.completions.first(where: { $0.id == item.id })
            let name = NSMutableAttributedString(attributedString: .initialize(string: item.text, color: textColor, font: .normal(.text)))
            if emoji {
                InlineStickerItem.apply(to: name, associatedMedia: message.associatedMedia, entities: item.entities, isPremium: context.isPremium)
            }
            if !canFinish, completion != nil {
                name.addAttribute(.strikethroughStyle, value: true, range: name.range)
                name.addAttribute(TextInputAttributes.strikethrough, value: true as NSNumber, range: name.range)
            }
            let author: NSAttributedString? = isGroup ? completion.flatMap { message.peers[$0.completedBy] }.flatMap { peer in
                peer.displayTitle.isEmpty ? nil : NSAttributedString.initialize(string: peer.displayTitle, color: grayColor, font: .normal(.small))
            } : nil
            let peer = isGroup ? completion.flatMap { message.peers[$0.completedBy] }.map(EnginePeer.init) : nil
            return (item: item, name: name as NSAttributedString, author: author, isSelected: completion != nil, peer: peer)
        }
        let type = isGroup ? L.chat.messageTodoTitleGroup : L.chat.messageTodoTitleSingle
        let title = NSMutableAttributedString(attributedString: .initialize(string: todo.text, color: textColor, font: .medium(.text)))
        if emoji {
            InlineStickerItem.apply(to: title, associatedMedia: message.associatedMedia, entities: todo.textEntities, isPremium: context.isPremium)
        }
        return Source(todo: todo, message: message, canFinish: canFinish, isIncoming: isIncoming, isBubbled: isBubbled,
                      title: title,
                      type: .initialize(string: type, color: grayColor, font: .normal(12)),
                      total: .initialize(string: L.chat.messageTodoTotal("\(todo.completions.count)", "\(todo.items.count)"), color: grayColor, font: .normal(12)),
                      options: options)
    }

    static func make(_ source: Source, blockWidth: CGFloat) -> Self? {
        let width = min(blockWidth, maxWidth)
        let textWidth = width - bubbleContentInset
        guard let title = text(source.title, maxWidth: textWidth, singleLine: false),
              let type = text(source.type, maxWidth: textWidth, singleLine: true),
              let total = text(source.total, maxWidth: textWidth, singleLine: true) else { return nil }
        var options: [Option] = []
        var maxOption: CGFloat = 0
        for option in source.options {
            guard let name = text(option.name, maxWidth: width - leftOptionInset, singleLine: false) else { return nil }
            var author: ChatDrawnSelectableText?
            if let string = option.author {
                guard let layout = text(string, maxWidth: width - leftOptionInset, singleLine: true) else { return nil }
                author = layout
            }
            let size = CGSize(width: name.layoutSize.width + leftOptionInset, height: 10 + name.layoutSize.height + spaceBetweenOptions)
            maxOption = max(maxOption, size.width)
            options.append(Option(item: option.item, name: name, author: author, isSelected: option.isSelected, peer: option.peer, contentSize: size))
        }
        let inner = ChatHistoryMetrics.defaultContentInnerInset
        var height = title.layoutSize.height + inner + type.layoutSize.height + inner
        height += options.reduce(0) { $0 + $1.contentSize.height } + CGFloat(options.count - 1) * spaceBetweenOptions
        height += inner + total.layoutSize.height
        let contentWidth = max(maxOption, title.layoutSize.width, type.layoutSize.width)
        return Self(source: source, width: width, title: title, type: type, total: total, options: options,
                    contentSize: CGSize(width: max(width, contentWidth), height: height))
    }

    private static func hasEmoji(_ string: NSAttributedString) -> Bool {
        var found = false
        string.enumerateAttribute(TextInputAttributes.embedded, in: NSRange(location: 0, length: string.length), options: []) { value, _, stop in
            if value != nil {
                found = true
                stop.pointee = true
            }
        }
        return found
    }

    private static func text(_ string: NSAttributedString, maxWidth: CGFloat, singleLine: Bool) -> ChatDrawnSelectableText? {
        guard maxWidth > 0 else { return nil }
        if hasEmoji(string) {
            let layout = TextViewLayout(string, maximumNumberOfLines: singleLine ? 1 : Int32.max, truncationType: .end, alwaysStaticItems: true)
            layout.measure(width: maxWidth)
            return layout
        }
        let decorations: ChatCompactTextLayout.Decorations? = !ChatCompactTextItem.plain(string)
            ? .init(strokeLinks: false, isDomainLink: { _, _ in false }, vouchedKeys: ChatLoomTextBubble.AttributeKeys.vouched([.entities]), highlight: nil) : nil
        guard let host = ChatCompactTextLayout.body(string, maxWidth: maxWidth, decorations: decorations, maxLines: singleLine ? 1 : nil) else { return nil }
        return ChatHostSelectableText(host: host, string: string, interactions: TextViewInteractions(), mayItems: false)
    }

    func forceRightLine(_ content: CGSize, right: CGSize) -> Bool {
        let size = total.layoutSize
        guard size.width > 0 else { return false }
        return content.width - (content.width / 2 + size.width / 2) < right.width + 10
    }

    func optionIndex(at point: CGPoint) -> Int? {
        let inner = ChatHistoryMetrics.defaultContentInnerInset
        var y = title.layoutSize.height + inner + type.layoutSize.height + inner
        for (index, option) in options.enumerated() {
            if index > 0 { y += Self.spaceBetweenOptions }
            if CGRect(x: 0, y: y, width: contentSize.width, height: option.contentSize.height).contains(point) { return index }
            y += option.contentSize.height
        }
        return nil
    }

    func drawn(presentation: TelegramPresentationTheme) -> ChatLoomDrawnTodo.Card {
        ChatLoomDrawnTodo.Card(presentation: presentation, isIncoming: source.isIncoming, isBubbled: source.isBubbled, title: title, type: type, total: total,
                               options: options.map { ChatTodoLoomOption(nameText: $0.name, author: $0.author, isSelected: $0.isSelected, canFinish: source.canFinish,
                                                                          peer: $0.peer, contentSize: $0.contentSize, leftOptionInset: Self.leftOptionInset) },
                               contentSize: contentSize)
    }
}
