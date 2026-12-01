import Foundation

struct PeerId: Hashable {
    let value: Int64
    var namespace: Int32 = Namespaces.Peer.CloudUser
    var id: Id { Id(value: value) }
    func toInt64() -> Int64 { value }

    struct Id {
        let value: Int64
        func _internalGetInt64Value() -> Int64 { value }
    }
}

enum PeerGroupId: Hashable {
    case root
    case archive
}

enum Namespaces {
    enum Peer {
        static let CloudUser: Int32 = 0
        static let CloudGroup: Int32 = 1
        static let CloudChannel: Int32 = 2
        static let SecretChat: Int32 = 3
    }
    enum PeerGroup {
        static let archive = PeerGroupId.archive
    }
}

protocol Peer {
    var id: PeerId { get }
    var displayTitle: String { get }
    var associatedPeerId: PeerId? { get }
}

extension Peer {
    var associatedPeerId: PeerId? { nil }
}

struct SecretChat: Peer {
    let id: PeerId
    let displayTitle = " "
    let associatedPeerId: PeerId?
}

struct GroupPeer: Peer {
    let id: PeerId
    let displayTitle: String
}

final class TelegramUser: Peer {
    let id: PeerId
    let firstName: String?
    let lastName: String?
    let displayTitle = "A private phone number must not be exported"

    init(id: Int64, firstName: String?, lastName: String?) {
        self.id = PeerId(value: id)
        self.firstName = firstName
        self.lastName = lastName
    }
}

struct TestStrings {
    let peerDeletedUser = "Deleted Account"
    let composeSelectSecretChat = "Secret Chat"
}

func strings() -> TestStrings { TestStrings() }

struct ChatListFilterPeerCategories {}

struct ChatListFilterPredicate {
    let includes: (Peer) -> Bool
}

struct ChatListFilter {
    let id: Int32
    let title: String
    let predicate: ChatListFilterPredicate?
}

func chatListFilterPredicate(for filter: ChatListFilter, communityCategories: [PeerId: ChatListFilterPeerCategories]) -> ChatListFilterPredicate? {
    filter.predicate
}

struct PostboxGlobalNotificationSettings {}

struct FocusFolderChatState {
    let peer: Peer
    let groupId: PeerGroupId

    init(transaction: Transaction, peer: Peer, groupId: PeerGroupId, globalSettings: PostboxGlobalNotificationSettings) {
        self.peer = peer
        self.groupId = groupId
    }

    mutating func belongs(to predicate: ChatListFilterPredicate?) -> Bool {
        predicate?.includes(peer) ?? true
    }
}

final class Transaction {
    var groups: [PeerGroupId: [Peer]]

    let associatedPeers: [PeerId: Peer]

    init(groups: [PeerGroupId: [Peer]], associatedPeers: [PeerId: Peer] = [:]) {
        self.groups = groups
        self.associatedPeers = associatedPeers
    }

    func getPeer(_ id: PeerId) -> Peer? { associatedPeers[id] }

    func getGlobalNotificationSettings() -> PostboxGlobalNotificationSettings {
        PostboxGlobalNotificationSettings()
    }

    func getChatListPeers(groupId: PeerGroupId, filterPredicate: ChatListFilterPredicate?, additionalFilter: ((Peer) -> Bool)?) -> [Peer] {
        (groups[groupId] ?? []).filter { peer in
            (filterPredicate?.includes(peer) ?? true) && (additionalFilter?(peer) ?? true)
        }
    }
}

