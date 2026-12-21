import InputDataUI
import Foundation
import ObjcUtils
import Localization
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import LoomAppKit; import FoundationUtils

extension ChatListLoomRows {
    final class DateCache {
        private var dayStart: Double = 0
        private var todayStart: Int32 = 0
        private var todayEnd: Int32 = 0
        private(set) var refreshAt: Double = 0
        private var gmtOffset: Int32 = 0
        private var timeZoneId = ""
        private var language: TelegramLocalization?
        private var minutes: [Int32: String] = [:]
        private var days: [Int32: (start: Int32, end: Int32, text: String)] = [:]
        private var lastDay: (start: Int32, end: Int32, text: String) = (0, 0, "")

        func prepare(now: Date, dayStart: Double, calendar: Calendar = .current) {
            let lang = appCurrentLanguage
            let tz = calendar.timeZone
            let offset = Int32(tz.secondsFromGMT(for: now))
            let tzId = tz.identifier
            if self.dayStart == dayStart && self.language === lang && self.gmtOffset == offset && self.timeZoneId == tzId { return }
            self.dayStart = dayStart
            self.language = lang
            self.gmtOffset = offset
            self.timeZoneId = tzId
            self.todayStart = Int32(clamping: Int64(dayStart))
            let next = calendar.dateInterval(of: .day, for: now)?.end.timeIntervalSince1970 ?? (dayStart + 86_400)
            self.todayEnd = Int32(clamping: Int64(next))
            self.refreshAt = next + 1
            minutes.removeAll(keepingCapacity: true)
            days.removeAll(keepingCapacity: true)
            lastDay = (0, 0, "")
        }

        func format(_ timestamp: Int32) -> String {
            guard timestamp > 0 && todayEnd > todayStart else {
                return DateUtils.string(forMessageListDate: timestamp) ?? ""
            }
            if timestamp >= todayStart && timestamp < todayEnd {
                let minute = timestamp / 60
                if let cached = minutes[minute] { return cached }
                let formatted = DateUtils.string(forMessageListDate: timestamp) ?? ""
                minutes[minute] = formatted
                return formatted
            }
            if timestamp >= lastDay.start && timestamp < lastDay.end {
                return lastDay.text
            }
            let hint = (timestamp &+ gmtOffset) / 86_400
            if let entry = days[hint], timestamp >= entry.start && timestamp < entry.end {
                lastDay = entry
                return entry.text
            }
            var t = time_t(timestamp)
            var info = tm()
            localtime_r(&t, &info)
            info.tm_hour = 0
            info.tm_min = 0
            info.tm_sec = 0
            info.tm_isdst = -1
            let start = Int32(clamping: Int64(mktime(&info)))
            info.tm_mday += 1
            info.tm_isdst = -1
            let end = Int32(clamping: Int64(mktime(&info)))
            let formatted = DateUtils.string(forMessageListDate: timestamp) ?? ""
            if timestamp >= start && timestamp < end {
                let entry = (start, end, formatted)
                days[hint] = entry
                lastDay = entry
            }
            return formatted
        }
    }

    enum OrderOp {
        case remove(Int)
        case insert(Int, String)
        case move(Int, Int)
    }

    struct Delta {
        var headOps: [LoomListOp]
        var pinnedOps: [LoomListOp]
        var restOps: [LoomListOp]
        var removedKeys: [String]
        var upsertedEntries: [(String, AppearanceWrapperEntry<UIChatListEntry>)]
        var upsertedLegacy: [(String, ChatListRow)]
        var removedLegacy: [String]
        var orderOps: [OrderOp]
        var pinnedKeys: [String]?
        var preload: [ChatHistoryPreloadItem]?

        mutating func append(_ next: Delta) {
            if !upsertedEntries.isEmpty && !next.removedKeys.isEmpty {
                let removed = Set(next.removedKeys)
                upsertedEntries.removeAll { removed.contains($0.0) }
            }
            if !upsertedLegacy.isEmpty && !next.removedLegacy.isEmpty {
                let removed = Set(next.removedLegacy)
                upsertedLegacy.removeAll { removed.contains($0.0) }
            }
            headOps.append(contentsOf: next.headOps)
            pinnedOps.append(contentsOf: next.pinnedOps)
            restOps.append(contentsOf: next.restOps)
            removedKeys.append(contentsOf: next.removedKeys)
            upsertedEntries.append(contentsOf: next.upsertedEntries)
            upsertedLegacy.append(contentsOf: next.upsertedLegacy)
            removedLegacy.append(contentsOf: next.removedLegacy)
            orderOps.append(contentsOf: next.orderOps)
            if let keys = next.pinnedKeys { pinnedKeys = keys }
            if let items = next.preload { preload = items }
        }
    }

    static func apply(_ delta: Delta, entries: inout [String: AppearanceWrapperEntry<UIChatListEntry>], legacy: inout [String: ChatListRow], order: inout [String]) {
        for k in delta.removedKeys { entries.removeValue(forKey: k) }
        for (k, e) in delta.upsertedEntries { entries[k] = e }
        for k in delta.removedLegacy { legacy.removeValue(forKey: k) }
        for (k, item) in delta.upsertedLegacy { legacy[k] = item }
        for op in delta.orderOps {
            switch op {
            case let .remove(idx):
                if idx >= 0 && idx < order.count { order.remove(at: idx) }
            case let .insert(idx, key):
                order.insert(key, at: max(0, min(order.count, idx)))
            case let .move(from, to):
                if from >= 0 && from < order.count && to >= 0 && to < order.count && from != to {
                    order.insert(order.remove(at: from), at: to)
                }
            }
        }
    }

    struct Prepared {
        let head: [Value]
        let pinned: [Value]
        let rest: [Value]
        let pinnedKeys: [String]
        let entries: [String: AppearanceWrapperEntry<UIChatListEntry>]
        let legacy: [String: ChatListRow]
        let peers: [Peer]
        let keys: [String]
        let preload: [ChatHistoryPreloadItem]
        let refreshAt: Double
        let pending: Bool
        let hideContent: Bool
        let autohide: Autohide?
        let delta: Delta?

