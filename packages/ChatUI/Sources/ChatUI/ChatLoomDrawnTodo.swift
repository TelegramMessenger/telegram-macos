import Cocoa
import LoomUI
import Postbox
import TelegramCore
import TelegramTheme
import TGUIKit

enum ChatLoomDrawnTodo {
    static let selectionX: CGFloat = 13
    static let avatarX: CGFloat = 23
    static let avatarSide: CGFloat = 17
    static let authorShift: CGFloat = -8
    static let crossfade: Double = 0.2

    static func optionOffsets(_ options: [ChatTodoLoomOption], start: CGFloat) -> [CGFloat] {
        var y = start
        var result: [CGFloat] = []
        for (index, option) in options.enumerated() {
            result.append(y - (index > 0 ? ChatTodoActions.loomSpaceBetweenOptions : 0))
            y += option.contentSize.height
            if index != options.count - 1 { y += ChatTodoActions.loomSpaceBetweenOptions }
        }
        return result
    }

    static func totalY(_ options: [ChatTodoLoomOption], start: CGFloat, inner: CGFloat) -> CGFloat {
        var y = start
        for (index, option) in options.enumerated() {
            y += option.contentSize.height
            if index != options.count - 1 { y += ChatTodoActions.loomSpaceBetweenOptions }
        }
        return y + inner
    }

    struct Card {
        let presentation: TelegramPresentationTheme
        let isIncoming: Bool
        let isBubbled: Bool
        let title: ChatDrawnSelectableText
        let type: ChatDrawnSelectableText
        let total: ChatDrawnSelectableText?
        let options: [ChatTodoLoomOption]
        let contentSize: CGSize
    }

    static func selectionImage(_ option: ChatTodoLoomOption, card: Card) -> CGImage {
        let chat = card.presentation.chat
        let icons = card.presentation.icons
        if option.canFinish {
            return option.isSelected ? chat.pollSelection(card.isIncoming, card.isBubbled, icons: icons)
                : chat.pollOptionUnselectedImage(card.isIncoming, card.isBubbled)
        }
        return option.isSelected ? chat.todoSelected(card.isIncoming, card.isBubbled, icons: icons)
            : chat.todoSelection(card.isIncoming, card.isBubbled, icons: icons)
    }

    static func plainCopy(_ text: ChatDrawnSelectableText) -> ChatDrawnSelectableText {
        guard let layout = text as? TextViewLayout else { return text }
        return ChatLoomDrawnPoll.plainCopy(layout)
    }

    static func draw(_ card: Card, chrome: inout ChatLoomDrawnChrome) -> ChatLoomTextBubble? {
        let additionInset: CGFloat = 6
        let inset: CGFloat = 11
        let node = card.isBubbled
            ? CGRect(x: chrome.frame.minX + (card.isIncoming ? additionInset : 0), y: chrome.content.minY,
                     width: chrome.frame.width - additionInset, height: card.contentSize.height)
            : chrome.content.offsetBy(dx: -inset, dy: 0)
        guard ChatLoomDrawnChrome.valid(node) else { return nil }
        let inner = ChatHistoryMetrics.defaultContentInnerInset
        let type = card.type

        chrome.anchor("todo", node)
        let title = plainCopy(card.title)
        let titlePoint = CGPoint(x: node.minX + inset, y: node.minY)
        guard let body = chrome.body(title, at: titlePoint) else { return nil }
        chrome.anchor("todo:title", CGRect(origin: titlePoint, size: title.layoutSize))
        var y = title.layoutSize.height + inner
        guard chrome.add("tt", type, at: CGPoint(x: node.minX + inset, y: node.minY + y)) != nil else { return nil }
        y += type.layoutSize.height + inner

        let options = card.options
        let offsets = optionOffsets(options, start: y)
        let border = card.presentation.chat.pollOptionBorder(card.isIncoming, card.isBubbled)
        for (index, option) in options.enumerated() {
            let frame = CGRect(x: node.minX, y: node.minY + offsets[index], width: node.width, height: option.contentSize.height)
            guard ChatLoomDrawnChrome.valid(frame) else { return nil }
            let h = frame.height
            let nameSize = option.nameText.layoutSize
            let nameY = round((h - nameSize.height) / 2) + (option.author != nil ? authorShift : 0)
            let namePoint = CGPoint(x: frame.minX + option.leftOptionInset, y: frame.minY + nameY)
            let borderRect = CGRect(x: frame.minX + option.leftOptionInset, y: frame.minY + h - .borderSize,
                                    width: frame.width - option.leftOptionInset, height: .borderSize)
            guard chrome.element(.rect("todoBorder\(index)", borderRect, color: border)) else { return nil }
            if let peer = option.peer, option.canFinish {
                let avatar = CGRect(x: frame.minX + avatarX, y: frame.minY + round((h - avatarSide) / 2), width: avatarSide, height: avatarSide)
                let photo = peer._asPeer().smallProfileImage?.resource.id.stringRepresentation ?? ""
                let name = ChatLoomDrawnRichImages.avatar(peer._asPeer(), token: "todo_\(peer.id.toInt64())_\(photo)", font: .avatar(8))
                guard chrome.element(.source("todoAvatar\(index)", name, avatar, mode: "stretch")) else { return nil }
            }
            let check = selectionImage(option, card: card)
            let checkSize = check.backingSize
            var checkElement = ChatLoomDrawnGeneratedImages.element("todoCheck\(index)", check,
                                                           CGRect(x: frame.minX + selectionX, y: frame.minY + round((h - checkSize.height) / 2), width: checkSize.width, height: checkSize.height),
                                                           mode: "center")
            checkElement.animation = crossfade
            guard chrome.element(checkElement) else { return nil }
            guard chrome.add("to\(index)", plainCopy(option.nameText), at: namePoint) != nil else { return nil }
            if let author = option.author {
                guard chrome.add("ta\(index)", author, at: CGPoint(x: frame.minX + option.leftOptionInset, y: namePoint.y + nameSize.height)) != nil else { return nil }
            }
            chrome.anchor("todo:item:\(index)", frame)
        }

        if let total = card.total {
            let totalY = totalY(options, start: y, inner: inner)
            let x = floorToScreenPixels(System.backingScale, (node.width - total.layoutSize.width) / 2)
            guard chrome.add("tv", total, at: CGPoint(x: node.minX + x, y: node.minY + totalY)) != nil else { return nil }
        }
        return chrome.bubble(body: body)
    }

    static func corpusMedia(_ i: Int32, chat: PeerId) -> [Media] {
        let items: [TelegramMediaTodo.Item] = (0 ..< 4).map { index in
            TelegramMediaTodo.Item(text: ["Buy milk", "Book tickets for the trip", "Call the plumber", "Send the quarterly report to the whole team before Friday"][index], entities: [], id: Int32(index + 1))
        }
        let done = Int(i % 3)
        let completions = items.prefix(done).map { TelegramMediaTodo.Completion(id: $0.id, date: 1_700_000_000, completedBy: chat) }
        let flags: TelegramMediaTodo.Flags = i % 2 == 0 ? [.othersCanComplete] : []
        return [TelegramMediaTodo(flags: flags, text: "Checklist \(i)", textEntities: [], items: items, completions: Array(completions))]
    }
}
