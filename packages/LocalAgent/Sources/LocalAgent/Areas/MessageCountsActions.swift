import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

public struct LocalAgentSenderScan {
    public var senders: [LocalAgentChat?]
    public var total: Int
    public var cut: Bool

    public init(senders: [LocalAgentChat?], total: Int, cut: Bool = false) {
        self.senders = senders
        self.total = total
        self.cut = cut
    }
}

public protocol LocalAgentMessageCountsEnvironment: AnyObject {
    func messageCount(_ query: String, in chat: LocalAgentChat?, filter: LocalAgentSearchFilter, timeout: TimeInterval) -> Result<Int, LocalAgentActionError>
    func messageSenders(_ query: String, in chat: LocalAgentChat, filter: LocalAgentSearchFilter, cap: Int, timeout: TimeInterval) -> Result<LocalAgentSenderScan, LocalAgentActionError>
    func searchAnswers(_ query: String, in chat: LocalAgentChat?, from: LocalAgentChat?, timeout: TimeInterval) -> Bool
}

public extension LocalAgentMessageCountsEnvironment {
    func messageCount(_ query: String, in chat: LocalAgentChat?, filter: LocalAgentSearchFilter, timeout: TimeInterval) -> Result<Int, LocalAgentActionError> {
        return .failure(.failed("message counts are not supported here"))
    }

    func messageSenders(_ query: String, in chat: LocalAgentChat, filter: LocalAgentSearchFilter, cap: Int, timeout: TimeInterval) -> Result<LocalAgentSenderScan, LocalAgentActionError> {
        return .failure(.failed("message counts are not supported here"))
    }

    func searchAnswers(_ query: String, in chat: LocalAgentChat?, from: LocalAgentChat?, timeout: TimeInterval) -> Bool {
        return false
    }
}

struct LocalAgentCountPeriod {
    let label: String
    let start: Int32
    let end: Int32
}

extension LocalAgentActionDispatcher {
    static var countsBudget: TimeInterval = 55
    static var countSpacing: TimeInterval = 0.25
    static let senderScanCap = 3000
    static let countPeriodCap = 31
    static let countGroupings = ["none", "type", "sender", "day", "week", "month"]
    static let searchFailed = "Telegram's search didn't answer for this chat, so the count isn't known; try again in a minute."

    func performMessageCounts(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "message_counts" else {
            return nil
        }
        let deadline = Date().addingTimeInterval(LocalAgentActionDispatcher.countsBudget)
        let query = LocalAgentActionDispatcher.string(params["query"]) ?? ""
        let by = (LocalAgentActionDispatcher.string(params["by"]) ?? "none").lowercased()
        guard LocalAgentActionDispatcher.countGroupings.contains(by) else {
            return .failure(.invalid("by is one of \(LocalAgentActionDispatcher.countGroupings.joined(separator: ", "))"))
        }
        if by == "type" && params["type"] != nil {
            return .failure(.invalid("by type counts every type; leave type out"))
        }
        guard params["chat"] != nil || params["from"] != nil else {
            return .failure(.invalid("message_counts counts in one chat (chat) or in the chat with one person (from); search_messages finds matches across chats"))
        }
        let scope: Result<LocalAgentChat?, LocalAgentActionError> = params["chat"] == nil ? .success(nil) : chat(params, permissions: permissions).map { Optional($0) }
        return scope.flatMap { picked in
            return self.countFilter(params, permissions: permissions).flatMap { counted in
                let (scope, filter) = LocalAgentActionDispatcher.chatSenderAsScope(picked, counted)
                if by == "sender" && scope == nil {
                    return .failure(.invalid("by sender needs chat: the group or channel to count in"))
                }
                if let since = filter.since, let until = filter.until, since >= until {
                    return .failure(.invalid("since must be before until"))
                }
                let plainHistory = query.isEmpty && filter.type == nil && filter.from == nil && filter.since == nil && filter.until == nil && (scope?.kind == .channel || scope?.kind == .group)
                if by != "type" && query.isEmpty && filter.type == nil && filter.from == nil && !((by == "none" || by == "sender") && plainHistory) {
                    return .failure(.invalid("pass query, type or from: Telegram's search needs one of them (only a whole channel's or group's count works without)"))
                }
                var periods: [LocalAgentCountPeriod] = []
                if ["day", "week", "month"].contains(by) {
                    guard let since = filter.since else {
                        return .failure(.invalid("by \(by) needs since: the first day to count"))
                    }
                    periods = LocalAgentActionDispatcher.countPeriods(by, since: since, until: filter.until ?? LocalAgentActionDispatcher.unixTime(Date()))
                    guard !periods.isEmpty, periods.count <= LocalAgentActionDispatcher.countPeriodCap else {
                        return .failure(.invalid("by \(by) covers at most \(LocalAgentActionDispatcher.countPeriodCap) periods; narrow since and until or count by a longer period"))
                    }
                }
                let limit = LocalAgentActionDispatcher.int(params["limit"], default: 10, range: 1 ... 50)
                let what = scope.map { L.account.actionsCountMessagesInChat($0.title) } ?? filter.from.map { L.account.actionsCountMessagesWithUser($0.title) } ?? L.account.actionsCountMessages
                return self.confirmIfNeeded(rule, self.request(what)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    var result: [String: Any] = ["note": "Counts come from Telegram's search, the same numbers its search shows."]
                    if let scope {
                        result["chat"] = scope.json
                    }
                    if !query.isEmpty {
                        result["query"] = query
                    }
                    if let type = filter.type {
                        result["type"] = type.rawValue
                    }
                    if let from = filter.from {
                        result["from"] = from.json
                    }
                    let probe = LocalAgentCountProbe(dispatcher: self, query: query, scope: scope, from: filter.from, deadline: deadline)
                    switch by {
                    case "type":
                        return self.countByType(query, in: scope, filter: filter, plainHistory: plainHistory, probe: probe, deadline: deadline, into: result)
                    case "sender":
                        return self.countBySender(query, in: scope!, filter: filter, limit: limit, probe: probe, deadline: deadline, permissions: permissions, into: result)
                    case "day", "week", "month":
                        return self.countByPeriod(query, in: scope, filter: filter, periods: periods, by: by, probe: probe, deadline: deadline, into: result)
                    default:
                        var ranged = filter
                        ranged.since = filter.since.map { $0 - 1 }
                        return self.environment.messageCount(query, in: scope, filter: ranged, timeout: max(1, deadline.timeIntervalSinceNow)).flatMap { count -> Result<Any, LocalAgentActionError> in
                            if count == 0 && !probe.answers() {
                                return .failure(.failed(LocalAgentActionDispatcher.searchFailed))
                            }
                            result["count"] = count
                            return .success(result)
                        }
                    }
                }
            }
        }
    }