        init(head: [Value], pinned: [Value], rest: [Value], pinnedKeys: [String], entries: [String: AppearanceWrapperEntry<UIChatListEntry>], legacy: [String: ChatListRow], peers: [Peer], keys: [String], preload: [ChatHistoryPreloadItem], refreshAt: Double, pending: Bool, hideContent: Bool, autohide: Autohide?, delta: Delta? = nil) {
            self.head = head
            self.pinned = pinned
            self.rest = rest
            self.pinnedKeys = pinnedKeys
            self.entries = entries
            self.legacy = legacy
            self.peers = peers
            self.keys = keys
            self.preload = preload
            self.refreshAt = refreshAt
            self.pending = pending
            self.hideContent = hideContent
            self.autohide = autohide
            self.delta = delta
        }
    }

    struct Autohide: Equatable {
        let key: String
        let hidden: Bool
        let untilOverscroll: Bool
        let archive: Bool
    }

    final class Cache {
        var records: [String: (AppearanceWrapperEntry<UIChatListEntry>, Value)] = [:]
        var stale: [String: Value] = [:]
        var legacy: [String: (AppearanceWrapperEntry<UIChatListEntry>, ChatListRow, CGFloat)] = [:]
        var presenceExpiries: [String: Double] = [:]
        var dayStart: Double = 0
        var compact = false
        var savedMessages = false
        var width: CGFloat = 0
        var tagged: Set<String> = []
        var previousFolderTagTopicWidths: [String: (entry: AppearanceWrapperEntry<UIChatListEntry>, width: CGFloat)] = [:]
        let dates = DateCache()
        var lastEntries: [AppearanceWrapperEntry<UIChatListEntry>] = []
        var lastKeys: [String] = []
        var lastHeadCount = 0
        var lastPinnedCount = 0
        var lastRestSorted = false
        var opsReady = false
        var lastHideContent = false
        var lastAutohide: Autohide?
        var lastRefreshAt: Double = 0
        let pinnedDirty = Atomic<Bool>(value: false)

        func clearOps() {
            opsReady = false
            lastEntries.removeAll()
            lastKeys.removeAll()
            lastHeadCount = 0
            lastPinnedCount = 0
            lastRestSorted = false
            lastAutohide = nil
        }

        @discardableResult
        func invalidateExpired(now: Double, dayStart: Double) -> Int {
            if self.dayStart != 0 && self.dayStart != dayStart {
                let count = records.count
                self.dayStart = dayStart
                records.removeAll()
                legacy.removeAll()
                previousFolderTagTopicWidths.removeAll()
                presenceExpiries.removeAll()
                clearOps()
                return count
            }
            self.dayStart = dayStart
            guard !presenceExpiries.isEmpty else { return 0 }
            var evicted = 0
            for (key, expiresAt) in presenceExpiries where expiresAt <= now {
                records.removeValue(forKey: key)
                presenceExpiries.removeValue(forKey: key)
                evicted += 1
            }
            if evicted > 0 { clearOps() }
            return evicted
        }
    }

    static func presenceOfflineAt(_ presence: TelegramUserPresence?, timeDifference: TimeInterval, now: Double) -> Double? {
        guard let presence else { return nil }
        if case let .online(at: until) = relativeUserPresenceStatus(presence, timeDifference: timeDifference, relativeTo: Int32(clamping: Int64(now))) {
            return Double(until) + 1
        }
        return nil
    }

    private static func presenceExpiry(for entry: UIChatListEntry, context: any AccountContextProtocol, now: Double) -> Double? {
        guard case let .chat(item, _, _, _, _, _, _, _, _, _, _, _) = entry,
              let presence = item.presence?._asPresence(), item.storyStats?.hasLiveItems != true,
              context.peerId != item.renderedPeer.peerId, item.renderedPeer.peerId != servicePeerId else { return nil }
        return presenceOfflineAt(presence, timeDifference: context.timeDifference, now: now)
    }

    static let rowHeight: CGFloat = 70
    static let deferThreshold = 8
    private static let preloadLimit = 30
    private static let pendingShape = LoomShape.of(sorted: ["height", "id", "kind", "next"])

    static func pendingRecord(key: String, next: String = "") -> Value {
        .record(LoomRecord(shape: pendingShape, values: [.double(Double(rowHeight)), .string(key), .string("pending"), .string(next)]))
    }

    private static func sameRow(_ lhs: AppearanceWrapperEntry<UIChatListEntry>, _ rhs: AppearanceWrapperEntry<UIChatListEntry>) -> Bool {
        if lhs === rhs, case .chat = lhs.entry { return true }
        return lhs.entry == rhs.entry && lhs.appearance == rhs.appearance
    }

    static func deferrable(_ entries: [AppearanceWrapperEntry<UIChatListEntry>], cache: Cache, window: Int) -> Bool {
        guard entries.count > window + deferThreshold else { return false }
        let hasRecords = !cache.records.isEmpty
        var count = 0
        for entry in entries[window...] where entry.entry.index.pinningIndex == nil {
            if hasRecords {
                let key = self.key(entry.entry.stableId)
                if let cached = cache.records[key], sameRow(cached.0, entry) { continue }
            }
            count += 1
            if count >= deferThreshold { return true }
        }
        return false
    }

    static func link(_ head: inout [Value], _ pinned: inout [Value], _ rest: inout [Value], cache: Cache) {
        var next = ""
        var shapes: [ObjectIdentifier: (shape: LoomShape, at: Int)] = [:]
        var lastShape: LoomShape?
        var idAt = -1, nextAt = -1
        func pass(_ list: inout [Value]) {
            var i = list.count - 1
            while i >= 0 {
                defer { i -= 1 }
                guard case var .record(fields) = list[i] else { continue }
                if fields.shape !== lastShape {
                    lastShape = fields.shape
                    idAt = fields.shape.index(of: "id") ?? -1
                    nextAt = fields.shape.index(of: "next") ?? -1
                }
                guard idAt >= 0, case let .string(id) = fields.values[idAt] else { continue }
                defer { next = id }
                if nextAt >= 0, case let .string(current) = fields.values[nextAt], current == next { continue }
                let value: Value
                if nextAt >= 0 {
                    list[i] = .null
                    let index = cache.records.index(forKey: id)
                    if let index { cache.records.values[index].1 = .null }
                    fields["next"] = .string(next)
                    value = .record(fields)
                    if let index { cache.records.values[index].1 = value }
                } else {
                    let source = ObjectIdentifier(fields.shape)
                    let target: (shape: LoomShape, at: Int)
                    if let known = shapes[source] {
                        target = known
                    } else {
                        var keys = fields.keys
                        var at = 0
                        while at < keys.count, keys[at] < "next" { at += 1 }
                        keys.insert("next", at: at)
                        target = (LoomShape.of(sorted: keys), at)
                        shapes[source] = target
                    }
                    var values: [Value] = []
                    values.reserveCapacity(fields.count + 1)
                    values.append(contentsOf: fields.values[..<target.at])
                    values.append(.string(next))
                    values.append(contentsOf: fields.values[target.at...])
                    value = .record(LoomRecord(shape: target.shape, values: values))
                    if let cached = cache.records[id] { cache.records[id] = (cached.0, value) }
                }
                list[i] = value
            }
        }
        pass(&rest)
        pass(&pinned)
        pass(&head)
    }

