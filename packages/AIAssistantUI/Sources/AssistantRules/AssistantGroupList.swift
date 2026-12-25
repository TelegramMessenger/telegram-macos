import Foundation

package protocol AssistantListedGroup {
    var id: Int { get }
}

package enum AssistantGroupEdit: Equatable {
    case removeAgain(Int)
    case join(Int)
    case leave(Int32)
}

package struct AssistantGroupList<Group: AssistantListedGroup> {
    package private(set) var groups: [Group]?
    package private(set) var removals: Set<Int>
    package private(set) var isWhole = false
    private var failures = 0
    private var waitsToRetry = false

    package init(removals: Set<Int>) {
        self.removals = removals
    }

    package mutating func loaded<Chat: AssistantListedChat>(_ loaded: [Group], chats: [Chat]) -> [AssistantGroupEdit] {
        failures = 0
        isWhole = true
        removals.formIntersection(loaded.map(\.id))
        let kept = loaded.filter { !removals.contains($0.id) }
        groups = kept
        return removals.sorted().map { .removeAgain($0) } + kept.map { .join($0.id) } + leave(chats) { id in !kept.contains { $0.id == id } }
    }

    package mutating func saved(_ group: Group) -> [AssistantGroupEdit] {
        guard !removals.contains(group.id) else { return [] }
        var list = groups ?? []
        if let index = list.firstIndex(where: { $0.id == group.id }) { list[index] = group } else { list.append(group) }
        groups = list
        return [.join(group.id)]
    }

    package mutating func removed<Chat: AssistantListedChat>(_ ids: [Int], chats: [Chat]) -> [AssistantGroupEdit] {
        groups?.removeAll { ids.contains($0.id) }
        return leave(chats, ids.contains)
    }

    private func leave<Chat: AssistantListedChat>(_ chats: [Chat], _ isGone: (Int) -> Bool) -> [AssistantGroupEdit] {
        chats.filter { $0.group.map(isGone) ?? false }.map { .leave($0.id) }
    }

    package func isGone(_ id: Int) -> Bool {
        isWhole && !(groups ?? []).contains { $0.id == id }
    }

    package mutating func removalWaits(_ id: Int) {
        removals.insert(id)
    }

    package mutating func removalEnded(_ id: Int) {
        removals.remove(id)
    }

    package mutating func connected() {
        failures = 0
    }

    package mutating func failed() -> TimeInterval? {
        guard !waitsToRetry, failures < 6 else { return nil }
        waitsToRetry = true
        failures += 1
        return TimeInterval(min(60, 1 << failures))
    }

    package mutating func retries() {
        waitsToRetry = false
    }
}
