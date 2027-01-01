import Foundation
import ChatCore
import InputDataUI
import LoomApp
import TelegramCore
import TelegramTheme

extension ChatLoomHistoryList {
    func messageProgress(_ id: EngineMessage.Id) -> LoomSpinnerBinding? {
        guard drawnMessageRow(id) != nil else { return nil }
        return LoomSpinnerBinding { [weak self] active in
            self?.setMessageWait(id, active: active)
        }
    }

    func republishMessageWaits() {
        guard let view = loomView else { return }
        var fields: [String: Value] = [:]
        for id in messageWaits.keys {
            guard let (key, item) = drawnMessageRow(id), let width = drawnWidth?.points else { continue }
            fields["\(key)"] = Self.messageWaitValue(item, row: CGRect(x: 0, y: 0, width: width, height: Self.height(item)))
        }
        view.set("pend", .record(LoomRecord(fields)))
    }

    private func setMessageWait(_ id: EngineMessage.Id, active: Bool) {
        let count = (messageWaits[id] ?? 0) + (active ? 1 : -1)
        messageWaits[id] = count > 0 ? count : nil
        republishMessageWaits()
    }

    private func drawnMessageRow(_ id: EngineMessage.Id) -> (key: Int, item: ChatHistoryMessageRow)? {
        for key in order {
            guard let item = item(for: key) as? ChatHistoryMessageRow,
                  item.message?.id == id || item.messages.contains(where: { $0.id == id }) else { continue }
            return (key, item)
        }
        return nil
    }

    static func messageWaitValue(_ item: ChatHistoryMessageRow, row: CGRect) -> Value {
        let color = item.presentation.chat.bubble(item.isIncoming, item.isBubbled).link
        return .record([
            "row": ChatLoomDrawnRecord.rect(row), "bubble": ChatLoomDrawnRecord.rect(item.drawnBubbleFrame(rowWidth: row.width)),
            "bubbled": .bool(item.isBubbled), "radius": .double(MessageBubbleShape.current.radius),
            "ink": ChatLoomDrawnRecord.color(color), "alpha": .double(color.alphaComponent),
            "motion": .bool(ChatLoomDrawnLinkProgress.motion)
        ])
    }
}