    static func dependsOnWidth(_ entry: UIChatListEntry, record: Value) -> Bool {
        if case let .chat(_, _, _, _, _, _, _, _, folders, _, _, _) = entry, folders?.showTags == true { return true }
        guard case let .record(fields) = record else { return false }
        return fields["topic"]?.text.isEmpty == false || fields["chips"] != nil
    }

    static func prepare(_ entries: [AppearanceWrapperEntry<UIChatListEntry>], cache: Cache, width: CGFloat, groupId: EngineChatList.Group, context: any AccountContextProtocol, window: Int = .max, makeItem: (AppearanceWrapperEntry<UIChatListEntry>) -> ChatListRow, seedOps: Bool = false, unchangedKeys: [String] = []) -> Prepared {
        var head: [Value] = []
        var pinned: [Value] = []
        var rest: [Value] = []
        var pinnedKeys: [String] = []
        var zone = 0
        rest.reserveCapacity(entries.count)
        func place(_ record: Value, key: String, pinnedChat: Bool) {
            if pinnedChat && zone < 2 {
                zone = 1
                pinned.append(record)
                pinnedKeys.append(key)
            } else {
                if zone == 1 { zone = 2 }
                if zone == 0 { head.append(record) } else { rest.append(record) }
            }
        }
        let compact = context.layout == .minimisize
        if cache.compact != compact {
            cache.compact = compact
            for (key, value) in cache.records { cache.stale[key] = value.1 }
            cache.records.removeAll()
            cache.previousFolderTagTopicWidths.removeAll()
            cache.presenceExpiries.removeAll()
        }
        if cache.width != width {
            cache.width = width
            for key in cache.tagged {
                if let previous = cache.records.removeValue(forKey: key),
                   case let .record(fields) = previous.1, let width = fields["folderTagTopicWidth"]?.asDouble {
                    cache.previousFolderTagTopicWidths[key] = (previous.0, CGFloat(width))
                }
            }
        }
        let nowDate = Date()
        let now = nowDate.timeIntervalSince1970
        let calendar = Calendar.current
        let dayStart = calendar.startOfDay(for: nowDate).timeIntervalSince1970
        cache.invalidateExpired(now: now, dayStart: dayStart)
        cache.dates.prepare(now: nowDate, dayStart: dayStart, calendar: calendar)
        var tagged: Set<String> = []
        var byKey: [String: AppearanceWrapperEntry<UIChatListEntry>] = [:]
        byKey.reserveCapacity(entries.count)
        var legacy: [String: ChatListRow] = [:]
        var nextRecords: [String: (AppearanceWrapperEntry<UIChatListEntry>, Value)] = [:]
        nextRecords.reserveCapacity(min(entries.count, window))
        var nextLegacy: [String: (AppearanceWrapperEntry<UIChatListEntry>, ChatListRow, CGFloat)] = [:]
        var nextPresenceExpiries: [String: Double] = [:]
        var nextStale: [String: Value] = [:]
        var peers: [Peer] = []
        var preload: [ChatHistoryPreloadItem] = []
        var refreshAt = cache.dates.refreshAt
        var pending = false
        var hideContent = false
        var autohide: Autohide?
        lazy var topicCache = TopicPreviewCache()
        lazy var activityCache = ActivityCache()
        let hasPinned = entries.contains { $0.entry.index.pinningIndex != nil && !isAd($0.entry) && route($0.entry) == .chat }
        var keys = unchangedKeys
        if keys.isEmpty {
            keys.reserveCapacity(entries.count)
            if cache.records.isEmpty || window < entries.count {
                for entry in entries {
                    keys.append(key(entry.entry.stableId))
                }
            }
        }
        for (position, entry) in entries.enumerated() {
            let key: String
            if position < keys.count {
                key = keys[position]
            } else {
                key = self.key(entry.entry.stableId)
                keys.append(key)
            }
            if zone == 0, !hasPinned, case .chat = entry.entry { zone = 2 }
            if !hideContent, case let .chat(_, _, _, _, _, _, _, hidden, _, _, _, _) = entry.entry, hidden { hideContent = true }
            if preload.count < preloadLimit, case let .chat(item, _, _, _, _, _, _, _, _, _, _, _) = entry.entry {
                preload.append(ChatHistoryPreloadItem(index: entry.entry.index, threadId: nil, isMuted: item.isMuted, hasUnread: !unreadBadge(item.readCounters, mention: item.hasUnseenMentions, transfer: chatListHasUnreadIncomingGramTransfer(item.messages.map { $0._asMessage() }, readState: item.readCounters, accountPeerId: context.peerId)).isEmpty))
            }
            byKey[key] = entry
            if autohide == nil, let status = hideStatus(entry.entry) {
                let archive: Bool
                if case .group = entry.entry { archive = true } else { archive = false }
                autohide = Autohide(key: key, hidden: status == .hidden(true), untilOverscroll: status.isHidden, archive: archive)
                if !archive, status == .hidden(true) {
                    place(autohiddenRecord(key: key), key: key, pinnedChat: entry.entry.index.pinningIndex != nil && !isAd(entry.entry))
                    continue
                }
            }
            if isNative(entry.entry) {
                if let offlineAt = presenceExpiry(for: entry.entry, context: context, now: now) {
                    refreshAt = min(refreshAt, offlineAt)
                    nextPresenceExpiries[key] = offlineAt
                }
                let pinnedChat = entry.entry.index.pinningIndex != nil && !isAd(entry.entry)
                if let cached = cache.records[key], sameRow(cached.0, entry) {
                    place(cached.1, key: key, pinnedChat: pinnedChat)
                    nextRecords[key] = cached
                    if cache.tagged.contains(key) { tagged.insert(key) }
                } else if position >= window && !pinnedChat {
                    if let shown = cache.records[key]?.1 ?? cache.stale[key] {
                        place(shown, key: key, pinnedChat: false)
                        nextStale[key] = shown
                    } else {
                        place(pendingRecord(key: key, next: position + 1 < keys.count ? keys[position + 1] : ""), key: key, pinnedChat: false)
                    }
                    pending = true
                    continue
                } else {
                    let previous = cache.previousFolderTagTopicWidths.removeValue(forKey: key)
                    let previousTopicWidth = previous.flatMap { $0.entry == entry ? $0.width : nil } ?? 0
                    let next = position + 1 < keys.count ? keys[position + 1] : ""
                    if let record = record(entry.entry, key: key, next: next, groupId: groupId, savedMessages: cache.savedMessages, context: context,
                                           width: width, dates: cache.dates, previousFolderTagTopicWidth: previousTopicWidth,
                                           topicCache: topicCache, activityCache: activityCache) {
                        place(record, key: key, pinnedChat: pinnedChat)
                        nextRecords[key] = (entry, record)
                        if dependsOnWidth(entry.entry, record: record) { tagged.insert(key) }
                        if case let .chat(item, _, _, _, _, _, _, _, _, _, _, _) = entry.entry {
                            appendRowPeers(item, to: &peers)
                        }
                    }
                }
            } else if case .space = entry.entry {
                let row = spaceRecord(key: key)
                place(row, key: key, pinnedChat: false)
                nextRecords[key] = (entry, row)
            } else {
                let item: ChatListRow
                if let cached = cache.legacy[key], cached.0 == entry, cached.2 == width {
                    item = cached.1
                } else {
                    item = makeItem(entry)
                    item.makeSize(width)
                }
                legacy[key] = item
                nextLegacy[key] = (entry, item, width)
                var row: Value?
                switch route(entry.entry) {
                case .synthetic:
                    if let synthetic = synthesized(entry.entry, messages: (item as? ChatListRowItem).map { row in row.message.map { [$0] } ?? [] }), let record = record(synthetic.entry, key: key, groupId: groupId, context: context, width: width, dates: cache.dates) {
                        row = applySynthetic(record, synthetic.synthetic)
                        if case let .chat(chat, _, _, _, _, _, _, _, _, _, _, _) = synthetic.entry {
                            appendRowPeers(chat, to: &peers, includeAuthors: false)
                        }
                    }
                case .archive:
                    row = archiveRecord(entry.entry, key: key, item: item, context: context, dates: cache.dates)
                case .state:
                    row = notice(entry.entry, key: key, height: item.height, width: width, peers: &peers)
                case .chat, .space, .none:
                    row = nil
                }
                if let row {
                    place(row, key: key, pinnedChat: false)
                    nextRecords[key] = (entry, row)
                    if dependsOnWidth(entry.entry, record: row) { tagged.insert(key) }
                }
            }
        }
        cache.records = nextRecords
        cache.previousFolderTagTopicWidths = cache.previousFolderTagTopicWidths.filter { byKey[$0.key] == $0.value.entry }
        cache.stale = nextStale
        cache.presenceExpiries = nextPresenceExpiries
        cache.tagged = tagged
        cache.legacy = nextLegacy
        nextRecords.removeAll()
        link(&head, &pinned, &rest, cache: cache)
        if seedOps {
            if !pending && autohide?.archive != false && head.count + pinned.count + rest.count == entries.count {
                cache.lastEntries = entries
                cache.lastKeys = keys
                cache.lastHeadCount = head.count
                cache.lastPinnedCount = pinned.count
                cache.lastHideContent = hideContent
                cache.lastAutohide = autohide
                cache.lastRefreshAt = refreshAt
                cache.opsReady = true
            } else {
                cache.clearOps()
            }
        }
        return Prepared(head: head, pinned: pinned, rest: rest, pinnedKeys: pinnedKeys, entries: byKey, legacy: legacy, peers: peers, keys: keys, preload: preload, refreshAt: refreshAt, pending: pending, hideContent: hideContent, autohide: autohide)
    }

