import Foundation
import LoomCore; import PlatformServices
import ChatDrawnRows
import TelegramTheme
import LoomUI; import Colors

extension ChatCompactTodoCard {
    private func selectionImage(_ option: Option, presentation: TelegramPresentationTheme) -> LoomPixelImage {
        let chat = presentation.chat
        let icons = presentation.icons
        if source.canFinish {
            return option.isSelected ? chat.pollSelection(source.isIncoming, source.isBubbled, icons: icons)
                : chat.pollOptionUnselectedImage(source.isIncoming, source.isBubbled)
        }
        return option.isSelected ? chat.todoSelected(source.isIncoming, source.isBubbled, icons: icons)
            : chat.todoSelection(source.isIncoming, source.isBubbled, icons: icons)
    }

    public func draw(presentation: TelegramPresentationTheme, chrome: inout ChatLoomDrawnChrome) -> ChatLoomTextBubble? {
        let inset = Self.bubbleContentInset
        let node = source.isBubbled
            ? CGRect(x: chrome.frame.minX + (source.isIncoming ? 6 : 0), y: chrome.content.minY,
                     width: chrome.frame.width - 6, height: contentSize.height)
            : chrome.content.offsetBy(dx: -inset, dy: 0)
        guard ChatLoomDrawnChrome.valid(node) else { return nil }
        chrome.anchor("todo", node)
        let titlePoint = CGPoint(x: node.minX + inset, y: node.minY)
        guard let body = chrome.body(title, at: titlePoint) else { return nil }
        chrome.anchor("todo:title", CGRect(origin: titlePoint, size: title.layoutSize))
        guard chrome.add("tt", type, at: CGPoint(x: titlePoint.x, y: node.minY + plan.dimension("type"))) != nil else { return nil }
        let border = presentation.chat.bubble(source.isIncoming, source.isBubbled).pollOptionBorder
        for (index, option) in options.enumerated() {
            let row = option.row
            let frame = CGRect(x: node.minX, y: node.minY + row.dimension("y"), width: node.width, height: row.dimension("h"))
            guard ChatLoomDrawnChrome.valid(frame) else { return nil }
            let namePoint = CGPoint(x: frame.minX + Self.leftOptionInset, y: node.minY + row.dimension("name"))
            let borderRect = CGRect(x: namePoint.x, y: frame.maxY - .borderSize, width: frame.width - Self.leftOptionInset, height: .borderSize)
            guard chrome.element(.rect("todoBorder\(index)", borderRect, color: border)) else { return nil }
            if let peer = option.peer, source.canFinish {
                let avatar = row.frame("avatar").offsetBy(dx: node.minX, dy: node.minY)
                let photo = peer._asPeer().smallProfileImage?.resource.id.stringRepresentation ?? ""
                let name = ChatLoomDrawnRichImages.avatar(peer._asPeer(), token: "todo_\(peer.id.toInt64())_\(photo)", font: .avatar(8))
                guard chrome.element(.source("todoAvatar\(index)", name, avatar, mode: "stretch")) else { return nil }
            }
            let check = selectionImage(option, presentation: presentation)
            let checkSize = check.backingSize
            var checkElement = ChatLoomDrawnGeneratedImages.element("todoCheck\(index)", check,
                                                           CGRect(x: frame.minX + 13, y: frame.minY + round((frame.height - checkSize.height) / 2), width: checkSize.width, height: checkSize.height),
                                                           mode: "center")
            checkElement.animation = 0.2
            guard chrome.element(checkElement) else { return nil }
            guard chrome.add("to\(index)", option.name, at: namePoint) != nil else { return nil }
            if let author = option.author {
                guard chrome.add("ta\(index)", author, at: CGPoint(x: namePoint.x, y: node.minY + row.dimension("author"))) != nil else { return nil }
            }
            chrome.anchor("todo:item:\(index)", frame)
        }

        let x = floorToScreenPixels(System.backingScale, (node.width - total.layoutSize.width) / 2)
        guard chrome.add("tv", total, at: CGPoint(x: node.minX + x, y: node.minY + plan.dimension("total"))) != nil else { return nil }
        return chrome.bubble(body: body)
    }
}
