import Foundation
import SwiftSignalKit

public struct PeerId: Hashable {
    let rawValue: Int64
    init(_ value: Int64) { rawValue = value }
    func toInt64() -> Int64 { rawValue }
}

__PEER_GROUP__

public protocol Peer {
    var id: PeerId { get }
    var associatedPeerId: PeerId? { get }
    var associatedPeerOverridesIdentity: Bool { get }
}

struct TestPeer: Peer, Equatable {
    let id: PeerId
    var associatedPeerId: PeerId? { nil }
    var associatedPeerOverridesIdentity: Bool { false }
    func _asPeer() -> TestPeer { self }
}

public enum MessageCounterKind { case mention }

__POSTBOX_PREDICATE__

struct EngineChatList: Equatable {
    struct RenderedPeer: Equatable {
        let peerId: PeerId
        var peer: TestPeer? { TestPeer(id: peerId) }
    }
    struct Item: Equatable {
        let renderedPeer: RenderedPeer
        init(_ id: Int64) { renderedPeer = .init(peerId: PeerId(id)) }
    }
    struct GroupItem: Equatable {
        let id: PeerGroupId
        let topMessage: Int?
        let items: [Item]
        let unreadCount: Int
    }
    struct AdditionalItem: Equatable { let item: Item }
    let items: [Item]
    let groupItems: [GroupItem]
    let additionalItems: [AdditionalItem]
    let hasEarlier: Bool
    let hasLater: Bool
    let isLoading: Bool
}

struct ChatListViewUpdate { var list: EngineChatList }

struct HiddenChatsArchiveState {}

struct HiddenChatsVisibility {
    var isPrivate = false
    var excluded: Set<Int64> = []
    func apply(to filter: ChatListFilter?) -> ChatListFilter? { filter }
    func apply(to list: EngineChatList, archive: HiddenChatsArchiveState) -> EngineChatList {
        func visible(_ item: EngineChatList.Item) -> Bool { !excluded.contains(item.renderedPeer.peerId.toInt64()) }
        let groups = list.groupItems.compactMap { group -> EngineChatList.GroupItem? in
            let previews = group.items.filter(visible)
            guard !previews.isEmpty else { return nil }
            let hidden = group.items.count - previews.count
            return .init(id: group.id, topMessage: nil, items: previews, unreadCount: group.unreadCount - hidden)
        }
        return .init(items: list.items.filter(visible), groupItems: groups, additionalItems: list.additionalItems.filter { visible($0.item) }, hasEarlier: list.hasEarlier, hasLater: list.hasLater, isLoading: list.isLoading)
    }
}

enum Namespaces {
    enum PeerGroup { static let archive = PeerGroupId.group(1) }
}

struct TestIncludedPeers: Equatable { let peers: [PeerId] }
struct TestFolderData: Equatable {
    let excludeArchived = false
    let includePeers = TestIncludedPeers(peers: [])
}

enum ChatListFilter: Equatable {
    case allChats
    case filter(Int32, Set<Int64>)
    var isAllChats: Bool { self == .allChats }
    var data: TestFolderData? {
        if case .filter = self { return TestFolderData() }
        return nil
    }
}

enum ChatListControllerLocation { case chatList(groupId: PeerGroupId), forum(PeerId) }
enum ChatListIndexRequest { case Initial(Int, Int?), Index(Int, Int?) }
enum PinnedItemId { case peer(PeerId) }
enum PinLocation { case group(PeerGroupId) }

struct TestAccountId { let int64: Int64 }

struct TestSnapshot: Equatable {
    var peers: [Int64] = [1, 2]
    var isLoading = false
    var hasEarlier = false
    var hasLater = false
    var page: Set<Int64>?
    var groups: [EngineChatList.GroupItem] = []
    var additionalPeers: [Int64] = []
}

struct ChatListEntrySummaryComponents { var counterKinds: [Int] }
enum TestEntry { case MessageEntry(EngineChatList.Item), HoleEntry }
struct TestView { let entries: [TestEntry] }

final class TestPostbox {
    let archive = ValuePromise<[Int64]>([1])
    func tailChatListView(groupId: PeerGroupId, count: Int, summaryComponents: ChatListEntrySummaryComponents) -> Signal<(TestView, Bool), NoError> {
        archive.get() |> map { ids in (TestView(entries: ids.map { .MessageEntry(.init($0)) }), false) }
    }
}

