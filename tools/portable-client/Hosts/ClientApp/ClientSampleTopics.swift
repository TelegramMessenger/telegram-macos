import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientSampleTopics: ClientTopicStore {
    private let account: Account

    init(_ account: Account) { self.account = account }

    private func change<T>(_ body: @escaping (Transaction) -> T) -> Signal<T, ClientFailure> {
        account.postbox.transaction(body) |> delay(0.3, queue: .mainQueue()) |> castError(ClientFailure.self)
    }

    private func update(_ id: PeerId, _ topic: Int64, _ body: @escaping (inout MessageHistoryThreadData) -> Void) -> Signal<Never, ClientFailure> {
        change { transaction in
            guard let known = transaction.getMessageHistoryThreadInfo(peerId: id, threadId: topic), var data = known.data.get(MessageHistoryThreadData.self) else { return }
            body(&data)
            if let entry = CodableEntry(data) { transaction.setMessageHistoryThreadInfo(peerId: id, threadId: topic, info: StoredMessageHistoryThreadInfo(data: entry, summary: known.summary)) }
        } |> ignoreValues
    }

    func icons() -> Signal<[StickerPackItem], NoError> { account.postbox.transaction { ClientSample.topicIcons($0) } }

    func create(_ id: PeerId, title: String, color: Int32, icon: Int64?) -> Signal<Int64, ClientFailure> {
        let own = account.peerId
        return change { ClientSample.addTopic($0, id, own: own, title: title, color: color, icon: icon) }
    }

    func edit(_ id: PeerId, _ topic: Int64, title: String, icon: Int64?) -> Signal<Never, ClientFailure> {
        update(id, topic) { $0.info = EngineMessageHistoryThread.Info(title: title, icon: icon, iconColor: $0.info.iconColor) }
    }

    func hide(_ id: PeerId, _ topic: Int64, _ isHidden: Bool) -> Signal<Never, ClientFailure> { update(id, topic) { $0.isHidden = isHidden } }

    func setForum(_ id: PeerId, _ isForum: Bool, tabs: Bool, sidebar: Bool) -> Signal<Never, ClientFailure> {
        change { transaction in
            guard let channel = transaction.getPeer(id) as? TelegramChannel else { return }
            var flags = channel.flags
            for (flag, isOn) in [(.isForum, isForum), (.displayForumAsTabs, tabs), (.displayForumAsSidebar, sidebar)] as [(TelegramChannelFlags, Bool)] {
                isOn ? flags.formUnion(flag) : flags.subtract(flag)
            }
            transaction.updatePeersInternal([channel.withUpdatedFlags(flags)]) { $1 }
        } |> ignoreValues
    }
}
