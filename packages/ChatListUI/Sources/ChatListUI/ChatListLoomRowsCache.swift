import Cocoa
import DateUtils
import Localization
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit

extension ChatListLoomRows {
    final class DateCache {
        private var dayStart: Double = 0
        private var todayStart: Int32 = 0
        private var todayEnd: Int32 = 0
        private var gmtOffset: Int32 = 0
        private var timeZoneId = ""
        private var language: TelegramLocalization?
        private var minutes: [Int32: String] = [:]
        private var days: [Int32: (start: Int32, end: Int32, text: String)] = [:]
        private var lastDay: (start: Int32, end: Int32, text: String) = (0, 0, "")

        func prepare(now: Date, dayStart: Double) {
            let lang = appCurrentLanguage
            let tz = TimeZone.current
            let offset = Int32(tz.secondsFromGMT(for: now))
            let tzId = tz.identifier
            if self.dayStart == dayStart && self.language === lang && self.gmtOffset == offset && self.timeZoneId == tzId { return }
            self.dayStart = dayStart
            self.language = lang
            self.gmtOffset = offset
            self.timeZoneId = tzId
            self.todayStart = Int32(clamping: Int64(dayStart))
            let next = Calendar.current.date(byAdding: .day, value: 1, to: Date(timeIntervalSince1970: dayStart))?.timeIntervalSince1970 ?? (dayStart + 86_400)
            self.todayEnd = Int32(clamping: Int64(next))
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
        let auctionGiftFiles = AuctionGiftFiles()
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

        var recordCount: Int { records.count }

        func hasRecord(for key: String) -> Bool { records[key] != nil }

        func storePending(_ entry: AppearanceWrapperEntry<UIChatListEntry>, key: String, expiresAt: Double? = nil) {
            records[key] = (entry, ChatListLoomRows.pendingRecord(key: key))
            if let expiresAt { presenceExpiries[key] = expiresAt }
        }
    }

    static func presenceOfflineAt(_ presence: TelegramUserPresence?, timeDifference: TimeInterval, now: Double) -> Double? {
        guard let presence else { return nil }
        if case let .online(at: until) = relativeUserPresenceStatus(presence, timeDifference: timeDifference, relativeTo: Int32(clamping: Int64(now))) {
            return Double(until) + 1
        }
        return nil
    }

    static let rowHeight: CGFloat = 70
    static let deferThreshold = 8

    static func pendingRecord(key: String) -> Value {
        .record(LoomRecord(shape: stubRecordShape, values: [.double(Double(rowHeight)), .string(key), .string("pending")]))
    }

