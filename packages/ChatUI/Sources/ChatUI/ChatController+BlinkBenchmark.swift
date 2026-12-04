#if LOOM_BENCH
import Foundation
import Postbox
import HostedRows

extension ChatController {
    private func benchmarkDrawnItem(_ id: MessageId) -> (host: ChatLoomHistoryListHost, item: HostedRowItem, key: Int)? {
        guard let host = genericView.loomHistoryList else { return nil }
        for index in 0 ..< host.model.count {
            let item = host.model.item(at: index)
            guard (item as? ChatHistoryMessageRow)?.message?.id == id, let key = host.list.drawnKey(for: item) else { continue }
            return (host, item, key)
        }
        return nil
    }

    public func benchmarkRepublishDrawn(_ ids: [MessageId]) -> Bool {
        let found = ids.compactMap(benchmarkDrawnItem)
        guard let host = found.first?.host else { return false }
        host.list.republishDrawn(keys: Set(found.map(\.key)))
        return true
    }

    public func benchmarkFocusDrawn(_ id: MessageId) -> Bool {
        guard let found = benchmarkDrawnItem(id) else { return false }
        return found.host.list.focusAnimation(found.item, text: nil, range: nil)
    }
}
#endif