@main
struct FocusCatalogTests {
    static func main() {
        let displayIds: [(Int32, Int64, Int64?)] = [
            (Namespaces.Peer.CloudUser, 6_123_456_789, 6_123_456_789),
            (Namespaces.Peer.CloudGroup, 42, -42),
            (Namespaces.Peer.CloudChannel, 42, -1_000_000_000_042),
            (Namespaces.Peer.CloudChannel, 3_000_000_000_000, -4_000_000_000_000),
            (Namespaces.Peer.SecretChat, -42, -2_000_000_000_042),
            (Namespaces.Peer.CloudUser, 0, nil),
            (Namespaces.Peer.CloudUser, 0x10000000000, nil),
            (Namespaces.Peer.CloudGroup, -42, nil),
            (Namespaces.Peer.CloudGroup, 1_000_000_000_000, nil),
            (Namespaces.Peer.CloudChannel, 1_000_000_000_000, nil),
            (Namespaces.Peer.CloudChannel, 3_000_000_000_001, nil),
            (Namespaces.Peer.SecretChat, Int64(Int32.max) + 1, nil),
            (4, 42, nil)
        ]
        for (namespace, value, expected) in displayIds {
            let peer = GroupPeer(id: PeerId(value: value, namespace: namespace), displayTitle: "Chat")
            let catalog = focusAccountCatalog(transaction: Transaction(groups: [.root: [peer]]), accountId: -71, filters: [], communityCategories: [:], hiddenPeerIds: [])
            precondition(catalog.chats.first?.telegramChatId == expected)
            precondition(catalog.chats.first?.id == .init(accountId: -71, peerId: peer.id.toInt64()))
        }
        print("PASS Telegram dialog IDs for users, groups, channels, monoforums and secret chats preserve internal selection identity")

        let user = TelegramUser(id: 21, firstName: "Ada", lastName: "Lovelace")
        let unnamed = TelegramUser(id: 22, firstName: nil, lastName: nil)
        let secretChats = [user.id, user.id, unnamed.id, PeerId(value: 23)].enumerated().map { offset, userId in
            SecretChat(id: PeerId(value: Int64(offset + 1), namespace: Namespaces.Peer.SecretChat), associatedPeerId: userId)
        }
        let secrets = Transaction(groups: [.root: secretChats], associatedPeers: [user.id: user, unnamed.id: unnamed])
        let projected = focusAccountCatalog(transaction: secrets, accountId: 71, filters: [], communityCategories: [:], hiddenPeerIds: [])
        precondition(projected.chats.map(\.title) == ["Ada Lovelace", "Ada Lovelace", "Deleted Account", "Secret Chat"])
        precondition(projected.chats.map(\.id.peerId) == [1, 2, 3, 4])
        precondition(projected.chats.compactMap(\.telegramChatId) == secretChats.compactMap { focusTelegramChatId($0.id) })
        print("PASS secret chats keep independent IDs and use only the linked user's public name or a localized placeholder")

        let work = GroupPeer(id: PeerId(value: 30), displayTitle: "Work")
        let archived = GroupPeer(id: PeerId(value: 20), displayTitle: "Archived")
        let oldCached = GroupPeer(id: PeerId(value: 10), displayTitle: "Older cached chat beyond a history hole")
        let transaction = Transaction(groups: [.root: [work, oldCached], .archive: [archived, work]])
        let workFolder = ChatListFilter(id: 4, title: "Work folder", predicate: .init(includes: { $0.id.value == 30 }))
        let snapshot = focusAccountCatalog(transaction: transaction, accountId: 71, filters: [workFolder], communityCategories: [:], hiddenPeerIds: [])
        precondition(snapshot.chats.map { $0.id.peerId } == [10, 20, 30])
        precondition(snapshot.chats.allSatisfy { $0.id.accountId == 71 })
        precondition(snapshot.chats.first(where: { $0.id.peerId == 10 })?.isArchived == false)
        precondition(snapshot.chats.first(where: { $0.id.peerId == 20 })?.isArchived == true)
        precondition(snapshot.folders == [FocusCatalogFolder(id: .init(accountId: 71, folderId: 4), title: "Work folder", peerIds: [30])])
        print("PASS all local chats, archive, duplicate identities and stable ordering")

        let allChats = ChatListFilter(id: 0, title: "All Chats", predicate: nil)
        let publicCatalog = focusAccountCatalog(transaction: transaction, accountId: 71, filters: [workFolder, allChats], communityCategories: [:], hiddenPeerIds: [PeerId(value: 20), PeerId(value: 30)])
        precondition(publicCatalog.chats.map(\.id.peerId) == [10])
        precondition(publicCatalog.folders.map(\.peerIds) == [[10], []])
        let publicSecrets = focusAccountCatalog(transaction: secrets, accountId: 71, filters: [allChats], communityCategories: [:], hiddenPeerIds: [user.id, secretChats[2].id])
        precondition(publicSecrets.chats.map(\.id.peerId) == [4])
        precondition(publicSecrets.folders.map(\.peerIds) == [[4]])
        print("PASS hidden root and archived chats, including secret chats linked to hidden users, are absent from picker entries and folder memberships")

        let updatedFolder = ChatListFilter(id: 4, title: "Work folder", predicate: .init(includes: { $0.id.value != 10 }))
        let updated = focusAccountCatalog(transaction: transaction, accountId: 71, filters: [updatedFolder], communityCategories: [:], hiddenPeerIds: [])
        precondition(updated.folders.first?.peerIds == [20, 30])
        precondition(updated != snapshot)
        print("PASS dynamic folder membership uses the supplied canonical predicate")

        let moveTransaction = Transaction(groups: [.root: [oldCached], .archive: []])
        let beforeMove = focusAccountCatalog(transaction: moveTransaction, accountId: 71, filters: [], communityCategories: [:], hiddenPeerIds: [])
        moveTransaction.groups = [.root: [], .archive: [oldCached]]
        let afterMove = focusAccountCatalog(transaction: moveTransaction, accountId: 71, filters: [], communityCategories: [:], hiddenPeerIds: [])
        precondition(beforeMove.chats.first?.id == afterMove.chats.first?.id)
        precondition(beforeMove.chats.first?.title == afterMove.chats.first?.title)
        precondition(beforeMove.folders == afterMove.folders)
        precondition(beforeMove.chats.first?.isArchived == false)
        precondition(afterMove.chats.first?.isArchived == true)
        precondition(beforeMove != afterMove)
        moveTransaction.groups = [.root: [oldCached], .archive: []]
        let restored = focusAccountCatalog(transaction: moveTransaction, accountId: 71, filters: [], communityCategories: [:], hiddenPeerIds: [])
        precondition(restored == beforeMove)
        print("PASS moving an unchanged chat into or out of archive invalidates the catalog")

        transaction.groups = [.root: [oldCached], .archive: []]
        let removed = focusAccountCatalog(transaction: transaction, accountId: 71, filters: [], communityCategories: [:], hiddenPeerIds: [])
        precondition(removed.chats.map { $0.id.peerId } == [10])
        precondition(removed.folders.isEmpty)
        print("PASS removed chats and folders disappear from the next snapshot")

        let otherAccount = focusAccountCatalog(transaction: transaction, accountId: 72, filters: [workFolder], communityCategories: [:], hiddenPeerIds: [])
        precondition(otherAccount.chats.first?.id != removed.chats.first?.id)
        precondition(otherAccount.folders.first?.id.accountId == 72)
        print("PASS same chat and folder identifiers remain account-qualified")

        precondition(focusCatalogTitle(TelegramUser(id: 1, firstName: "Ada", lastName: "Lovelace")) == "Ada Lovelace")
        precondition(focusCatalogTitle(TelegramUser(id: 2, firstName: nil, lastName: nil)) == "Deleted Account")
        precondition(focusCatalogTitle(TelegramUser(id: 3, firstName: "", lastName: "")) == "Deleted Account")
        print("PASS user titles never fall back to private phone numbers")
    }
}