    static func deferrable(_ entries: [AppearanceWrapperEntry<UIChatListEntry>], cache: Cache, window: Int) -> Bool {
        guard entries.count > window + deferThreshold else { return false }
        var count = 0
        for entry in entries[window...] where entry.entry.index.pinningIndex == nil {
            let key = self.key(entry.entry.stableId)
            if cache.records[key]?.0 != entry {
                count += 1
                if count >= deferThreshold { return true }
            }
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
                    idAt = fields.keys.firstIndex(of: "id") ?? -1
                    nextAt = fields.keys.firstIndex(of: "next") ?? -1
                }
                guard idAt >= 0, case let .string(id) = fields.values[idAt] else { continue }
                defer { next = id }
                if nextAt >= 0, case let .string(current) = fields.values[nextAt], current == next { continue }
                let value: Value
                if nextAt >= 0 {
                    list[i] = .null
                    let entry = cache.records.removeValue(forKey: id)?.0
                    fields["next"] = .string(next)
                    value = .record(fields)
                    if let entry { cache.records[id] = (entry, value) }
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

    static func prepare(_ entries: [AppearanceWrapperEntry<UIChatListEntry>], cache: Cache, width: CGFloat, groupId: EngineChatList.Group, context: any AccountContextProtocol, window: Int = .max, makeItem: (AppearanceWrapperEntry<UIChatListEntry>) -> ChatListRow, seedOps: Bool = false) -> Prepared {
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
        func remainingViewportFields() -> (heightBefore: Double, followsSpace: Bool, sessionHeight: Double?, deprecatedHeight: Double?, birthdayHeight: Double?) {
            var heightBefore = 0.0
            var followsSpace = false
            var sessionHeight: Double?
            var deprecatedHeight: Double?
            var birthdayHeight: Double?
            for section in [head, pinned, rest] {
                for case let .record(record) in section {
                    let kind = record["kind"]?.asString
                    if kind == "space" {
                        followsSpace = true
                    } else {
                        let height = record["height"]?.asDouble ?? Double(rowHeight)
                        heightBefore += height
                        if kind == "session" {
                            sessionHeight = height
                        } else if kind == "deprecated" {
                            deprecatedHeight = height
                        } else if kind == "birthday" {
                            birthdayHeight = height
                        }
                    }
                }
            }
            return (heightBefore, followsSpace, sessionHeight, deprecatedHeight, birthdayHeight)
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
        let dayStart = Calendar.current.startOfDay(for: nowDate).timeIntervalSince1970
        cache.invalidateExpired(now: now, dayStart: dayStart)
        cache.dates.prepare(now: nowDate, dayStart: dayStart)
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
        var keys: [String] = []
        var preload: [ChatHistoryPreloadItem] = []
        var refreshAt = dayStart + 86_401
        keys.reserveCapacity(entries.count)
        var pending = false
        var hideContent = false
        var autohide: Autohide?
        var auctionTitle: NSAttributedString?
        let hasPinned = entries.contains { $0.entry.index.pinningIndex != nil && !isAd($0.entry) && route($0.entry) == .chat }
        for (position, entry) in entries.enumerated() {
            let key = self.key(entry.entry.stableId)
            if zone == 0, !hasPinned, case .chat = entry.entry { zone = 2 }
            if !hideContent, case let .chat(_, _, _, _, _, _, _, hidden, _, _, _, _) = entry.entry, hidden { hideContent = true }
            keys.append(key)
            if preload.count < 30, case let .chat(item, _, _, _, _, _, _, _, _, _, _, _) = entry.entry {
                preload.append(ChatHistoryPreloadItem(index: entry.entry.index, threadId: nil, isMuted: item.isMuted, hasUnread: !badgeText(item, messages: item.messages.map { $0._asMessage() }, context: context).isEmpty))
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
                if case let .chat(item, _, _, _, _, _, _, _, _, _, _, _) = entry.entry,
                   let presence = item.presence?._asPresence(),
                   item.storyStats?.hasLiveItems != true,
                   context.peerId != item.renderedPeer.peerId,
                   item.renderedPeer.peerId != servicePeerId,
                   let offlineAt = presenceOfflineAt(presence, timeDifference: context.timeDifference, now: now) {
                    refreshAt = min(refreshAt, offlineAt)
                    nextPresenceExpiries[key] = offlineAt
                }
                let pinnedChat = entry.entry.index.pinningIndex != nil && !isAd(entry.entry)
                if let cached = cache.records[key], cached.0 == entry {
                    place(cached.1, key: key, pinnedChat: pinnedChat)
                    nextRecords[key] = cached
                } else if position >= window && !pinnedChat {
                    if let shown = cache.records[key]?.1 ?? cache.stale[key] {
                        place(shown, key: key, pinnedChat: false)
                        nextStale[key] = shown
                    } else {
                        place(pendingRecord(key: key), key: key, pinnedChat: false)
                    }
                    pending = true
                    continue
                } else {
                    let previous = cache.previousFolderTagTopicWidths.removeValue(forKey: key)
                    let previousTopicWidth = previous.flatMap { $0.entry == entry ? $0.width : nil } ?? 0
                    if let record = record(entry.entry, key: key, groupId: groupId, savedMessages: cache.savedMessages, context: context,
                                           width: width, dates: cache.dates, previousFolderTagTopicWidth: previousTopicWidth) {
                        place(record, key: key, pinnedChat: pinnedChat)
                        nextRecords[key] = (entry, record)
                        if case let .chat(item, _, _, _, _, _, _, _, _, _, _, _) = entry.entry {
                            peers.append(contentsOf: avatarPeers(item))
                            peers.append(contentsOf: embeddedAuthors(item))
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
                    _ = item.makeSize(width, oldWidth: 0)
                }
                legacy[key] = item
                nextLegacy[key] = (entry, item, width)
                var row: Value?
                switch route(entry.entry) {
                case .synthetic:
                    if let synthetic = synthesized(entry.entry, messages: (item as? ChatListRowItem).map { row in row.message.map { [$0] } ?? [] }), let record = record(synthetic.entry, key: key, groupId: groupId, context: context, width: width, dates: cache.dates) {
                        row = applySynthetic(record, synthetic.synthetic)
                        if case let .chat(chat, _, _, _, _, _, _, _, _, _, _, _) = synthetic.entry {
                            peers.append(contentsOf: avatarPeers(chat))
                        }
                    }
                case .archive:
                    row = archiveRecord(entry.entry, key: key, item: item, width: width, context: context, dates: cache.dates)
                case .state:
                    if var state = ChatListChromeLoomLibrary.stateRecord(entry: entry.entry, item: item, key: key) {
                        if case let .birthdays(birthdays) = entry.entry {
                            peers.append(contentsOf: birthdays.prefix(2).map { $0.peer._asPeer() })
                        }
                        if let auction = item as? ChatListAuctionInfoItem {
                            auctionTitle = auction.title
                        }
                        switch entry.entry {
                        case .empty, .loading:
                            let fields = remainingViewportFields()
                            state["heightBefore"] = .double(fields.heightBefore)
                            state["followsSpace"] = .bool(fields.followsSpace)
                            if let sessionHeight = fields.sessionHeight {
                                state["sessionHeightBefore"] = .double(sessionHeight)
                            }
                            if let deprecatedHeight = fields.deprecatedHeight {
                                state["deprecatedHeightBefore"] = .double(deprecatedHeight)
                            }
                            if let birthdayHeight = fields.birthdayHeight {
                                state["birthdayHeightBefore"] = .double(birthdayHeight)
                            }
                        default:
                            break
                        }
                        state["id"] = .string(key)
                        state["height"] = .double(Double(item.height))
                        state["compact"] = .bool(width <= 70)
                        row = .record(state)
                    }
                case .chat, .space, .none:
                    row = nil
                }
                if let row {
                    place(row, key: key, pinnedChat: false)
                    nextRecords[key] = (entry, row)
                }
            }
        }
        cache.records = nextRecords
        cache.previousFolderTagTopicWidths = cache.previousFolderTagTopicWidths.filter { byKey[$0.key] == $0.value.entry }
        cache.stale = nextStale
        cache.presenceExpiries = nextPresenceExpiries
        for (key, value) in nextRecords {
            if case let .chat(_, _, _, _, _, _, _, _, folders, _, _, _) = value.0.entry, folders?.showTags == true { tagged.insert(key) }
            else if case let .record(fields) = value.1, fields["topic"]?.text.isEmpty == false || fields["chips"] != nil { tagged.insert(key) }
        }
        cache.tagged = tagged
        cache.auctionGiftFiles.update(title: auctionTitle)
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
        makeItem: (AppearanceWrapperEntry<UIChatListEntry>) -> ChatListRow,
        peers: inout [Peer],
        upsertedLegacy: inout [(String, ChatListRow)],
        removedLegacy: inout [String]
    ) -> Value? {
        if isNative(entry.entry) {
            if case let .chat(item, _, _, _, _, _, _, _, _, _, _, _) = entry.entry,
               let presence = item.presence?._asPresence(),
               item.storyStats?.hasLiveItems != true,
               context.peerId != item.renderedPeer.peerId,
               item.renderedPeer.peerId != servicePeerId,
               let offlineAt = presenceOfflineAt(presence, timeDifference: context.timeDifference, now: now) {
                cache.presenceExpiries[key] = offlineAt
            } else {
                cache.presenceExpiries.removeValue(forKey: key)
            }
            guard let rec = record(entry.entry, key: key, groupId: groupId, savedMessages: cache.savedMessages, context: context, width: width, dates: cache.dates) else { return nil }
            if cache.legacy.removeValue(forKey: key) != nil {
                removedLegacy.append(key)
            }
            if case let .chat(item, _, _, _, _, _, _, _, folders, _, _, _) = entry.entry {
                peers.append(contentsOf: avatarPeers(item))
                peers.append(contentsOf: embeddedAuthors(item))
                var isTagged = folders?.showTags == true
                if !isTagged, case let .record(fields) = rec, fields["topic"]?.text.isEmpty == false || fields["chips"] != nil { isTagged = true }
                if isTagged { cache.tagged.insert(key) } else { cache.tagged.remove(key) }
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
            _ = item.makeSize(width, oldWidth: 0)
        }
        cache.legacy[key] = (entry, item, width)
        upsertedLegacy.append((key, item))
        switch route(entry.entry) {
        case .synthetic:
            guard let synthetic = synthesized(entry.entry, messages: (item as? ChatListRowItem).map { row in row.message.map { [$0] } ?? [] }),
                  let rec = record(synthetic.entry, key: key, groupId: groupId, context: context, width: width, dates: cache.dates) else { return nil }
            if case let .chat(chat, _, _, _, _, _, _, _, _, _, _, _) = synthetic.entry {
                peers.append(contentsOf: avatarPeers(chat))
            }
            return applySynthetic(rec, synthetic.synthetic)
        case .archive:
            return archiveRecord(entry.entry, key: key, item: item, width: width, context: context, dates: cache.dates)
        case .state:
            guard var state = ChatListChromeLoomLibrary.stateRecord(entry: entry.entry, item: item, key: key) else { return nil }
            if case let .birthdays(birthdays) = entry.entry {
                peers.append(contentsOf: birthdays.prefix(2).map { $0.peer._asPeer() })
            }
            state["id"] = .string(key)
            state["height"] = .double(Double(item.height))
            state["compact"] = .bool(width <= 70)
            return .record(state)
        case .chat, .space, .none:
            return nil
        }
    }

    static func spaceRecord(key: String) -> Value {
        .record(LoomRecord(shape: spaceRecordShape, values: [.string(key), .string("space")]))
    }

    static func prepareOps(_ entries: [AppearanceWrapperEntry<UIChatListEntry>], cache: Cache, width: CGFloat, groupId: EngineChatList.Group, context: any AccountContextProtocol, window: Int = .max, makeItem: (AppearanceWrapperEntry<UIChatListEntry>) -> ChatListRow) -> Prepared {
        let compact = context.layout == .minimisize
        let nowDate = Date()
        let now = nowDate.timeIntervalSince1970
        let dayStart = Calendar.current.startOfDay(for: nowDate).timeIntervalSince1970
        let pinnedWasDirty = cache.pinnedDirty.swap(false)
        if !cache.opsReady || entries.isEmpty || cache.compact != compact || cache.width != width || pinnedWasDirty || (cache.dayStart != 0 && cache.dayStart != dayStart) || cache.invalidateExpired(now: now, dayStart: dayStart) > 0 {
            cache.clearOps()
            return prepare(entries, cache: cache, width: width, groupId: groupId, context: context, window: window, makeItem: makeItem, seedOps: true)
        }
        cache.dates.prepare(now: nowDate, dayStart: dayStart)

        var zone = 0
        var headEnd = 0
        var pinnedEnd = 0
        var hideContent = false
        var autohide: Autohide?
        var canDelta = true
        let hasPinned = entries.contains { $0.entry.index.pinningIndex != nil && !isAd($0.entry) && route($0.entry) == .chat }
        entries.withUnsafeBufferPointer { buf in
            let n = buf.count
            var i = 0
            while i < n {
                let e = buf[i].entry
                switch e {
                case let .chat(_, _, addition, _, status, _, _, hidden, _, _, _, _):
                    if status != nil { canDelta = false; return }
                    if hidden { hideContent = true }
                    if zone == 0 && !hasPinned { zone = 2 }
                    let pinnedChat = e.index.pinningIndex != nil && addition == nil
                    if pinnedChat && zone < 2 {
                        zone = 1
                        pinnedEnd = i + 1
                    } else {
                        if zone == 1 { zone = 2 }
                        if zone == 0 { headEnd = i + 1; pinnedEnd = i + 1 }
                    }
                case .auction, .empty, .loading:
                    canDelta = false
                    return
                default:
                    if route(e) == .none { canDelta = false; return }
                    if autohide == nil, let status = hideStatus(e) {
                        autohide = Autohide(key: key(e.stableId), hidden: status == .hidden(true), untilOverscroll: status.isHidden, archive: true)
                    }
                    if zone == 1 { zone = 2 }
                    if zone == 0 { headEnd = i + 1; pinnedEnd = i + 1 }
                }
                i += 1
            }
        }
        guard canDelta, autohide == cache.lastAutohide else {
            cache.clearOps()
            return prepare(entries, cache: cache, width: width, groupId: groupId, context: context, window: window, makeItem: makeItem, seedOps: true)
        }

        let oldHeadEnd = cache.lastHeadCount
        let oldPinnedEnd = oldHeadEnd + cache.lastPinnedCount
        let oldHeadSlice = cache.lastEntries[0..<oldHeadEnd]
        let oldPinnedSlice = cache.lastEntries[oldHeadEnd..<oldPinnedEnd]
        let oldRestSlice = cache.lastEntries[oldPinnedEnd..<cache.lastEntries.count]
        let headSlice = entries[0..<headEnd]
        let pinnedSlice = entries[headEnd..<pinnedEnd]
        let restSlice = entries[pinnedEnd..<entries.count]

        @inline(__always)
        func diffSection(_ left: ArraySlice<AppearanceWrapperEntry<UIChatListEntry>>, _ right: ArraySlice<AppearanceWrapperEntry<UIChatListEntry>>, assumeLeftSorted: Bool) -> (result: LoomListMerge.Result<AppearanceWrapperEntry<UIChatListEntry>>, sorted: Bool) {
            if let sorted = LoomListMerge.mergeSorted(
                left: left,
                right: right,
                id: { $0.entry.stableId },
                isEqual: { $0 == $1 },
                comesBefore: { $0.entry.index > $1.entry.index },
                assumeLeftSorted: assumeLeftSorted
            ) {
                return (sorted, true)
            }
            return (LoomListMerge.mergeKeyed(left: left, right: right, id: { $0.entry.stableId }, isEqual: { $0 == $1 }), false)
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
            cache.clearOps()
            return prepare(entries, cache: cache, width: width, groupId: groupId, context: context, window: window, makeItem: makeItem, seedOps: true)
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
                    if oldEntry != item {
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

        func phaseB(section: Int, sectionOffset: Int, sectionCount: Int, plan: inout SectionPlan) -> Bool {
            for ins in plan.pendingInserts {
                guard let built = buildDeltaRow(ins.entry, key: ins.key, cache: cache, width: width, groupId: groupId, context: context, now: now, makeItem: makeItem, peers: &peers, upsertedLegacy: &upsertedLegacy, removedLegacy: &removedLegacy) else {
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
                guard let built = buildDeltaRow(upd.entry, key: upd.key, cache: cache, width: width, groupId: groupId, context: context, now: now, makeItem: makeItem, peers: &peers, upsertedLegacy: &upsertedLegacy, removedLegacy: &removedLegacy) else {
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
            cache.clearOps()
            return prepare(entries, cache: cache, width: width, groupId: groupId, context: context, window: window, makeItem: makeItem, seedOps: true)
        }

        let topBound = 30
        let restTopTouched = restRes.removed.contains(where: { $0 < topBound })
            || restRes.inserted.contains(where: { $0.newIndex < topBound })
            || restRes.updated.contains(where: { $0.newIndex < topBound })
        var preload: [ChatHistoryPreloadItem]? = nil
        if headChanges > 0 || pinnedChanges > 0 || restTopTouched {
            var nextPreload: [ChatHistoryPreloadItem] = []
            nextPreload.reserveCapacity(30)
            for entry in entries {
                if nextPreload.count >= 30 { break }
                if case let .chat(item, _, _, _, _, _, _, _, _, _, _, _) = entry.entry {
                    nextPreload.append(ChatHistoryPreloadItem(index: entry.entry.index, threadId: nil, isMuted: item.isMuted, hasUnread: !badgeText(item, messages: item.messages.map { $0._asMessage() }, context: context).isEmpty))
                }
            }
            preload = nextPreload
        }

        var refreshAt = dayStart + 86_401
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
