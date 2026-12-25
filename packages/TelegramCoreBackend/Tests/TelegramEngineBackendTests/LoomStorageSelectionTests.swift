import Postbox
import TelegramCore
import XCTest
@testable import TelegramEngineBackend

final class LoomStorageSelectionTests: XCTestCase {
    private typealias Snapshot = LoomStorageUsageSession.Snapshot

    private func message(_ id: MessageId) -> EngineMessage {
        EngineMessage(Message(stableId: UInt32(id.id), stableVersion: 0, id: id, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil,
                              timestamp: id.id, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "",
                              attributes: [], media: [], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [],
                              associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:]))
    }

    private func chat(_ id: PeerId) -> EnginePeer {
        .legacyGroup(TelegramGroup(id: id, title: "", photo: [], participantCount: 0, role: .member, membership: .Member, flags: [],
                                   defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0))
    }

    func testSelectionKeepsItsSizeAndClearingLooksUpEachMessageOnce() {
        let chats = (1...6).map { PeerId(Int64($0)) }
        for _ in 0..<200 {
            let ids = chats.flatMap { chat in (1...20).map { MessageId(peerId: chat, namespace: 0, id: $0) } }
            let visible = Set(chats.filter { _ in Int.random(in: 0..<4) > 0 })
            var checks = 0
            func some(_ part: Int) -> [MessageId] { ids.filter { _ in Int.random(in: 0..<part) == 0 } }
            func sized(_ ids: [MessageId]) -> [MessageId: Int64] { Dictionary(uniqueKeysWithValues: ids.map { ($0, Int64.random(in: 1...1_000)) }) }
            func stats() -> StorageUsageStats {
                let photos = sized(some(5)), files = sized(some(5))
                return StorageUsageStats(categories: [
                    .photos: .init(size: photos.values.reduce(0, +), messages: photos),
                    .files: .init(size: files.values.reduce(0, +), messages: files),
                ])
            }
            var snapshot = Snapshot()
            snapshot.visibility = LoomTelegramReadVisibility(hiddenPeerIds: [], isPrivate: false) { checks += 1; return visible.contains($0) }
            snapshot.rawMessages = Dictionary(uniqueKeysWithValues: ids.filter { _ in Bool.random() }.map { ($0, message($0)) })
            snapshot.msgSizes = sized(some(2))
            snapshot.ignoreMsgIds = Set(some(6))
            snapshot.selectedMessages = Set(some(3))
            snapshot.selectedPeers = Set(chats.shuffled().prefix(3))
            snapshot.allStats = AllStorageUsageStats(deviceAvailableSpace: 0, deviceFreeSpace: 0, totalStats: StorageUsageStats(categories: [:]),
                                                     peers: Dictionary(uniqueKeysWithValues: chats.dropLast().map { ($0, .init(peer: chat($0), stats: stats())) }))

            let shown = snapshot.rawMessages.filter { !snapshot.ignoreMsgIds.contains($0.key) && visible.contains($0.key.peerId) }
            let kept = snapshot.selectedPeers.flatMap { chat in
                snapshot.allStats?.peers[chat].map { Snapshot.msgIds($0.stats).subtracting(snapshot.selectedMessages) } ?? []
            }
            let result = snapshot.selectionToClear
            XCTAssertLessThanOrEqual(checks, snapshot.selectedMessages.count + kept.count)
            XCTAssertEqual(result.messages.map(\.id), snapshot.selectedMessages.compactMap { shown[$0]?.id })
            XCTAssertEqual(result.excluded.map(\.id).sorted(), kept.compactMap { shown[$0]?.id }.sorted())
            XCTAssertEqual(Set(snapshot.messages.keys), Set(shown.keys))

            var size: Int64 = 0, inChats: Set<MessageId> = []
            for stats in snapshot.selectedPeers.compactMap({ snapshot.allStats?.peers[$0]?.stats }) {
                let ids = Snapshot.msgIds(stats), sizes = Snapshot.msgSizes(stats)
                size += Snapshot.totalCount(stats) - ids.subtracting(snapshot.selectedMessages).reduce(0) { $0 + (sizes[$1] ?? 0) }
                inChats.formUnion(ids)
            }
            size += snapshot.selectedMessages.subtracting(inChats).reduce(0) { $0 + (snapshot.msgSizes[$1] ?? 0) }
            XCTAssertEqual(snapshot.selectedSize, size)
        }
    }
}