    private static func withNext(_ value: Value, _ next: String) -> Value {
        guard case var .record(fields) = value else { return value }
        if let idx = fields.shape.index(of: "next"), case let .string(cur) = fields.values[idx], cur == next {
            return value
        }
        fields["next"] = .string(next)
        return .record(fields)
    }

    private static func nextField(of value: Value) -> String {
        guard case let .record(fields) = value, let idx = fields.shape.index(of: "next"), case let .string(cur) = fields.values[idx] else {
            return ""
        }
        return cur
    }

    private static func buildDeltaRow(
        _ entry: AppearanceWrapperEntry<UIChatListEntry>,
        key: String,
        cache: Cache,
        width: CGFloat,
        groupId: EngineChatList.Group,
        context: any AccountContextProtocol,
        now: Double,
        activityCache: @autoclosure () -> ActivityCache,
        makeItem: (AppearanceWrapperEntry<UIChatListEntry>) -> ChatListRow,
        peers: inout [Peer],
        upsertedLegacy: inout [(String, ChatListRow)],
        removedLegacy: inout [String]
    ) -> Value? {
        if isNative(entry.entry) {
            cache.presenceExpiries[key] = presenceExpiry(for: entry.entry, context: context, now: now)
            guard let rec = record(entry.entry, key: key, groupId: groupId, savedMessages: cache.savedMessages, context: context, width: width, dates: cache.dates, activityCache: activityCache()) else { return nil }
            if cache.legacy.removeValue(forKey: key) != nil {
                removedLegacy.append(key)
            }
            if case let .chat(item, _, _, _, _, _, _, _, _, _, _, _) = entry.entry {
                appendRowPeers(item, to: &peers)
                if dependsOnWidth(entry.entry, record: rec) { cache.tagged.insert(key) } else { cache.tagged.remove(key) }
            }
            return rec
        }
        cache.presenceExpiries.removeValue(forKey: key)
        cache.tagged.remove(key)
        if case .space = entry.entry {
            if cache.legacy.removeValue(forKey: key) != nil {
                removedLegacy.append(key)
            }
            return spaceRecord(key: key)
        }
        let item: ChatListRow
        if let cached = cache.legacy[key], cached.0 == entry, cached.2 == width {
            item = cached.1
        } else {
            item = makeItem(entry)
            item.makeSize(width)
        }
        cache.legacy[key] = (entry, item, width)
        upsertedLegacy.append((key, item))
        switch route(entry.entry) {
        case .synthetic:
            guard let synthetic = synthesized(entry.entry, messages: (item as? ChatListRowItem).map { row in row.message.map { [$0] } ?? [] }),
                  let rec = record(synthetic.entry, key: key, groupId: groupId, context: context, width: width, dates: cache.dates) else { return nil }
            if case let .chat(chat, _, _, _, _, _, _, _, _, _, _, _) = synthetic.entry {
                appendRowPeers(chat, to: &peers, includeAuthors: false)
            }
            return applySynthetic(rec, synthetic.synthetic)
        case .archive:
            return archiveRecord(entry.entry, key: key, item: item, context: context, dates: cache.dates)
        case .state:
            return notice(entry.entry, key: key, height: item.height, width: width, peers: &peers)
        case .chat, .space, .none:
            return nil
        }
    }