    static func searchesSenderOnly(query: String, type: LocalAgentMessageType?, counting: Bool) -> Bool {
        return counting || (query.isEmpty && type == nil)
    }

    private func addIncomplete(_ text: String, to result: inout [String: Any]) {
        if let earlier = result["incomplete"] as? String {
            result["incomplete"] = earlier + " " + text
        } else {
            result["incomplete"] = text
        }
    }

    func countFilter(_ params: [String: Any], permissions: LocalAgentPermissions) -> Result<LocalAgentSearchFilter, LocalAgentActionError> {
        return searchFilter(params, permissions: permissions).flatMap { found in
            var filter = found
            filter.tag = nil
            if let day = LocalAgentActionDispatcher.localDay(params["since"]) {
                filter.since = LocalAgentActionDispatcher.unixTime(day)
            }
            if let day = LocalAgentActionDispatcher.localDay(params["until"]) {
                filter.until = LocalAgentActionDispatcher.unixTime(day)
            }
            for (key, value) in [("since", filter.since), ("until", filter.until)] {
                if let value, !LocalAgentActionDispatcher.timeWindow.contains(value) {
                    return .failure(.invalid("\(key) must be between 1970 and 2037"))
                }
            }
            return .success(filter)
        }
    }

    static func chatSenderAsScope(_ scope: LocalAgentChat?, _ filter: LocalAgentSearchFilter) -> (LocalAgentChat?, LocalAgentSearchFilter) {
        guard scope == nil, let from = filter.from, from.kind == .group || from.kind == .channel else {
            return (scope, filter)
        }
        var inChat = filter
        inChat.from = nil
        return (from, inChat)
    }

    private func pauseBetweenSearches(_ index: Int) {
        if index > 0, LocalAgentActionDispatcher.countSpacing > 0 {
            Thread.sleep(forTimeInterval: LocalAgentActionDispatcher.countSpacing)
        }
    }

