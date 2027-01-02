import PlatformServices
import InputDataUI
import Foundation
import Localization
import LoomApp
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import FoundationUtils; import TelegramMediaResources

extension ChatListLoomRows {
    final class DateCache {
        private(set) var refreshAt: Double = 0
        private var clock = Value.null
        private var timeZone: TimeZone?
        private var language: TelegramLocalization?
        let labels = MemoryCache<Int32, String>(maximumCount: 1_440)

        func prepare(now: Date, dayStart: Double, calendar: Calendar = .current) {
            let current: Value = ["day": .double(dayStart), "dates": LoomDateSettings.value]
            if clock == current && timeZone == calendar.timeZone && language === appCurrentLanguage { return }
            clock = current
            timeZone = calendar.timeZone
            language = appCurrentLanguage
            refreshAt = (calendar.dateInterval(of: .day, for: now)?.end.timeIntervalSince1970 ?? (dayStart + 86_400)) + 1
            labels.removeAll()
        }

        func label(_ timestamp: Int32) -> String {
            labels.value(timestamp > 0 ? timestamp / 60 : timestamp) {
                ChatListLoomRows.rowPresentation.with { $0.decide("rowDate", .int(Int(timestamp)), clock) }.asString ?? ""
            }
        }
    }

    enum OrderOp {
        case remove(Int)
        case insert(Int, String)
        case move(Int, Int)
    }

    struct Delta {
        var headOps: [Row]
        var pinnedOps: [Row]
        var restOps: [Row]
        var removedKeys: [String]
        var upsertedEntries: [(String, AppearanceWrapperEntry<UIChatListEntry>)]
        var orderOps: [OrderOp]
        var pinnedKeys: [String]?
        var preload: [ChatHistoryPreloadItem]?

        mutating func append(_ next: Delta) {
            if !upsertedEntries.isEmpty && !next.removedKeys.isEmpty {
                let removed = Set(next.removedKeys)
                upsertedEntries.removeAll { removed.contains($0.0) }
            }
            headOps.append(contentsOf: next.headOps)
            pinnedOps.append(contentsOf: next.pinnedOps)
            restOps.append(contentsOf: next.restOps)
            removedKeys.append(contentsOf: next.removedKeys)
            upsertedEntries.append(contentsOf: next.upsertedEntries)
            orderOps.append(contentsOf: next.orderOps)
            if let keys = next.pinnedKeys { pinnedKeys = keys }
            if let items = next.preload { preload = items }
        }
    }

    static func apply(_ delta: Delta, entries: inout [String: AppearanceWrapperEntry<UIChatListEntry>], order: inout [String]) {
        for k in delta.removedKeys { entries.removeValue(forKey: k) }
        for (k, e) in delta.upsertedEntries { entries[k] = e }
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
        var peers: [EngineRawPeer]
        let keys: [String]
        let preload: [ChatHistoryPreloadItem]
        let refreshAt: Double
        let pending: Bool
        let hideContent: Bool
        let autohide: Autohide?
        var delta: Delta?
        var unchanged = false
    }

    struct Autohide: Equatable {
        let key: String
        let hidden: Bool
        let untilOverscroll: Bool
        let archive: Bool
    }

    final class RowFrames {
        var tokens: [String: (id: Int64, frame: EmojiFrameRegistration)] = [:]
        var previews: [String: [EmojiFrameRegistration]] = [:]

        func preview(row: String, context: any AccountContextProtocol) -> (Int64, TelegramMediaFile?) -> String {
            let shown = previews.removeValue(forKey: row)
            return { [shown] id, file in
                _ = shown
                guard !(file?.resource is LocalBundleResource || file?.resource is ForumTopicIconResource),
                      let frame = EmojiFrames.register(fileId: id, file: file, context: context) else { return String(id) }
                self.previews[row, default: []].append(frame)
                return frame.source(.loop, still: context.isLite(.emoji) || Platform.current.accessibility.reduceMotion) + ":rate=30:tint"
            }
        }

        func retain(_ shows: (String) -> Bool) {
            tokens = tokens.filter { shows($0.key) }
            previews = previews.filter { shows($0.key) }
        }

        func source(_ id: Int64?, row: String, context: any AccountContextProtocol) -> String? {
            guard let id, id != 0 else {
                tokens[row] = nil
                return nil
            }
            if tokens[row]?.id != id {
                tokens[row] = EmojiFrames.register(fileId: id, context: context).map { (id, $0) }
            }
            return tokens[row].map { $0.frame.source(.playCount(2), still: true) + ":rate=30:tint" }
        }

