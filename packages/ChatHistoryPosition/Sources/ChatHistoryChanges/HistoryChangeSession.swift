import Foundation
import TelegramRust

public enum HistoryRowKind: UInt64 { case message, service, dateHeader, separator, placeholder, accessory }
public enum HistoryRowDirection: UInt64 { case incoming, outgoing, none }
public enum HistoryRowDelivery: UInt64 { case none, sending, sent, failed }

public struct HistoryRowSnapshot {
    let id: AnyHashable
    let message: UInt32?
    let flags, group, content, attributes, height: UInt64

    public init(id: AnyHashable, messageKey: (AnyHashable) -> UInt32?, kind: HistoryRowKind, direction: HistoryRowDirection = .none, delivery: HistoryRowDelivery = .none,
                groupKey: Int64? = nil, contentRevision: Int64 = 0, attributeRevision: Int64 = 0, height: Double) {
        self.id = id
        message = messageKey(id)
        flags = kind.rawValue | (direction.rawValue << 8) | (delivery.rawValue << 16) | (groupKey == nil ? 0 : 1 << 24)
        group = UInt64(bitPattern: groupKey ?? 0)
        content = UInt64(bitPattern: contentRevision)
        attributes = UInt64(bitPattern: attributeRevision)
        self.height = height.bitPattern
    }
}

public struct HistoryRowMotion {
    public var slides = false, resizes = false, follows = false
    public var fadeIn = Set<AnyHashable>(), fadeOut = Set<AnyHashable>()
    public var enterOffset: [AnyHashable: CGFloat] = [:]
}

private struct RowCodes {
    var messages: [UInt32: Int] = [:]
    var others: [AnyHashable: Int] = [:]

    mutating func append(_ row: HistoryRowSnapshot, at position: Int, to words: inout [UInt64]) -> Int {
        let index: Int
        if let key = row.message {
            index = messages[key] ?? position
            if index == position { messages[key] = position }
        } else {
            index = others[row.id] ?? position
            if index == position { others[row.id] = position }
        }
        words.append(UInt64(index))
        words.append(row.flags)
        words.append(row.group)
        words.append(row.content)
        words.append(row.attributes)
        words.append(row.height)
        return index
    }

    func appendIds(_ set: Set<AnyHashable>, key: (AnyHashable) -> UInt32?, to words: inout [UInt64]) {
        let start = words.count
        words.append(0)
        for id in set {
            let code: Int?
            if let message = key(id) { code = messages[message] }
            else { code = others[id] }
            if let code { words.append(UInt64(code)) }
        }
        words[start] = UInt64(words.count - start - 1)
    }
}

public final class HistoryChangeSession {
    private let handle: UInt64?
    private let messageKey: (AnyHashable) -> UInt32?
    private var codes = RowCodes()
    private var rows: [UInt64] = []
    private var candidates: [Int] = []
    private var pending: (previous: [HistoryRowSnapshot], next: [HistoryRowSnapshot], live: Bool)?

    public init(messageKey: @escaping (AnyHashable) -> UInt32?) {
        self.messageKey = messageKey
        handle = telegram_chat_changes_open(0, [UInt8](), 0).object
    }

    deinit {
        if let handle { _ = loom_bridge_free(handle) }
    }

    public func classify(previous: [HistoryRowSnapshot], next: [HistoryRowSnapshot], visible: Set<AnyHashable>, following: Bool, containsNewest: Bool) -> Bool {
        pending = nil
        guard let handle, !previous.isEmpty, !next.isEmpty else { return false }
        Self.encode(previous, next, visible, following, containsNewest, messageKey, &codes, &rows, &candidates)
        var result: UInt64 = 0
        guard telegram_chat_changes_classify(handle, rows, rows.count * 8, &result, 8) == TELEGRAM_RUST_DONE, result <= 1 else { return false }
        pending = (previous, next, result == 1)
        return result == 1
    }

    private static func encode(_ previous: [HistoryRowSnapshot], _ next: [HistoryRowSnapshot], _ visible: Set<AnyHashable>, _ following: Bool,
                               _ newest: Bool, _ messageKey: (AnyHashable) -> UInt32?, _ codes: inout RowCodes, _ rows: inout [UInt64], _ candidates: inout [Int]) {
        codes.messages.removeAll(keepingCapacity: true)
        codes.others.removeAll(keepingCapacity: true)
        candidates.removeAll(keepingCapacity: true)
        rows.removeAll(keepingCapacity: true)
        rows.reserveCapacity(4 + visible.count + 6 * (previous.count + next.count))
        codes.messages.reserveCapacity(previous.count + 16)
        rows.append((following ? 1 : 0) | (newest ? 2 : 0))
        rows.append(UInt64(previous.count))
        rows.append(UInt64(next.count))
        for i in previous.indices { _ = codes.append(previous[i], at: i, to: &rows) }
        codes.appendIds(visible, key: messageKey, to: &rows)
        var matched = [Bool](repeating: false, count: previous.count)
        for i in next.indices {
            let index = codes.append(next[i], at: previous.count + i, to: &rows)
            if index >= previous.count || matched[index] { candidates.append(index) }
            else { matched[index] = true }
        }
    }

    public func motion(suppressed: Bool, follows: Bool, animatesChanges: Bool, animatedReplacement: Bool, composerInset: Double, maximumTravel: CGFloat,
                       visible: Set<AnyHashable>, ghosts: Set<AnyHashable>, height: (AnyHashable) -> Double) -> HistoryRowMotion {
        defer { codes.others.removeAll(keepingCapacity: true) }
        guard let handle, let pending else { return HistoryRowMotion() }
        self.pending = nil
        func resolve(_ index: Int) -> AnyHashable {
            index < pending.previous.count ? pending.previous[index].id : pending.next[index - pending.previous.count].id
        }
        let flags: UInt64 = (suppressed ? 1 : 0) | (follows ? 2 : 0) | (animatesChanges ? 4 : 0) | (animatedReplacement ? 8 : 0)
        var input = [flags, composerInset.bitPattern, Double(maximumTravel).bitPattern]
        input.reserveCapacity(6 + visible.count + ghosts.count + (pending.live ? 2 * candidates.count : 0))
        codes.appendIds(visible, key: messageKey, to: &input)
        codes.appendIds(ghosts, key: messageKey, to: &input)
        if pending.live && !suppressed && !follows {
            input.append(UInt64(candidates.count))
            for index in candidates {
                input.append(UInt64(index))
                input.append(height(resolve(index)).bitPattern)
            }
        } else {
            input.append(0)
        }
        guard telegram_chat_changes_plan(handle, input, input.count * 8, &rows, rows.count * 8) == TELEGRAM_RUST_DONE else { return HistoryRowMotion() }
        var motion = HistoryRowMotion()
        motion.slides = rows[0] & 1 != 0
        motion.resizes = rows[0] & 2 != 0
        motion.follows = rows[0] & 4 != 0
        motion.enterOffset.reserveCapacity(Int(rows[1]))
        motion.fadeIn.reserveCapacity(Int(rows[2]))
        motion.fadeOut.reserveCapacity(Int(rows[3]))
        var cursor = 4
        for _ in 0..<rows[1] {
            motion.enterOffset[resolve(Int(rows[cursor]))] = CGFloat(Double(bitPattern: rows[cursor + 1]))
            cursor += 2
        }
        for _ in 0..<rows[2] {
            motion.fadeIn.insert(resolve(Int(rows[cursor])))
            cursor += 1
        }
        for _ in 0..<rows[3] {
            motion.fadeOut.insert(resolve(Int(rows[cursor])))
            cursor += 1
        }
        return motion
    }
}
