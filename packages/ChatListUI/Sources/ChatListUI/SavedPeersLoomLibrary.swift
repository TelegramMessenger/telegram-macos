import BasicAlerts
import LockdownDialogs
import AppAnalytics
import ChatHistoryModel
import HiddenChats
import Localization
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils
import TGUIKit

public final class SavedPeersMediaSearch: PeerMediaSearchable {
    private let state = Promise<SearchState>(.init(state: .None, request: nil))
    private var focused = false

    public init() {}

    fileprivate var query: Signal<String, NoError> {
        state.get() |> map(\.request) |> distinctUntilChanged
    }

    public var mediaSearchValue: Signal<MediaSearchState, NoError> {
        state.get() |> map { MediaSearchState(state: $0, animated: true, isLoading: false) }
    }

    public func toggleSearch() {
        setSearchValue(.single(.init(state: focused ? .None : .Focus, request: nil)))
    }

    public func setSearchValue(_ value: Signal<SearchState, NoError>) {
        state.set(value |> deliverOnMainQueue |> beforeNext { [weak self] in self?.focused = $0.state == .Focus })
    }
}

enum SavedPeersLoomLibrary {
    static func make(context: any AccountContextProtocol, search: SavedPeersMediaSearch) -> ChatListLoomLibrary.Screen {
        let screen = ChatListLoomLibrary.make(context: context)
        let libraries = screen.libraries
        let images = screen.images
        let hiddenChats = HiddenChatsContext.context(for: context.account)
        let reorder = ReorderRequest()

        libraries.implementSource("savedPeers.query") { _, _, update in
            let disposable = search.query.start(next: { update(.string($0)) })
            return { disposable.dispose() }
        }
        libraries.implementSource("savedPeers.search") { args, _, update in
            guard let query = args.first?.asString, !query.isEmpty else {
                update(searchRecord(query: "", peers: []))
                return {}
            }
            let results = context.engine.messages.searchLocalSavedMessagesPeers(peerId: context.peerId, query: query, indexNameMapping: [:])
            let disposable = (combineLatest(results, hiddenChats.visibility) |> deliverOnMainQueue).start(next: { peers, visibility in
                let visible = peers.filter { visibility.isVisible($0.id) }
                images.update(visible.map { $0._asPeer() })
                update(searchRecord(query: query, peers: visible))
            })
            return { disposable.dispose() }
        }
        libraries.implement("savedPeers.isFrozen") { _ in
            .bool(context.isFrozen)
        }
        libraries.implementAction("savedPeers.trackMenu") { args, _ in
            switch args.first?.asString {
            case "open":
                Analytics.shared.send(AnalyticsEvents.menuOpen(menu: .chatListItem, screen: .chatSavedChats, via: .rightClick))
            case "delete":
                Analytics.shared.send(AnalyticsEvents.menuSelect(chatListItem: .delete, screen: .chatSavedChats))
            default:
                break
            }
        }
        libraries.implementAction("savedPeers.preview") { args, _ in
            guard !context.isFrozen, let id = args.first?.asString.flatMap(Int64.init) else { return }
            ChatListRowItem.previewSavedChat(peerId: context.peerId, threadId: id, context: context)
        }
        libraries.implementAction("savedPeers.openInWindow") { _, _ in
            guard !context.isFrozen else { return }
            AppActions.perform(.chatListOpenPeerInNewWindow, context, context.peerId)
        }
        libraries.implementAction("savedPeers.pin") { args, call in
            guard !context.isFrozen, let id = args.first?.asString.flatMap(Int64.init), let pinned = args.dropFirst().first else { return }
            Analytics.shared.send(AnalyticsEvents.menuSelect(chatListItem: pinned.isTruthy ? .unpin : .pin, screen: .chatSavedChats))
            let signal = context.engine.peers.toggleForumChannelTopicPinned(id: context.peerId, threadId: id)
            _ = (signal |> deliverOnMainQueue).startStandalone(error: { error in
                switch error {
                case let .limitReached(count):
                    call.send("pinError", [.int(count)])
                default:
                    call.send("pinError", [.null])
                }
            })
        }
        libraries.implementAction("savedPeers.reorder") { args, _ in
            guard !context.isFrozen, let ids = args.first?.asList else { return }
            let visible = ids.compactMap { Int64($0.text) }
            let visibleSet = Set(visible)
            guard visible.count == ids.count, visibleSet.count == visible.count else { return }
            let signal = context.engine.peers.getForumChannelPinnedTopics(id: context.peerId)
                |> castError(SetForumChannelTopicPinnedError.self)
                |> mapToSignal { current -> Signal<Never, SetForumChannelTopicPinnedError> in
                    guard visibleSet.isSubset(of: Set(current)) else { return .complete() }
                    var reordered = visible.makeIterator()
                    let merged = current.map { visibleSet.contains($0) ? reordered.next() ?? $0 : $0 }
                    return context.engine.peers.setForumChannelPinnedTopics(id: context.peerId, threadIds: merged)
                }
            reorder.disposable.set(signal.start())
        }
        libraries.implementAction("savedPeers.unhide") { args, _ in
            guard !context.isFrozen, let id = args.first?.asString.flatMap(Int64.init) else { return }
            let peerId = PeerId(id)
            guard hiddenChats.current.privatePeerIds?.contains(peerId) == true else { return }
            _ = hiddenChats.unhide([peerId]).start()
        }
        libraries.implementAction("savedPeers.delete") { args, _ in
            guard !context.isFrozen, let id = args.first?.asString.flatMap(Int64.init) else { return }
            let title = L.confirm.delete
            let text = L.chat.contextDeleteSaved
            let information = [context.myPeer?.compactDisplayTitle ?? "", text].filter { !$0.isEmpty }.joined(separator: "\n\n")
            _ = confirmLockdownDestructiveActionSignal(for: context.window, title: title, information: information, action: title).start(next: { confirmed in
                guard confirmed, !context.isFrozen else { return }
                _ = context.engine.peers.removeForumChannelThread(id: context.peerId, threadId: id).start()
                AppActions.perform(.chatCloseDeletedSavedChat, context, id)
            })
        }
        return screen
    }

    static func searchRecord(query: String, peers: [EnginePeer]) -> Value {
        .record([
            "query": .string(query),
            "items": .list(peers.map { peer in
                var fields: [String: Value] = ["id": .string(String(peer.id.toInt64()))]
                switch peer {
                case let .user(user):
                    if user.id.isAnonymousSavedMessages {
                        fields["anonymous"] = .bool(true)
                    } else if let firstName = user.firstName, let lastName = user.lastName {
                        fields["fullName"] = .string(firstName + " " + lastName)
                    } else {
                        fields["names"] = .list([
                            user.firstName.map(Value.string) ?? .null,
                            user.lastName.map(Value.string) ?? .null,
                            user.phone.map(Value.string) ?? .null,
                        ])
                    }
                case let .legacyGroup(group):
                    fields["title"] = .string(group.title)
                case let .channel(channel):
                    fields["title"] = .string(channel.title)
                case let .community(community):
                    fields["title"] = .string(community.title)
                case .secretChat:
                    break
                }
                return .record(fields)
            }),
        ])
    }

    private final class ReorderRequest {
        let disposable = MetaDisposable()

        deinit {
            disposable.dispose()
        }
    }
}