        func icons(_ ids: [Int64], context: any AccountContextProtocol) -> Value {
            let retained = Set(ids)
            tokens = tokens.filter { retained.contains($0.value.id) }
            return .list(ids.map { id in
                let key = String(id)
                return .record(["id": .string(key), "media": .string(source(id, row: key, context: context) ?? "")])
            })
        }
    }

    final class Cache {
        let frames = RowFrames()
        var records: [String: (AppearanceWrapperEntry<UIChatListEntry>, Value)] = [:]
        var stale: [String: Value] = [:]
        var presenceExpiries: [String: Double] = [:]
        var dayStart: Double = 0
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
        let reading = readUserPresence(presence, timeDifference: timeDifference, relativeTo: Int32(clamping: Int64(now)))
        return reading.isOnline ? Double(reading.at) + 1 : nil
    }

    private static func presenceExpiry(for entry: UIChatListEntry, context: any AccountContextProtocol, now: Double) -> Double? {
        guard case let .chat(item, _, _, _, _, _, _, _, _, _, _, _) = entry,
              let presence = item.presence?._asPresence(), item.storyStats?.hasLiveItems != true,
              context.peerId != item.renderedPeer.peerId, item.renderedPeer.peerId != servicePeerId else { return nil }
        return presenceOfflineAt(presence, timeDifference: context.timeDifference, now: now)
    }

    static let rowHeight: CGFloat = 70
    static let deferThreshold = 8
    private static func preloadItems(_ entries: [AppearanceWrapperEntry<UIChatListEntry>], keys: [String], cache: Cache, context: any AccountContextProtocol) -> [ChatHistoryPreloadItem] {
        var items: [ChatHistoryPreloadItem] = []
        for (index, entry) in entries.enumerated() {
            guard case let .chat(item, _, _, _, _, _, _, _, _, _, _, _) = entry.entry else { continue }
            let badge: String
            if case let .record(row)? = cache.records[keys[index]]?.1, let text = row["badge"]?.asString {
                badge = text
            } else {
                badge = unreadBadge(item.readCounters, mention: item.hasUnseenMentions, transfer: chatListHasUnreadIncomingGramTransfer(item.messages.map { $0._asMessage() }, readState: item.readCounters, accountPeerId: context.peerId))
            }
            items.append(ChatHistoryPreloadItem(index: entry.entry.index, threadId: nil, isMuted: item.isMuted, hasUnread: !badge.isEmpty))
            if items.count == preloadLimit { break }
        }
        return items
    }

    private static let preloadLimit = 30

    static func pendingRecord(key: String) -> Value {
        .record(LoomRecord(shape: stubRecordShape, values: [.double(Double(rowHeight)), .string(key), .string("pending")]))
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

    static func dependsOnWidth(_ entry: UIChatListEntry, record: Value) -> Bool {
        if case let .chat(_, _, _, _, _, _, _, _, folders, _, _, _) = entry, folders?.showTags == true { return true }
        guard case let .record(fields) = record else { return false }
        return fields["topic"]?.text.isEmpty == false || fields["chips"] != nil
    }

    static func prepare(_ entries: [AppearanceWrapperEntry<UIChatListEntry>], cache: Cache, width: CGFloat, groupId: EngineChatList.Group, context: any AccountContextProtocol, window: Int = .max, height: CGFloat = 0, unchangedKeys: [String] = []) -> Prepared {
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
        let resized = cache.width != width
        if resized {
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
        var nextRecords: [String: (AppearanceWrapperEntry<UIChatListEntry>, Value)] = [:]
        nextRecords.reserveCapacity(min(entries.count, window))
        var nextPresenceExpiries: [String: Double] = [:]
        var nextStale: [String: Value] = [:]
        var peers: [EngineRawPeer] = []
        var refreshAt = cache.dates.refreshAt
        var pending = false
        var hideContent = false
        var autohide: Autohide?
        lazy var topicCache = TopicTitleLayout()
        lazy var activityCache = ActivityCache()
        let hasPinned = entries.contains { $0.entry.index.pinningIndex != nil && !isAd($0.entry) && route($0.entry) == .chat }
        var keys = unchangedKeys
        if keys.isEmpty { keys.reserveCapacity(entries.count) }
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
                        place(pendingRecord(key: key), key: key, pinnedChat: false)
                    }
                    pending = true
                    continue
                } else {
                    let previous = cache.previousFolderTagTopicWidths.removeValue(forKey: key)
                    let previousTopicWidth = previous.flatMap { $0.entry == entry ? $0.width : nil } ?? 0
                    if let record = record(entry.entry, key: key, groupId: groupId, savedMessages: cache.savedMessages, context: context,
                                           width: width, dates: cache.dates, previousFolderTagTopicWidth: previousTopicWidth,
                                           topicCache: topicCache, activityCache: activityCache, frames: cache.frames) {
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
                if let row = nonChatRow(entry, key: key, height: height, cache: cache, resized: resized, groupId: groupId, context: context, peers: &peers) {
                    place(row, key: key, pinnedChat: false)
                    nextRecords[key] = (entry, row)
                    if dependsOnWidth(entry.entry, record: row) { tagged.insert(key) }
                }
            }
        }
        cache.frames.retain { byKey[$0] != nil }
        cache.records = nextRecords
        cache.previousFolderTagTopicWidths = cache.previousFolderTagTopicWidths.filter { byKey[$0.key] == $0.value.entry }
        cache.stale = nextStale
        cache.presenceExpiries = nextPresenceExpiries
        cache.tagged = tagged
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
        return Prepared(head: head, pinned: pinned, rest: rest, pinnedKeys: pinnedKeys, entries: byKey, peers: peers, keys: keys, preload: preloadItems(entries, keys: keys, cache: cache, context: context), refreshAt: refreshAt, pending: pending, hideContent: hideContent, autohide: autohide)
    }

