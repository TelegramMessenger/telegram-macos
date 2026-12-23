import Foundation
import Postbox
import TelegramCore

struct ClientMemberList {
    static let page = 64

    struct Request: Equatable {
        let offset: Int
        fileprivate let revision: Int
    }

    private(set) var members: [ClientMember] = []
    private(set) var hasMore = true
    private(set) var isLoading = false
    private var taken = 0
    private var revision = 0

    mutating func next() -> Request? {
        guard hasMore, !isLoading else { return nil }
        revision += 1
        isLoading = true
        return Request(offset: taken, revision: revision)
    }

    mutating func receive(_ page: [ClientMember]?, for request: Request) {
        guard isLoading, request.revision == revision else { return }
        isLoading = false
        guard let page else { return hasMore = false }
        members = Self.unique(members + page)
        taken = request.offset + page.count
        hasMore = page.count >= Self.page
    }

    mutating func replace(_ all: [ClientMember]) { (members, hasMore, isLoading) = (Self.unique(all), false, false) }

    mutating func add(_ member: ClientMember) {
        guard !update(member) else { return }
        members.insert(member, at: 0)
        taken += 1
        isLoading = false
    }

    @discardableResult
    mutating func update(_ member: ClientMember) -> Bool {
        guard let index = members.firstIndex(where: { $0.id == member.id }) else { return false }
        members[index] = member
        return true
    }

    mutating func remove(_ id: PeerId) {
        guard let index = members.firstIndex(where: { $0.id == id }) else { return }
        members.remove(at: index)
        taken = max(0, taken - 1)
        isLoading = false
    }

    private static func unique(_ members: [ClientMember]) -> [ClientMember] {
        var seen = Set<PeerId>()
        return members.filter { seen.insert($0.id).inserted }
    }
}