    private static func notice(_ entry: UIChatListEntry, key: String, height: CGFloat, width: CGFloat, peers: inout [Peer]) -> Value? {
        var fields: [String: Value] = ["id": .string(key), "height": .double(Double(height)), "compact": .bool(width <= 70)]
        switch entry {
        case let .empty(filter, mode, layout, peer, hidden):
            fields["kind"] = "empty"
            fields["isFolder"] = .bool(filter != .allChats)
            fields["isForum"] = .bool(mode.isForum)
            fields["forumId"] = peer.map { .string(String($0.peer.id.toInt64())) } ?? .null
            fields["isCreator"] = .bool(peer?.peer.groupAccess.isCreator == true)
            fields["compactLayout"] = .bool(layout == .minimisize)
            fields["hideContent"] = .bool(hidden)
        case let .loading(filter):
            fields["kind"] = "loading"
            fields["isFolder"] = .bool(filter != .allChats)
        case let .grace(canClose):
            fields["kind"] = "graceBanner"
            fields["close"] = .bool(canClose)
        case let .custom(action):
            fields["kind"] = "banner"
            fields["data"] = action.bannerData
            fields["close"] = .bool(action.canDismiss)
            fields["icon"] = .string(action.icon.map { bannerIcon(key, image: $0) } ?? "")
        case let .birthdays(items):
            let visible = items.prefix(2).map { $0.peer._asPeer() }
            peers.append(contentsOf: visible)
            fields["kind"] = "birthday"
            fields["avatars"] = .list(visible.map { .string(LoomPeerAvatars.name($0.id)) })
            fields["birthdayCount"] = .int(items.count)
            fields["birthdayName"] = .string(visible.first?.compactDisplayTitle ?? "")
        case let .suspicious(review):
            fields["kind"] = "session"
            fields["reviewId"] = .string(String(review.id))
            fields["device"] = .string(review.device)
            fields["location"] = .string(review.location)
        case let .sharedFolderUpdated(folder):
            fields["kind"] = "notice"
            fields["folderUpdate"] = true
            fields["folderId"] = .int(Int(folder.folderId))
            fields["updateCount"] = .int(folder.availableChatsToJoin)
        case .systemDeprecated: fields["kind"] = "deprecated"
        case .auction: fields["kind"] = "activeBids"
        default: return nil
        }
        return .record(fields)
    }

    static func spaceRecord(key: String) -> Value {
        .record(LoomRecord(shape: spaceRecordShape, values: [.string(key), .string("space")]))
    }

    static func deltaSections(_ entries: [AppearanceWrapperEntry<UIChatListEntry>]) -> (headEnd: Int, pinnedEnd: Int, preloadEnd: Int, hideContent: Bool, autohide: Autohide?)? {
        var firstChat: Int?
        var firstPinned: Int?
        var pinnedEnd = 0
        var preloadEnd = preloadLimit
        var hideContent = false
        var autohide: Autohide?
        for (i, row) in entries.enumerated() {
            switch row.entry {
            case let .chat(_, _, addition, _, status, _, _, hidden, _, _, _, _):
                guard status == nil else { return nil }
                if hidden { hideContent = true }
                if firstChat == nil { firstChat = i }
                if firstPinned == nil || pinnedEnd == i, addition == nil, row.entry.index.pinningIndex != nil {
                    if firstPinned == nil { firstPinned = i }
                    pinnedEnd = i + 1
                }
            case .auction, .empty, .loading:
                return nil
            default:
                guard route(row.entry) != .none else { return nil }
                if i < preloadEnd { preloadEnd += 1 }
                if autohide == nil, let status = hideStatus(row.entry) {
                    autohide = Autohide(key: key(row.entry.stableId), hidden: status == .hidden(true), untilOverscroll: status.isHidden, archive: true)
                }
            }
        }
        let headEnd = firstPinned ?? firstChat ?? entries.count
        return (headEnd, max(headEnd, pinnedEnd), preloadEnd, hideContent, autohide)
    }

    static func mergeReusedChats(
        _ previous: ArraySlice<AppearanceWrapperEntry<UIChatListEntry>>,
        _ current: ArraySlice<AppearanceWrapperEntry<UIChatListEntry>>,
        identity: (AppearanceWrapperEntry<UIChatListEntry>) -> UIChatListEntryId
    ) -> LoomListMerge.Result<AppearanceWrapperEntry<UIChatListEntry>>? {
        guard previous.count == current.count else { return nil }
        var updates: [(Int, AppearanceWrapperEntry<UIChatListEntry>, Int)] = []
        for offset in 0..<current.count {
            let old = previous[previous.startIndex + offset]
            let new = current[current.startIndex + offset]
            guard case let .chat(oldItem, _, nil, oldFilter, _, _, _, _, _, _, _, _) = old.entry else { return nil }
            if old === new { continue }
            guard case let .chat(newItem, _, nil, newFilter, _, _, _, _, _, _, _, _) = new.entry else { return nil }
            if oldItem === newItem {
                guard oldFilter.folderSharingId == newFilter.folderSharingId else { return nil }
            } else {
                guard offset > 0, old.entry.index == new.entry.index, identity(old) == identity(new) else { return nil }
            }
            if !sameRow(old, new) { updates.append((offset, new, offset)) }
        }
        return LoomListMerge.Result(removed: [], inserted: [], updated: updates)
    }

