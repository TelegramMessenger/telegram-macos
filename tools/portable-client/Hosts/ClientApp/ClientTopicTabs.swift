import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientTopicTabs {
    enum Action: Equatable { case open(Int64?), menu(Int64), list, pin([Int64]) }

    let screen: Screen
    private let peerId: PeerId
    private let watch = MetaDisposable()
    private var topics: [ClientTopic] = []
    private var isReady = false
    private var selected: Int64?

    init(_ app: ClientApp, topics: ClientTopics, media: ClientMedia, place: PeerAndThreadId, act: @escaping (Action) -> Void) throws {
        (peerId, selected) = (place.peerId, place.threadId)
        let measure = ClientMeasure()
        screen = try app.screen("chat.header.monoforum", background: "card", libraries: { libraries in
            measure.install(libraries)
            libraries.implementAction("chats.setPinnedTopics") { arguments, _ in
                if let ids = arguments.last?.asList?.compactMap(\.asInt), !ids.isEmpty { act(.pin(ids.map(Int64.init))) }
            }
        })
        measure.screen = screen
        screen.draw { [weak screen] name, canvas, rect in topics.draw(name, canvas, rect, on: screen) }
        screen.resized = { [weak screen] in screen?.show(["width": .double(Double($0.width))]) }
        screen.emitted = { [weak self] name, arguments in
            let index = arguments.last?.asInt ?? 0, topic = self.flatMap { $0.topics.indices.contains(index - 1) ? $0.topics[index - 1].id : nil }
            switch name {
            case "toggleMonoforum": act(.list)
            case "selectMonoforum": if index == 0 || topic != nil { act(.open(topic)) }
            case "monoforumMenu": if let topic { act(.menu(topic)) }
            default: return false
            }
            return true
        }
        watch.set((topics.forum(peerId) |> deliverOnMainQueue).start(next: { [weak self] forum in
            guard let self else { return }
            (self.topics, isReady) = (forum.topics, isReady || !forum.isLoading)
            present()
        }))
    }

    deinit { watch.dispose() }

    func select(_ topic: Int64?) {
        selected = topic
        present()
    }

    private func present() {
        let items = topics.enumerated().map { index, topic in
            LoomAppData.topic(id: topic.id, key: String(topic.id), index: index + 1, title: topic.data.info.title, peerTitle: "", media: ClientTopicIcon.plain(topic.id, topic.data.info), pinnedIndex: topic.isPinned ? index : nil,
                              closed: topic.data.isClosed, muted: topic.isMuted, unreadCount: Int(topic.data.incomingUnreadCount), monochrome: false)
        }
        let panel = LoomAppData.topicSnapshot(ready: isReady, items: items, hasForum: false, forumManagedByUser: false, sidebar: false, newTopicId: Message.newTopicThreadId)
        screen.show(["panel": .record(panel.merging(["peerId": .string(String(peerId.toInt64())), "scale": .double(Double(Screen.scale)), "selectedId": selected.map { .int(Int($0)) } ?? .null]))])
    }
}