    private static func nonChatRow(_ wrapped: AppearanceWrapperEntry<UIChatListEntry>, key: String, height: CGFloat, cache: Cache, resized: Bool, groupId: EngineChatList.Group, context: any AccountContextProtocol, peers: inout [EngineRawPeer]) -> Value? {
        let entry = wrapped.entry
        switch route(entry) {
        case .synthetic:
            guard let synthetic = synthesized(entry),
                  let rec = record(synthetic.entry, key: key, groupId: groupId, context: context, width: cache.width, dates: cache.dates, frames: cache.frames) else { return nil }
            if case let .chat(chat, _, _, _, _, _, _, _, _, _, _, _) = synthetic.entry {
                appendRowPeers(chat, to: &peers, includeAuthors: false)
            }
            return applySynthetic(rec, synthetic.synthetic)
        case .archive:
            let reused = !resized && cache.records[key]?.0 == wrapped
            return archiveRecord(entry, key: key, reused: reused, context: context, dates: cache.dates, frames: cache.frames)
        case .state:
            return notice(entry, key: key, height: height, peers: &peers)
        case .chat, .space, .none:
            return nil
        }
    }

    private static func notice(_ entry: UIChatListEntry, key: String, height: CGFloat, peers: inout [EngineRawPeer]) -> Value? {
        var fields: [String: Value] = ["id": .string(key)]
        switch entry {
        case let .empty(filter, mode, _, peer, hidden):
            fields["kind"] = mode.groupId == .archive ? "emptyArchive" : "empty"
            fields["height"] = .double(Double(height))
            fields["isFolder"] = .bool(filter != .allChats)
            fields["isForum"] = .bool(mode.isForum)
            fields["forumId"] = (peer?.peer as? TelegramChannel).flatMap { $0.hasPermission(.manageTopics) || $0.hasPermission(.createTopics) ? .string(String($0.id.toInt64())) : nil } ?? .null
            fields["isCreator"] = .bool(peer?.peer.groupAccess.isCreator == true)
            fields["hideContent"] = .bool(hidden)
        case let .loading(filter):
            fields["kind"] = "loading"
            fields["height"] = .double(Double(height))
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
            fields["height"] = .double(64)
            fields["reviewId"] = .string(String(review.id))
            fields["device"] = .string(review.device)
            fields["location"] = .string(review.location)
        case let .sharedFolderUpdated(folder):
            fields["kind"] = "notice"
            fields["folderUpdate"] = true
            fields["folderId"] = .int(Int(folder.folderId))
            fields["updateCount"] = .int(folder.availableChatsToJoin)
        case .systemDeprecated:
            fields["kind"] = "deprecated"
        case .auction:
            fields["kind"] = "activeBids"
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
                guard oldFilter.folderId == newFilter.folderId else { return nil }
            } else {
                guard offset > 0, old.entry.index == new.entry.index, identity(old) == identity(new) else { return nil }
            }
            if !sameRow(old, new) { updates.append((offset, new, offset)) }
        }
        return LoomListMerge.Result(removed: [], inserted: [], updated: updates)
    }

    static func prepareOps(_ entries: [AppearanceWrapperEntry<UIChatListEntry>], cache: Cache, width: CGFloat, groupId: EngineChatList.Group, context: any AccountContextProtocol, height: CGFloat = 0) -> Prepared {
        func rebuild(unchangedKeys: [String] = []) -> Prepared {
            cache.clearOps()
            return prepare(entries, cache: cache, width: width, groupId: groupId, context: context, height: height, unchangedKeys: unchangedKeys)
        }

        let nowDate = Date()
        let now = nowDate.timeIntervalSince1970
        let calendar = Calendar.current
        let dayStart = calendar.startOfDay(for: nowDate).timeIntervalSince1970
        let pinnedWasDirty = cache.pinnedDirty.swap(false)
        if !cache.opsReady || entries.isEmpty || cache.width != width || pinnedWasDirty || (cache.dayStart != 0 && cache.dayStart != dayStart) || cache.invalidateExpired(now: now, dayStart: dayStart) > 0 {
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

        let identity = { (row: AppearanceWrapperEntry<UIChatListEntry>) in row.entry.stableId }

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

        if totalChanges > max(64, entries.count / 4),
           !restDiff.sorted || headChanges + pinnedChanges > 0 || !restRes.updated.isEmpty ||
           max(oldRestSlice.count, restSlice.count) >= ChatListLoomBody.deferredPreparationMinimum ||
           restChanges >= max(oldRestSlice.count, restSlice.count) || restRes.inserted.contains(where: { $0.oldIndex != nil }) {
            let updatesOnly = totalChanges == headRes.updated.count + pinnedRes.updated.count + restRes.updated.count
            let keys = updatesOnly && entries.count == cache.lastKeys.count ? cache.lastKeys : []
            return rebuild(unchangedKeys: keys)
        }

        var delta = Delta(headOps: [], pinnedOps: [], restOps: [], removedKeys: [], upsertedEntries: [], orderOps: [], pinnedKeys: nil, preload: nil)
        if totalChanges == 0 && hideContent == cache.lastHideContent {
            return Prepared(head: [], pinned: [], rest: [], pinnedKeys: [], entries: [:], peers: [], keys: [], preload: [], refreshAt: cache.lastRefreshAt, pending: false, hideContent: hideContent, autohide: autohide, delta: delta, unchanged: true)
        }

        var peers: [EngineRawPeer] = []
        lazy var activityCache = ActivityCache()

        typealias Changes = LoomListMerge.Result<AppearanceWrapperEntry<UIChatListEntry>>
        typealias Move = (old: Int, position: Int)

        func remove(_ changes: Changes, offset: Int, ops: inout [Row]) -> [Move] {
            guard !changes.removed.isEmpty else { return [] }
            let moved = Set(changes.inserted.lazy.compactMap(\.oldIndex))
            var moves: [Move] = []
            if !moved.isEmpty {
                for (removed, index) in changes.removed.enumerated() where moved.contains(index) {
                    moves.append((index, index - (removed - moves.count)))
                }
            }
            for index in changes.removed.reversed() where !moved.contains(index) {
                let key = cache.lastKeys.remove(at: offset + index)
                delta.removedKeys.append(key)
                cache.records.removeValue(forKey: key)
                cache.frames.tokens[key] = nil
                cache.frames.previews[key] = nil
                cache.presenceExpiries.removeValue(forKey: key)
                cache.tagged.remove(key)
                ops.append(.remove(key: .string(key), at: index))
                delta.orderOps.append(.remove(offset + index))
            }
            return moves
        }

        func build(_ entry: AppearanceWrapperEntry<UIChatListEntry>, key: String) -> Value? {
            let row: Value?
            if isNative(entry.entry) {
                cache.presenceExpiries[key] = presenceExpiry(for: entry.entry, context: context, now: now)
                row = record(entry.entry, key: key, groupId: groupId, savedMessages: cache.savedMessages, context: context, width: width, dates: cache.dates, activityCache: activityCache, frames: cache.frames)
                if case let .chat(item, _, _, _, _, _, _, _, _, _, _, _) = entry.entry {
                    appendRowPeers(item, to: &peers)
                }
            } else if case .space = entry.entry {
                row = spaceRecord(key: key)
            } else {
                row = nonChatRow(entry, key: key, height: height, cache: cache, resized: false, groupId: groupId, context: context, peers: &peers)
            }
            guard let row else { return nil }
            if dependsOnWidth(entry.entry, record: row) { cache.tagged.insert(key) } else { cache.tagged.remove(key) }
            cache.records[key] = (entry, row)
            delta.upsertedEntries.append((key, entry))
            return row
        }

        func publish(_ changes: Changes, old: ArraySlice<AppearanceWrapperEntry<UIChatListEntry>>, offset: Int, moves: inout [Move], ops: inout [Row]) -> Bool {
            for (index, item, previous) in changes.inserted {
                var from: Int?
                if let previous {
                    guard let i = moves.firstIndex(where: { $0.old == previous }) else { return false }
                    let position = moves.remove(at: i).position
                    from = position
                    for i in moves.indices where moves[i].position > position { moves[i].position -= 1 }
                }
                var target = index
                for move in moves where move.position < target { target += 1 }
                for i in moves.indices where moves[i].position >= target { moves[i].position += 1 }
                if let from, let previous {
                    let key = cache.lastKeys[offset + from]
                    if from != target {
                        cache.lastKeys.remove(at: offset + from)
                        cache.lastKeys.insert(key, at: offset + target)
                        ops.append(.move(key: .string(key), to: target, from: from))
                        delta.orderOps.append(.move(offset + from, offset + target))
                    }
                    if !sameRow(old[old.startIndex + previous], item) {
                        guard let row = build(item, key: key) else { return false }
                        ops.append(.update(key: .string(key), record: row, at: target))
                    }
                } else {
                    let key = self.key(item.entry.stableId)
                    guard let row = build(item, key: key) else { return false }
                    cache.lastKeys.insert(key, at: offset + target)
                    ops.append(.insert(at: target, record: row))
                    delta.orderOps.append(.insert(offset + target, key))
                }
            }
            for (index, item, _) in changes.updated {
                let key = cache.lastKeys[offset + index]
                guard let row = build(item, key: key) else { return false }
                ops.append(.update(key: .string(key), record: row, at: index))
            }
            return true
        }

        var headOps: [Row] = [], pinnedOps: [Row] = [], restOps: [Row] = []
        var restMoves = remove(restRes, offset: oldPinnedEnd, ops: &restOps)
        var pinnedMoves = remove(pinnedRes, offset: oldHeadEnd, ops: &pinnedOps)
        var headMoves = remove(headRes, offset: 0, ops: &headOps)
        guard publish(headRes, old: oldHeadSlice, offset: 0, moves: &headMoves, ops: &headOps),
              publish(pinnedRes, old: oldPinnedSlice, offset: headEnd, moves: &pinnedMoves, ops: &pinnedOps),
              publish(restRes, old: oldRestSlice, offset: pinnedEnd, moves: &restMoves, ops: &restOps) else {
            return rebuild()
        }
        delta.headOps = headOps
        delta.pinnedOps = pinnedOps
        delta.restOps = restOps
        cache.lastEntries = entries
        cache.lastHeadCount = headEnd
        cache.lastPinnedCount = pinnedEnd - headEnd
        if pinnedChanges > 0 { delta.pinnedKeys = Array(cache.lastKeys[headEnd..<pinnedEnd]) }

        let topBound = preloadEnd - pinnedEnd
        let restTopTouched = restRes.removed.contains(where: { $0 < topBound })
            || restRes.inserted.contains(where: { $0.newIndex < topBound })
            || restRes.updated.contains(where: { $0.newIndex < topBound })
        if headChanges > 0 || pinnedChanges > 0 || restTopTouched { delta.preload = preloadItems(entries, keys: cache.lastKeys, cache: cache, context: context) }

        var refreshAt = cache.dates.refreshAt
        if !cache.presenceExpiries.isEmpty {
            for exp in cache.presenceExpiries.values { refreshAt = min(refreshAt, exp) }
        }
        cache.lastHideContent = hideContent
        cache.lastRefreshAt = refreshAt

        return Prepared(head: [], pinned: [], rest: [], pinnedKeys: [], entries: [:], peers: peers, keys: [], preload: [], refreshAt: refreshAt, pending: false, hideContent: hideContent, autohide: autohide, delta: delta)
    }
}