final class Account {
    let id = TestAccountId(int64: 1)
    let postbox = TestPostbox()
    let baseline: ValuePromise<TestSnapshot>
    let filtered: ValuePromise<TestSnapshot>
    var calls: [(ChatListFilter?, ChatListIndexRequest, Bool)] = []
    init(baseline: TestSnapshot = .init(), filtered: TestSnapshot = .init()) {
        self.baseline = ValuePromise(baseline)
        self.filtered = ValuePromise(filtered)
    }
}

struct TelegramEngine {
    struct Peers {
        func getPinnedItemIds(location: PinLocation) -> Signal<[PinnedItemId], NoError> { .single([]) }
    }
    let peers = Peers()
    let account: Account
}

func chatListViewForLocation(chatListLocation: ChatListControllerLocation, location: ChatListIndexRequest, filter: ChatListFilter?, account: Account, predicateTransform: ((ChatListFilterPredicate?) -> ChatListFilterPredicate?)? = nil) -> Signal<ChatListViewUpdate, NoError> {
    account.calls.append((filter, location, predicateTransform != nil))
    let base: ChatListFilterPredicate?
    if case let .filter(_, members)? = filter {
        base = ChatListFilterPredicate(includePeerIds: [], excludePeerIds: [], pinnedPeerIds: [], messageCounterKind: nil, includeAdditionalPeerGroupIds: [], include: { peer, _, _, _, _ in members.contains(peer.id.toInt64()) })
    } else {
        base = nil
    }
    let predicate = predicateTransform?(base) ?? base
    let source = predicateTransform == nil ? account.baseline : account.filtered
    return source.get() |> map { snapshot in
        let peers = snapshot.peers.filter { id in
            (predicate?.includes(peer: TestPeer(id: PeerId(id)), groupId: .root, isRemovedFromTotalUnreadCount: false, isUnread: true, isContact: true, messageCounterResult: nil) ?? true)
                && (snapshot.page?.contains(id) ?? true)
        }
        return ChatListViewUpdate(list: EngineChatList(items: peers.map(EngineChatList.Item.init), groupItems: snapshot.groups, additionalItems: snapshot.additionalPeers.map { EngineChatList.AdditionalItem(item: .init($0)) }, hasEarlier: snapshot.hasEarlier, hasLater: snapshot.hasLater, isLoading: snapshot.isLoading))
    }
}

__FOCUS_PREDICATE__
__FOCUS_HOOKS__
__FOCUS_FILTERING__

@main
private enum Tests {
    static let folder = ChatListFilter.filter(7, [1])
    static let hiddenSelection = ChatListFocusSelection(excluding: false, peerIds: [])
    typealias Result = (view: ChatListViewUpdate, hiddenByFocus: Bool)
    static func result(account: Account = Account(), filter: ChatListFilter? = folder, selection: ChatListFocusSelection? = hiddenSelection,
                       location: ChatListIndexRequest = .Initial(50, nil), chatListLocation: ChatListControllerLocation = .chatList(groupId: .root),
                       visibility: HiddenChatsVisibility = .init()) -> Result {
        var value: Result?
        let disposable = focusFilteredChatListView(location: chatListLocation, request: location, filter: filter, account: account,
                                                    visibility: visibility, archive: .single(.init()), selection: selection).start(next: { value = $0 })
        defer { disposable.dispose() }
        return value!
    }

    static func testReasons() {
        precondition(result().hiddenByFocus)
        precondition(result(selection: .init(excluding: true, peerIds: [1])).hiddenByFocus)
        precondition(result(selection: .init(excluding: false, peerIds: [2])).hiddenByFocus)
        precondition(!result(filter: .filter(8, [99])).hiddenByFocus)
        precondition(!result(account: Account(baseline: .init(peers: []), filtered: .init(peers: []))).hiddenByFocus)
        precondition(!result(filter: .filter(9, [1, 2]), selection: .init(excluding: false, peerIds: [1])).hiddenByFocus)
        precondition(!result(selection: .init(excluding: true, peerIds: [])).hiddenByFocus)
        precondition(!result(selection: nil).hiddenByFocus)
        precondition(!result(filter: .allChats).hiddenByFocus)
        precondition(!result(filter: nil).hiddenByFocus)
        precondition(!result(chatListLocation: .forum(PeerId(1))).hiddenByFocus)
        precondition(!result(account: Account(baseline: .init(isLoading: true))).hiddenByFocus)
        precondition(!result(account: Account(filtered: .init(isLoading: true))).hiddenByFocus)
        for snapshot in [TestSnapshot(hasEarlier: true, page: []), TestSnapshot(hasLater: true, page: [])] {
            precondition(!result(account: Account(filtered: snapshot), selection: .init(excluding: false, peerIds: [1]), location: .Index(100, nil)).hiddenByFocus)
        }
        let paginated = Account()
        precondition(result(account: paginated, location: .Index(100, nil)).hiddenByFocus)
        precondition(paginated.calls.count == 2)
        precondition(paginated.calls.allSatisfy { $0.0 == folder })
        precondition(paginated.calls.contains { call in
            if case .Initial(1, nil) = call.1 { return !call.2 }
            return false
        })
        print("PASS: only loaded, genuinely hidden custom folders show the Focus reason; pagination, loading, normal emptiness and forums do not")
    }

