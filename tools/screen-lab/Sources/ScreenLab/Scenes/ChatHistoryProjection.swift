import ChatHistoryModel
import ChatUI
import Foundation
import Postbox
import TelegramTheme

extension ChatHistoryScene {
    static func projectionBench(printRows: Bool) -> Bool {
        Bootstrap.install()
        prepare()
        guard let context = LabAccount.context else { return false }
        let messages = ChatOpenLoomBench.messages(count: 1000, peer: peer, forwardSource: other, accountPeerId: context.peerId)
        let cases: [(String, Int, ChatItemRenderType, Bool)] = [
            ("bubble80", 80, .bubble, false),
            ("bubble400", 400, .bubble, false),
            ("bubble1000", 1000, .bubble, false),
            ("days400", 400, .bubble, true),
            ("list400", 400, .list, false),
        ]
        for (name, count, renderType, separateDays) in cases {
            let history = messages.prefix(count).enumerated().map { index, sample in
                let message = separateDays ? sample : sample.withUpdatedTimestamp(1_700_000_000 + Int32(index))
                return MessageHistoryEntry(message: message, isRead: index < count / 2, location: nil, monthLocation: nil,
                                           attributes: MutableMessageHistoryEntryAttributes(authorIsContact: true))
            }
            func project() -> [ChatHistoryEntry] {
                messageEntries(history, location: .peer(peer.id), maxReadIndex: history[count / 2 - 1].message.index,
                               dayGrouping: true, renderType: renderType, groupingPhotos: true, chatTheme: theme, accountPeerId: context.peerId)
            }
            let expected = project()
            guard expected.flatMap(\.messages).map(\.id) == history.map(\.message.id) else { return false }
            if printRows {
                for entry in expected {
                    if case let .MessageEntry(message, _, read, _, item, forward, _) = entry {
                        print("\(name) row \(message.id.id) \(item) \(String(describing: forward)) read=\(read)")
                    } else {
                        print("\(name) row \(entry.stableId) \(entry.index)")
                    }
                }
            }
            var samples: [Double] = []
            for _ in 0 ..< 7 {
                let start = Measure.counters().instructions
                let entries = project()
                samples.append(Measure.counters().instructions - start)
                guard entries.count == expected.count else { return false }
            }
            let median = samples.sorted()[samples.count / 2]
            guard median > 0 else { return false }
            print("\(name) mainMInstr=\(median) rows=\(expected.count)")
        }
        return true
    }
}