    static func prepareOps(_ entries: [AppearanceWrapperEntry<UIChatListEntry>], cache: Cache, width: CGFloat, groupId: EngineChatList.Group, context: any AccountContextProtocol, makeItem: (AppearanceWrapperEntry<UIChatListEntry>) -> ChatListRow) -> Prepared {
        func rebuild(unchangedKeys: [String] = []) -> Prepared {
            cache.clearOps()
            return prepare(entries, cache: cache, width: width, groupId: groupId, context: context, makeItem: makeItem, seedOps: true, unchangedKeys: unchangedKeys)
        }

        let compact = context.layout == .minimisize
        let nowDate = Date()
        let now = nowDate.timeIntervalSince1970
        let calendar = Calendar.current
        let dayStart = calendar.startOfDay(for: nowDate).timeIntervalSince1970
        let pinnedWasDirty = cache.pinnedDirty.swap(false)
        if !cache.opsReady || entries.isEmpty || cache.compact != compact || cache.width != width || pinnedWasDirty || (cache.dayStart != 0 && cache.dayStart != dayStart) || cache.invalidateExpired(now: now, dayStart: dayStart) > 0 {
            return rebuild()
        }
        cache.dates.prepare(now: nowDate, dayStart: dayStart, calendar: calendar)

        guard let (headEnd, pinnedEnd, preloadEnd, hideContent, autohide) = deltaSections(entries), autohide == cache.lastAutohide else {
            return rebuild()
        }

        let oldHeadEnd = cache.lastHeadCount
        let oldPinnedEnd = oldHeadEnd + cache.lastPinnedCount
        let oldHeadSlice = cache.lastEntries[0..<oldHeadEnd]
        let oldPinnedSlice = cache.lastEntries[oldHeadEnd..<oldPinnedEnd]
        let oldRestSlice = cache.lastEntries[oldPinnedEnd..<cache.lastEntries.count]
        let headSlice = entries[0..<headEnd]
        let pinnedSlice = entries[headEnd..<pinnedEnd]
        let restSlice = entries[pinnedEnd..<entries.count]

        func identity(_ row: AppearanceWrapperEntry<UIChatListEntry>) -> UIChatListEntryId {
            row.entry.stableId
        }

        @inline(__always)
        func diffSection(_ left: ArraySlice<AppearanceWrapperEntry<UIChatListEntry>>, _ right: ArraySlice<AppearanceWrapperEntry<UIChatListEntry>>, assumeLeftSorted: Bool) -> (result: LoomListMerge.Result<AppearanceWrapperEntry<UIChatListEntry>>, sorted: Bool) {
            if assumeLeftSorted, let result = mergeReusedChats(left, right, identity: identity) {
                return (result, true)
            }
            if let sorted = LoomListMerge.mergeSorted(
                left: left,
                right: right,
                id: identity,
                isEqual: sameRow,
                comesBefore: { $0.entry.index > $1.entry.index },
                assumeLeftSorted: assumeLeftSorted
            ) {
                return (sorted, true)
            }
            return (LoomListMerge.mergeKeyed(left: left, right: right, id: identity, isEqual: sameRow), false)
        }

        let headRes = diffSection(oldHeadSlice, headSlice, assumeLeftSorted: false).result
        let pinnedRes = diffSection(oldPinnedSlice, pinnedSlice, assumeLeftSorted: false).result
        let restDiff = diffSection(oldRestSlice, restSlice, assumeLeftSorted: cache.lastRestSorted)
        let restRes = restDiff.result
        cache.lastRestSorted = restDiff.sorted

        let headChanges = headRes.removed.count + headRes.inserted.count + headRes.updated.count
        let pinnedChanges = pinnedRes.removed.count + pinnedRes.inserted.count + pinnedRes.updated.count
        let restChanges = restRes.removed.count + restRes.inserted.count + restRes.updated.count
        let totalChanges = headChanges + pinnedChanges + restChanges

        if totalChanges > max(64, entries.count / 4) {
            let updatesOnly = totalChanges == headRes.updated.count + pinnedRes.updated.count + restRes.updated.count
            let keys = updatesOnly && entries.count == cache.lastKeys.count ? cache.lastKeys : []
            return rebuild(unchangedKeys: keys)
        }

        if totalChanges == 0 && hideContent == cache.lastHideContent {
            let empty = Delta(headOps: [], pinnedOps: [], restOps: [], removedKeys: [], upsertedEntries: [], upsertedLegacy: [], removedLegacy: [], orderOps: [], pinnedKeys: nil, preload: nil)
            return Prepared(head: [], pinned: [], rest: [], pinnedKeys: [], entries: [:], legacy: [:], peers: [], keys: [], preload: [], refreshAt: cache.lastRefreshAt, pending: false, hideContent: hideContent, autohide: autohide, delta: empty)
        }

        struct SectionPlan {
            var ops: [LoomListOp] = []
            var pendingInserts: [(opIndex: Int, finalIdx: Int, key: String, entry: AppearanceWrapperEntry<UIChatListEntry>)] = []
            var pendingUpdates: [(finalIdx: Int, key: String, entry: AppearanceWrapperEntry<UIChatListEntry>)] = []
            var linkChecks: [(key: String, idx: Int)] = []
            var firstChanged = false
        }

        var removedKeys: [String] = []
        var upsertedEntries: [(String, AppearanceWrapperEntry<UIChatListEntry>)] = []
        var upsertedLegacy: [(String, ChatListRow)] = []
        var removedLegacy: [String] = []
        var orderOps: [OrderOp] = []
        var peers: [Peer] = []

        func phaseA(
            result: LoomListMerge.Result<AppearanceWrapperEntry<UIChatListEntry>>,
            sectionOffset: Int,
            sectionCount: inout Int
        ) -> SectionPlan {
            var plan = SectionPlan()
            if result.removed.isEmpty && result.inserted.isEmpty && result.updated.isEmpty { return plan }
            let oldFirstKey = sectionCount > 0 ? cache.lastKeys[sectionOffset] : nil

            var removedSet = Set<Int>(minimumCapacity: result.removed.count)
            for r in result.removed { removedSet.insert(r) }
            var movedOld = Set<Int>()
            for (_, _, oldIdx) in result.inserted {
                if let oldIdx, removedSet.contains(oldIdx) { movedOld.insert(oldIdx) }
            }
            var pureDeletes: [Int] = []
            pureDeletes.reserveCapacity(result.removed.count - movedOld.count)
            for r in result.removed where !movedOld.contains(r) { pureDeletes.append(r) }

            for r in pureDeletes.reversed() {
                if r > 0 { plan.linkChecks.append((cache.lastKeys[sectionOffset + r - 1], r - 1)) }
                let k = cache.lastKeys.remove(at: sectionOffset + r)
                cache.lastEntries.remove(at: sectionOffset + r)
                sectionCount -= 1
                removedKeys.append(k)
                cache.records.removeValue(forKey: k)
                cache.presenceExpiries.removeValue(forKey: k)
                cache.tagged.remove(k)
                if cache.legacy.removeValue(forKey: k) != nil { removedLegacy.append(k) }
                plan.ops.append(.remove(key: .string(k), at: r))
                orderOps.append(.remove(sectionOffset + r))
                var li = 0
                while li < plan.linkChecks.count {
                    if plan.linkChecks[li].idx == r {
                        plan.linkChecks.remove(at: li)
                    } else {
                        if plan.linkChecks[li].idx > r { plan.linkChecks[li].idx -= 1 }
                        li += 1
                    }
                }
            }

            var pendingMoves: [(oldIdx: Int, curPos: Int)] = []
            if !movedOld.isEmpty {
                pendingMoves.reserveCapacity(movedOld.count)
                var delCursor = 0
                for r in result.removed where movedOld.contains(r) {
                    while delCursor < pureDeletes.count && pureDeletes[delCursor] < r { delCursor += 1 }
                    pendingMoves.append((oldIdx: r, curPos: r - delCursor))
                }
            }

            for (newIdx, item, oldIdxOpt) in result.inserted {
                if let oldIdx = oldIdxOpt, let pmIdx = pendingMoves.firstIndex(where: { $0.oldIdx == oldIdx }) {
                    let from = pendingMoves[pmIdx].curPos
                    pendingMoves.remove(at: pmIdx)
                    for k in pendingMoves.indices where pendingMoves[k].curPos > from { pendingMoves[k].curPos -= 1 }
                    var target = newIdx
                    for m in pendingMoves where m.curPos < target { target += 1 }
                    if from > 0 { plan.linkChecks.append((cache.lastKeys[sectionOffset + from - 1], from - 1)) }
                    let movedKey = cache.lastKeys[sectionOffset + from]
                    let oldEntry = cache.lastEntries[sectionOffset + from]
                    if from != target {
                        let rk = cache.lastKeys.remove(at: sectionOffset + from)
                        let re = cache.lastEntries.remove(at: sectionOffset + from)
                        cache.lastKeys.insert(rk, at: sectionOffset + target)
                        cache.lastEntries.insert(re, at: sectionOffset + target)
                        plan.ops.append(.move(key: .string(rk), to: target, from: from))
                        orderOps.append(.move(sectionOffset + from, sectionOffset + target))
                        for li in plan.linkChecks.indices {
                            let cur = plan.linkChecks[li].idx
                            if cur == from {
                                plan.linkChecks[li].idx = target
                            } else if from < target && cur > from && cur <= target {
                                plan.linkChecks[li].idx = cur - 1
                            } else if target < from && cur >= target && cur < from {
                                plan.linkChecks[li].idx = cur + 1
                            }
                        }
                    }
                    if target > 0 { plan.linkChecks.append((cache.lastKeys[sectionOffset + target - 1], target - 1)) }
                    plan.linkChecks.append((movedKey, target))
                    for k in pendingMoves.indices where pendingMoves[k].curPos >= target { pendingMoves[k].curPos += 1 }
                    if !sameRow(oldEntry, item) {
                        cache.lastEntries[sectionOffset + target] = item
                        plan.pendingUpdates.append((finalIdx: newIdx, key: movedKey, entry: item))
                    }
                } else {
                    var target = newIdx
                    for m in pendingMoves where m.curPos < target { target += 1 }
                    let k = self.key(item.entry.stableId)
                    cache.lastKeys.insert(k, at: sectionOffset + target)
                    cache.lastEntries.insert(item, at: sectionOffset + target)
                    sectionCount += 1
                    for li in plan.linkChecks.indices where plan.linkChecks[li].idx >= target {
                        plan.linkChecks[li].idx += 1
                    }
                    if target > 0 { plan.linkChecks.append((cache.lastKeys[sectionOffset + target - 1], target - 1)) }
                    let opIdx = plan.ops.count
                    plan.ops.append(.insert(at: target, record: .null))
                    orderOps.append(.insert(sectionOffset + target, k))
                    plan.pendingInserts.append((opIndex: opIdx, finalIdx: newIdx, key: k, entry: item))
                    for k in pendingMoves.indices where pendingMoves[k].curPos >= target { pendingMoves[k].curPos += 1 }
                }
            }

            for (newIdx, item, _) in result.updated {
                let k = cache.lastKeys[sectionOffset + newIdx]
                cache.lastEntries[sectionOffset + newIdx] = item
                plan.pendingUpdates.append((finalIdx: newIdx, key: k, entry: item))
            }

            let newFirstKey = sectionCount > 0 ? cache.lastKeys[sectionOffset] : nil
            plan.firstChanged = oldFirstKey != newFirstKey
            return plan
        }

        var headCount = cache.lastHeadCount
        var pinnedCount = cache.lastPinnedCount
        var restCount = cache.lastEntries.count - headCount - pinnedCount
        var headPlan = phaseA(result: headRes, sectionOffset: 0, sectionCount: &headCount)
        var pinnedPlan = phaseA(result: pinnedRes, sectionOffset: headCount, sectionCount: &pinnedCount)
        var restPlan = phaseA(result: restRes, sectionOffset: headCount + pinnedCount, sectionCount: &restCount)
        cache.lastHeadCount = headCount
        cache.lastPinnedCount = pinnedCount

        if headCount > 0 && (pinnedPlan.firstChanged || (pinnedCount == 0 && restPlan.firstChanged)) {
            let lastIdx = headCount - 1
            headPlan.linkChecks.append((cache.lastKeys[lastIdx], lastIdx))
        }
        if pinnedCount > 0 && restPlan.firstChanged {
            let lastIdx = pinnedCount - 1
            pinnedPlan.linkChecks.append((cache.lastKeys[headCount + lastIdx], lastIdx))
        }

        func expectedNext(section: Int, index: Int) -> String {
            let global: Int
            switch section {
            case 0: global = index
            case 1: global = headCount + index
            default: global = headCount + pinnedCount + index
            }
            return global + 1 < cache.lastKeys.count ? cache.lastKeys[global + 1] : ""
        }

        lazy var activityCache = ActivityCache()
        func phaseB(section: Int, sectionOffset: Int, sectionCount: Int, plan: inout SectionPlan) -> Bool {
            for ins in plan.pendingInserts {
                guard let built = buildDeltaRow(ins.entry, key: ins.key, cache: cache, width: width, groupId: groupId, context: context, now: now, activityCache: activityCache, makeItem: makeItem, peers: &peers, upsertedLegacy: &upsertedLegacy, removedLegacy: &removedLegacy) else {
                    return false
                }
                let finalRec = withNext(built, expectedNext(section: section, index: ins.finalIdx))
                if case let .insert(at, _) = plan.ops[ins.opIndex] {
                    plan.ops[ins.opIndex] = .insert(at: at, record: finalRec)
                }
                cache.records[ins.key] = (ins.entry, finalRec)
                upsertedEntries.append((ins.key, ins.entry))
            }
            for upd in plan.pendingUpdates {
                guard let built = buildDeltaRow(upd.entry, key: upd.key, cache: cache, width: width, groupId: groupId, context: context, now: now, activityCache: activityCache, makeItem: makeItem, peers: &peers, upsertedLegacy: &upsertedLegacy, removedLegacy: &removedLegacy) else {
                    return false
                }
                let finalRec = withNext(built, expectedNext(section: section, index: upd.finalIdx))
                let oldRec = cache.records[upd.key]?.1
                cache.records[upd.key] = (upd.entry, finalRec)
                upsertedEntries.append((upd.key, upd.entry))
                if let oldRec {
                    if let op = LoomListMerge.diffUpdateOp(key: .string(upd.key), old: oldRec, new: finalRec, at: upd.finalIdx) {
                        plan.ops.append(op)
                    }
                } else {
                    plan.ops.append(.update(key: .string(upd.key), record: finalRec, at: upd.finalIdx))
                }
            }
            if !plan.linkChecks.isEmpty {
                var seen = Set<Int>(minimumCapacity: plan.linkChecks.count)
                for item in plan.linkChecks {
                    guard item.idx >= 0, item.idx < sectionCount, cache.lastKeys[sectionOffset + item.idx] == item.key, seen.insert(item.idx).inserted else { continue }
                    guard let cached = cache.records[item.key] else { continue }
                    let want = expectedNext(section: section, index: item.idx)
                    if nextField(of: cached.1) != want {
                        let patched = withNext(cached.1, want)
                        cache.records[item.key] = (cached.0, patched)
                        plan.ops.append(.patch(key: .string(item.key), fields: ["next": .string(want)], at: item.idx))
                    }
                }
            }
            return true
        }

        if !phaseB(section: 0, sectionOffset: 0, sectionCount: headCount, plan: &headPlan)
            || !phaseB(section: 1, sectionOffset: headCount, sectionCount: pinnedCount, plan: &pinnedPlan)
            || !phaseB(section: 2, sectionOffset: headCount + pinnedCount, sectionCount: restCount, plan: &restPlan) {
            return rebuild()
        }

        let topBound = preloadEnd - pinnedEnd
        let restTopTouched = restRes.removed.contains(where: { $0 < topBound })
            || restRes.inserted.contains(where: { $0.newIndex < topBound })
            || restRes.updated.contains(where: { $0.newIndex < topBound })
        var preload: [ChatHistoryPreloadItem]? = nil
        if headChanges > 0 || pinnedChanges > 0 || restTopTouched {
            var nextPreload: [ChatHistoryPreloadItem] = []
            nextPreload.reserveCapacity(preloadLimit)
            for entry in entries {
                if nextPreload.count >= preloadLimit { break }
                if case let .chat(item, _, _, _, _, _, _, _, _, _, _, _) = entry.entry {
                    nextPreload.append(ChatHistoryPreloadItem(index: entry.entry.index, threadId: nil, isMuted: item.isMuted, hasUnread: !unreadBadge(item.readCounters, mention: item.hasUnseenMentions, transfer: chatListHasUnreadIncomingGramTransfer(item.messages.map { $0._asMessage() }, readState: item.readCounters, accountPeerId: context.peerId)).isEmpty))
                }
            }
            preload = nextPreload
        }

        var refreshAt = cache.dates.refreshAt
        if !cache.presenceExpiries.isEmpty {
            for exp in cache.presenceExpiries.values { refreshAt = min(refreshAt, exp) }
        }
        cache.lastHideContent = hideContent
        cache.lastRefreshAt = refreshAt

        let delta = Delta(
            headOps: headPlan.ops,
            pinnedOps: pinnedPlan.ops,
            restOps: restPlan.ops,
            removedKeys: removedKeys,
            upsertedEntries: upsertedEntries,
            upsertedLegacy: upsertedLegacy,
            removedLegacy: removedLegacy,
            orderOps: orderOps,
            pinnedKeys: pinnedChanges > 0 ? Array(cache.lastKeys[headCount..<(headCount + pinnedCount)]) : nil,
            preload: preload
        )
        return Prepared(head: [], pinned: [], rest: [], pinnedKeys: [], entries: [:], legacy: [:], peers: peers, keys: [], preload: [], refreshAt: refreshAt, pending: false, hideContent: hideContent, autohide: autohide, delta: delta)
    }
}