    private func countByType(_ query: String, in scope: LocalAgentChat?, filter: LocalAgentSearchFilter, plainHistory: Bool, probe: LocalAgentCountProbe, deadline: Date, into base: [String: Any]) -> Result<Any, LocalAgentActionError> {
        var result = base
        var counts: [String: Int] = [:]
        var missing: [String] = []
        var ranged = filter
        ranged.since = filter.since.map { $0 - 1 }
        let wantsTotal = !query.isEmpty || filter.from != nil || plainHistory
        var totalUnknown = false
        if wantsTotal {
            switch environment.messageCount(query, in: scope, filter: ranged, timeout: max(1, deadline.timeIntervalSinceNow)) {
            case let .success(total) where total > 0 || probe.answers():
                result["count"] = total
            case .failure(.invalid):
                break
            default:
                totalUnknown = true
            }
        }
        for (index, type) in LocalAgentMessageType.allCases.enumerated() {
            guard deadline.timeIntervalSinceNow > 1 else {
                missing.append(type.rawValue)
                continue
            }
            pauseBetweenSearches(index + (wantsTotal ? 1 : 0))
            var typed = ranged
            typed.type = type
            if case let .success(count) = environment.messageCount(query, in: scope, filter: typed, timeout: deadline.timeIntervalSinceNow) {
                counts[type.rawValue] = count
            } else {
                missing.append(type.rawValue)
            }
        }
        if counts.values.contains(0) && !probe.answers() {
            let unknown = counts.filter { $0.value == 0 }.map { $0.key }
            missing += unknown
            counts = counts.filter { $0.value != 0 }
        }
        guard !counts.isEmpty || result["count"] != nil else {
            return .failure(.failed(LocalAgentActionDispatcher.searchFailed))
        }
        result["by_type"] = counts
        if !missing.isEmpty || totalUnknown {
            let order = LocalAgentMessageType.allCases.map { $0.rawValue }
            let names = (totalUnknown ? ["the total"] : []) + missing.sorted { (order.firstIndex(of: $0) ?? 0) < (order.firstIndex(of: $1) ?? 0) }
            result["incomplete"] = "Telegram's search didn't answer for: \(names.joined(separator: ", ")); these are unknown, not 0. Count them again with type."
        }
        if !wantsTotal || (result["count"] == nil && !totalUnknown) {
            result["count_note"] = "Without query or from, Telegram counts only each type here, not all messages."
        }
        return .success(result)
    }

    private func countByPeriod(_ query: String, in scope: LocalAgentChat?, filter: LocalAgentSearchFilter, periods: [LocalAgentCountPeriod], by: String, probe: LocalAgentCountProbe, deadline: Date, into base: [String: Any]) -> Result<Any, LocalAgentActionError> {
        var result = base
        var rows: [[String: Any]] = []
        var total = 0
        for (index, period) in periods.enumerated() {
            guard deadline.timeIntervalSinceNow > 1 else {
                result["incomplete"] = "Counting stopped at \(period.label) to answer in time; call again with since from there."
                break
            }
            pauseBetweenSearches(index)
            var ranged = filter
            ranged.since = period.start - 1
            ranged.until = period.end
            switch environment.messageCount(query, in: scope, filter: ranged, timeout: deadline.timeIntervalSinceNow) {
            case let .success(count):
                rows.append([by: period.label, "count": count])
                total += count
            case let .failure(error):
                if rows.isEmpty {
                    return .failure(error)
                }
                result["incomplete"] = "Telegram didn't answer for \(period.label); call again with since from there."
            }
            if result["incomplete"] != nil {
                break
            }
        }
        if rows.contains(where: { $0["count"] as? Int == 0 }) && !probe.answers() {
            guard total > 0 else {
                return .failure(.failed(LocalAgentActionDispatcher.searchFailed))
            }
            rows = rows.map { row in
                var row = row
                if row["count"] as? Int == 0 {
                    row["count"] = NSNull()
                    row["unknown"] = true
                }
                return row
            }
            addIncomplete("Telegram's search failed for some periods (count null); call again for those.", to: &result)
        }
        result["periods"] = rows
        result["count"] = total
        return .success(result)
    }

    private func countBySender(_ query: String, in scope: LocalAgentChat, filter: LocalAgentSearchFilter, limit: Int, probe: LocalAgentCountProbe, deadline: Date, permissions: LocalAgentPermissions, into base: [String: Any]) -> Result<Any, LocalAgentActionError> {
        var ranged = filter
        ranged.since = filter.since.map { $0 - 1 }
        return environment.messageSenders(query, in: scope, filter: ranged, cap: LocalAgentActionDispatcher.senderScanCap, timeout: max(1, deadline.timeIntervalSinceNow)).flatMap { scan -> Result<Any, LocalAgentActionError> in
            if scan.senders.isEmpty && !probe.answers() {
                return .failure(.failed(LocalAgentActionDispatcher.searchFailed))
            }
            var result = base
            let tally = LocalAgentActionDispatcher.senderTally(scan.senders, permissions: permissions)
            result["count"] = scan.total
            result["scanned"] = scan.senders.count
            result["senders"] = tally.rows.prefix(limit).map { row -> [String: Any] in
                var object: [String: Any] = ["count": row.count]
                object["sender"] = row.sender.map { $0.kind == .saved ? "me" as Any : $0.json as Any } ?? "hidden"
                return object
            }
            result["distinct_senders"] = tally.rows.count
            if tally.hidden > 0 {
                result["hidden"] = tally.hidden
            }
            if scan.cut || scan.senders.count < scan.total {
                result["incomplete"] = "Tallied the latest \(scan.senders.count) of \(scan.total) matching messages; narrow since and until for an exact ranking of older ones."
            }
            return .success(result)
        }
    }