    static func testVisibleBaselineAndPage() {
        let visibleUpdates = HiddenChatsVisibility(excluded: [1])
        precondition(!result(visibility: visibleUpdates).hiddenByFocus)
        precondition(!result(visibility: .init(isPrivate: true)).hiddenByFocus)

        precondition(result(filter: .filter(8, [1, 2]), visibility: visibleUpdates).hiddenByFocus)
        let group = EngineChatList.GroupItem(id: Namespaces.PeerGroup.archive, topMessage: 1, items: [.init(1), .init(2)], unreadCount: 3)
        let account = Account(baseline: .init(groups: [group], additionalPeers: [1, 2]))
        let ordinary = result(account: account, filter: .allChats, selection: nil, visibility: visibleUpdates).view.list
        precondition(ordinary.items == [.init(2)] && ordinary.groupItems.first?.items == [.init(2)])
        let focused = result(account: account, filter: .allChats, selection: .init(excluding: false, peerIds: [1, 2]), visibility: visibleUpdates).view.list
        precondition(focused.items == [.init(2)] && focused.additionalItems.map { $0.item } == [.init(2)])
        precondition(focused.groupItems == [.init(id: group.id, topMessage: nil, items: [], unreadCount: 2)])
        let hiddenGroup = EngineChatList.GroupItem(id: group.id, topMessage: 1, items: [.init(1)], unreadCount: 1)
        let hiddenArchive = Account(baseline: .init(groups: [hiddenGroup]))
        precondition(result(account: hiddenArchive, filter: .allChats, visibility: visibleUpdates).view.list.groupItems.isEmpty)
        print("PASS: baseline and filtered pages respect chat visibility before Focus restores archive rows and additional items")
    }

    static func testLiveBaseline() {
        let account = Account()
        var values: [Result] = []
        let disposable = focusFilteredChatListView(location: .chatList(groupId: .root), request: .Index(100, nil), filter: folder, account: account, visibility: .init(), archive: .single(.init()), selection: hiddenSelection).start(next: { values.append($0) })
        defer { disposable.dispose() }
        precondition(values.last?.hiddenByFocus == true)
        let queries = account.calls.count
        account.baseline.set(.init(peers: [2]))
        precondition(values.last?.hiddenByFocus == false)
        account.baseline.set(.init(peers: [1, 2]))
        precondition(values.last?.hiddenByFocus == true)
        account.baseline.set(.init(isLoading: true))
        precondition(values.last?.hiddenByFocus == false)
        account.baseline.set(.init())
        precondition(values.last?.hiddenByFocus == true)
        precondition(account.calls.count == queries)
        print("PASS: live folder membership/loading changes update the message without restarting the filtered query")
    }

    static func testArchiveChanges() {
        let account = Account()
        var values: [Result] = []
        let disposable = focusFilteredChatListView(location: .chatList(groupId: Namespaces.PeerGroup.archive), request: .Initial(50, nil),
                                                    filter: .allChats, account: account, visibility: .init(), archive: .single(.init()),
                                                    selection: .init(excluding: true, peerIds: [])).start(next: { values.append($0) })
        defer { disposable.dispose() }
        precondition(values.last?.view.list.items == [.init(1)])
        account.postbox.archive.set([2])
        precondition(values.last?.view.list.items == [.init(2)])
        print("PASS: archive membership changes replace the query scope")
    }

    static func main() {
        testReasons()
        testVisibleBaselineAndPage()
        testLiveBaseline()
        testArchiveChanges()
    }
}
