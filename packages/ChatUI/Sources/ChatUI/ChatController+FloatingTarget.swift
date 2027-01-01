import Foundation
import PlatformServices
import LoomUI
import TelegramCore
import InputDataUI
import LoomCore
import TelegramTheme

public struct ChatFloatingMessageTarget {
    public let message: EngineMessage
    public let rect: NSRect
    public let view: any LoomPageView
    public let cornerRadius: CGFloat
    public let bubble: Value?
}

extension ChatController {
    public func floatingMessageTarget(atWindowPoint windowPoint: NSPoint) -> ChatFloatingMessageTarget? {
        guard isLoaded(), mode.customChatContents == nil, page?.view.window?.contentView != nil else {
            return nil
        }
        return genericView.loomHistoryList.list.floatingMessageTarget(atWindowPoint: windowPoint)
    }
}

extension ChatLoomHistoryList {
    private static let dropLayout: LoomLayoutPlan = {
        let source = LoomScreenSource.bundled(id: "chat.history.target", bundle: .module)
        guard let document = try? source.bundledDocument() else { preconditionFailure("Missing history drop layout") }
        return LoomLayoutPlan(document: document)
    }()

    func floatingMessageTarget(atWindowPoint point: NSPoint) -> ChatFloatingMessageTarget? {
        guard let view = loomView else { return nil }
        let local = view.convert(point, from: nil)
        guard view.visibleRect.contains(local),
              let hit = realizedRow(at: local),
              let item = item(for: hit.key) as? ChatHistoryMessageRow else { return nil }

        let space = drawnSpace(key: hit.key, rect: hit.rect)
        var message = item.messages.last ?? item.message
        var cellFrame: Value = .null
        if item.messages.count > 1, let cell = drawnVisualRegion(key: hit.key, local: space.local(local)),
           let id = cell.message, let member = item.messages.first(where: { $0.id == id }) {
            message = member
            cellFrame = ChatLoomDrawnRecord.rect(space.root(cell.frame))
        }
        guard let message else { return nil }
        let bubble = space.root(item.drawnBubbleFrame(rowWidth: hit.rect.width))
        let target = Self.dropLayout.evaluate("target", [
            ChatLoomDrawnRecord.rect(hit.rect), ChatLoomDrawnRecord.rect(bubble), cellFrame,
            ChatLoomDrawnRecord.rect(view.visibleRect), ChatLoomDrawnRecord.bubbleFacts(item), .bool(space.rightToLeft)
        ])
        guard target["visible"] == .bool(true) else { return nil }
        let shape = target["shape"].flatMap { $0 == .null ? nil : $0 }
        return ChatFloatingMessageTarget(message: EngineMessage(message), rect: view.convert(target.frame("rect"), to: nil), view: view,
                                         cornerRadius: target.dimension("radius"), bubble: shape)
    }
}