    static func senderTally(_ senders: [LocalAgentChat?], permissions: LocalAgentPermissions) -> (rows: [(sender: LocalAgentChat?, count: Int)], hidden: Int) {
        var counts: [String: Int] = [:]
        var people: [String: LocalAgentChat] = [:]
        var order: [String] = []
        var hidden = 0
        for sender in senders {
            guard let sender, !LocalAgentActionDispatcher.referenceHidden(sender, permissions: permissions) else {
                hidden += 1
                continue
            }
            if counts[sender.id] == nil {
                order.append(sender.id)
                people[sender.id] = sender
            }
            counts[sender.id, default: 0] += 1
        }
        let rows: [(sender: LocalAgentChat?, count: Int)] = order.enumerated().sorted { lhs, rhs in
            let left = counts[lhs.element] ?? 0
            let right = counts[rhs.element] ?? 0
            return left != right ? left > right : lhs.offset < rhs.offset
        }.map { (people[$0.element], counts[$0.element] ?? 0) }
        return (rows, hidden)
    }

    static func countPeriods(_ by: String, since: Int32, until: Int32, calendar: Calendar = .current) -> [LocalAgentCountPeriod] {
        let unit: Calendar.Component = by == "day" ? .day : by == "week" ? .weekOfYear : .month
        let begin = Date(timeIntervalSince1970: TimeInterval(since))
        guard var start = calendar.dateInterval(of: unit, for: begin)?.start else {
            return []
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = by == "month" ? "yyyy-MM" : "yyyy-MM-dd"
        var periods: [LocalAgentCountPeriod] = []
        while unixTime(start) < until, periods.count <= countPeriodCap {
            guard let next = calendar.date(byAdding: unit, value: 1, to: start) else {
                break
            }
            let lower = max(unixTime(start), since)
            let upper = min(unixTime(next), until)
            periods.append(LocalAgentCountPeriod(label: formatter.string(from: start), start: lower, end: upper))
            start = next
        }
        return periods
    }
}

final class LocalAgentCountProbe {
    private let dispatcher: LocalAgentActionDispatcher
    private let query: String
    private let scope: LocalAgentChat?
    private let from: LocalAgentChat?
    private let deadline: Date
    private var answer: Bool?

    init(dispatcher: LocalAgentActionDispatcher, query: String, scope: LocalAgentChat?, from: LocalAgentChat?, deadline: Date) {
        self.dispatcher = dispatcher
        self.query = query
        self.scope = scope
        self.from = from
        self.deadline = deadline
    }

    func answers() -> Bool {
        if let answer {
            return answer
        }
        let value = dispatcher.environment.searchAnswers(query, in: scope, from: from, timeout: min(10, max(1, deadline.timeIntervalSinceNow)))
        answer = value
        return value
    }
}

extension TelegramAgentEnvironment {
    func searchLocation(in chat: LocalAgentChat?, filter: LocalAgentSearchFilter, query: String, counting: Bool = false) -> SearchMessagesLocation? {
        let tags = filter.type.map(TelegramAgentEnvironment.tags)
        let fromId = filter.from.flatMap { peerId($0) }
        if (chat != nil && chat.flatMap({ peerId($0) }) == nil) || (filter.from != nil && fromId == nil) {
            return nil
        }
        if let chat, let peerId = peerId(chat) {
            return .peer(peerId: peerId, fromId: fromId, tags: tags, reactions: filter.tag.flatMap { savedTagReaction($0) }.map { [$0] }, threadId: nil, minDate: filter.since, maxDate: filter.until)
        } else if let fromId {
            let sender = LocalAgentActionDispatcher.searchesSenderOnly(query: query, type: filter.type, counting: counting) ? fromId : nil
            return .peer(peerId: fromId, fromId: sender, tags: tags, reactions: nil, threadId: nil, minDate: filter.since, maxDate: filter.until)
        }
        return .general(scope: .everywhere, groupId: nil, tags: tags, minDate: filter.since, maxDate: filter.until, folderId: nil, communityId: nil)
    }

    func messageCount(_ query: String, in chat: LocalAgentChat?, filter: LocalAgentSearchFilter, timeout: TimeInterval) -> Result<Int, LocalAgentActionError> {
        if let chat, peerId(chat) == nil {
            return .failure(.chatNotFound(chat.title))
        }
        if let problem = emptySearchProblem(query, in: chat, filter: filter) {
            return .failure(problem)
        }
        guard let location = searchLocation(in: chat, filter: filter, query: query, counting: true) else {
            return .failure(.chatNotFound(chat?.title ?? filter.from?.title ?? ""))
        }
        let signal = context.engine.messages.searchMessages(location: location, query: query, state: nil, limit: 1)
        guard let (result, _) = wait(signal, timeout: min(max(timeout, 1), 20)) else {
            return .failure(.failed(TelegramAgentEnvironment.searchNotAnswered))
        }
        return .success(Int(result.totalCount))
    }

    func searchAnswers(_ query: String, in chat: LocalAgentChat?, from: LocalAgentChat?, timeout: TimeInterval) -> Bool {
        guard let peer = (chat ?? from).flatMap({ peerId($0) }) else {
            return false
        }
        var sender = from.flatMap { peerId($0) } ?? context.peerId
        if from == nil, peer.namespace == Namespaces.Peer.CloudChannel, let channel = wait(context.account.postbox.transaction { $0.getPeer(peer) as? TelegramChannel }).flatMap({ $0 }), case .broadcast = channel.info {
            sender = peer
        }
        let location: SearchMessagesLocation = .peer(peerId: peer, fromId: sender, tags: nil, reactions: nil, threadId: nil, minDate: nil, maxDate: nil)
        return wait(context.engine.messages.getSearchMessageCount(location: location, query: query), timeout: min(max(timeout, 1), 10)).flatMap { $0 } != nil
    }

    func emptySearchProblem(_ query: String, in chat: LocalAgentChat?, filter: LocalAgentSearchFilter) -> LocalAgentActionError? {
        guard query.isEmpty && filter.type == nil && filter.from == nil else {
            return nil
        }
        if chat.flatMap({ peerId($0) })?.namespace != Namespaces.Peer.CloudChannel || filter.since != nil || filter.until != nil {
            return .invalid("Telegram's search needs query, type or from here; only a whole channel's or supergroup's count works without")
        }
        return nil
    }

    func messageSenders(_ query: String, in chat: LocalAgentChat, filter: LocalAgentSearchFilter, cap: Int, timeout: TimeInterval) -> Result<LocalAgentSenderScan, LocalAgentActionError> {
        guard peerId(chat) != nil else {
            return .failure(.chatNotFound(chat.title))
        }
        if let problem = emptySearchProblem(query, in: chat, filter: filter) {
            return .failure(problem)
        }
        guard let location = searchLocation(in: chat, filter: filter, query: query, counting: true) else {
            return .failure(.chatNotFound(chat.title))
        }
        let deadline = Date().addingTimeInterval(timeout)
        var state: SearchMessagesState?
        var seen = Set<MessageId>()
        var senders: [LocalAgentChat?] = []
        var total = 0
        var people: [PeerId: LocalAgentChat?] = [:]
        while senders.count < cap {
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 1 else {
                return .success(LocalAgentSenderScan(senders: senders, total: max(total, senders.count), cut: true))
            }
            guard let (result, next) = wait(context.engine.messages.searchMessages(location: location, query: query, state: state, limit: 100), timeout: min(remaining, 20)) else {
                if senders.isEmpty {
                    return .failure(.failed(TelegramAgentEnvironment.searchNotAnswered))
                }
                return .success(LocalAgentSenderScan(senders: senders, total: max(total, senders.count), cut: true))
            }
            total = Int(result.totalCount)
            let fresh = result.messages.filter { seen.insert($0.id).inserted }
            for message in fresh.prefix(cap - senders.count) {
                guard let author = message.author ?? message.peers[message.id.peerId] else {
                    senders.append(nil)
                    continue
                }
                if let known = people[author.id] {
                    senders.append(known)
                    continue
                }
                let sender: LocalAgentChat? = agentCanSee(author.id) ? self.chat(from: author, unread: nil) : nil
                people[author.id] = sender
                senders.append(sender)
            }
            if fresh.isEmpty || result.completed {
                break
            }
            state = next
        }
        return .success(LocalAgentSenderScan(senders: senders, total: max(total, senders.count)))
    }
}
