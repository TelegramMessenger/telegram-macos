import Foundation
import Postbox
import TelegramCore
import SwiftSignalKit
import HiddenSpace

public final class HiddenChatsContext {
    private static let lock = NSLock()
    private static var contexts: [AccountRecordId: HiddenChatsContext] = [:]

    private static let chatsFilePrefix = "chats-"
    private static let chatsLabel = "hidden chats"

    public static func context(for account: Account) -> HiddenChatsContext {
        HiddenChatsContext.lock.lock()
        defer { HiddenChatsContext.lock.unlock() }
        if let existing = HiddenChatsContext.contexts[account.id], existing.postbox === account.postbox {
            return existing
        }
        let context = HiddenChatsContext(accountId: account.id, userId: account.peerId, postbox: account.postbox, account: account)
        HiddenChatsContext.contexts[account.id] = context
        return context
    }

    public static func all() -> [HiddenChatsContext] {
        HiddenChatsContext.lock.lock()
        defer { HiddenChatsContext.lock.unlock() }
        return Array(HiddenChatsContext.contexts.values)
    }

    public static func remove(accountId: AccountRecordId) {
        HiddenChatsContext.lock.lock()
        let removed = HiddenChatsContext.contexts.removeValue(forKey: accountId)
        HiddenChatsContext.lock.unlock()
        removed?.leavePrivate()
    }

    private struct PrivateSpace {
        let slot: HiddenSpaceSlot
        var peerIds: Set<PeerId>
        var addHintDismissed: Bool
    }

    private struct PrivateState: Equatable {
        let peerIds: Set<PeerId>
        let addHintDismissed: Bool
    }

    private static let prefsFilePrefix = "prefs-"
    private static let prefsLabel = "hidden chats prefs"

    public let accountId: AccountRecordId
    public let userId: PeerId

    private var chatsFileName: String {
        return HiddenChatsContext.chatsFilePrefix + "u" + String(self.userId.toInt64())
    }

    private var prefsFileName: String {
        return HiddenChatsContext.prefsFilePrefix + "u" + String(self.userId.toInt64())
    }

    private var legacyChatsFileName: String {
        return HiddenChatsContext.chatsFilePrefix + String(self.accountId.int64)
    }

    private var legacyPrefsFileName: String {
        return HiddenChatsContext.prefsFilePrefix + String(self.accountId.int64)
    }

    private func migrateLegacyFiles(in slot: HiddenSpaceSlot) {
        for (legacy, current, label) in [(self.legacyChatsFileName, self.chatsFileName, HiddenChatsContext.chatsLabel), (self.legacyPrefsFileName, self.prefsFileName, HiddenChatsContext.prefsLabel)] {
            guard let data = slot.readPaddedSealedFile(name: legacy, label: label) else {
                continue
            }
            if slot.readPaddedSealedFile(name: current, label: label) == nil {
                guard (try? slot.writePaddedSealedFile(data, name: current, label: label)) != nil else {
                    continue
                }
            }
            try? slot.scrubFile(name: legacy)
        }
    }

    public func dismissAddHint() {
        var state: PrivateState?
        _ = self.privateValue.modify { value in
            guard var value = value else {
                return nil
            }
            try? value.slot.writePaddedSealedFile(Data([1]), name: self.prefsFileName, label: HiddenChatsContext.prefsLabel)
            value.addHintDismissed = true
            state = PrivateState(peerIds: value.peerIds, addHintDismissed: true)
            return value
        }
        if let state = state {
            self.privatePromise.set(state)
            HiddenChatsEntry.shared.refreshSlotFiles()
        }
    }
    private let postbox: Postbox
    private let hiddenValue = Atomic<Set<PeerId>?>(value: nil)
    private let mainSessionsValue = Atomic<[PeerId: [HiddenChatsMainSession]]>(value: [:])
    private let releasedValue = Atomic<Set<PeerId>>(value: [])
    private let mainMessageIdsValue = Atomic<[PeerId: Set<MessageId>]>(value: [:])
    private let notedMainMessageIds = Atomic<Set<MessageId>>(value: [])
    private let openMainSessions = Atomic<[PeerId: HiddenChatsMainSession]>(value: [:])
    private let privateEnteredAt = Atomic<Int32?>(value: nil)
    private static let mainSessionGrace: Int32 = 10
    private let privateValue = Atomic<PrivateSpace?>(value: nil)
    private let privatePromise = ValuePromise<PrivateState?>(nil, ignoreRepeated: true)
    private let settingsDisposable = MetaDisposable()
    private let settingsPromise = Promise<HiddenChatsSettings>()
    private let associatedPromise = Promise<[PeerId: Set<PeerId>]>([:])
    private let associatedValue = Atomic<[PeerId: Set<PeerId>]>(value: [:])
    private let associatedDisposable = MetaDisposable()

    private final class WeakAccountBox {
        weak var value: Account?

        init(_ value: Account) {
            self.value = value
        }
    }

    private static func linkedPeers(account: Account?, peerIds: Set<PeerId>) -> Signal<[PeerId: Set<PeerId>], NoError> {
        guard let account = account else {
            return .single([:])
        }
        let watched = peerIds.filter { $0.namespace == Namespaces.Peer.CloudGroup || $0.namespace == Namespaces.Peer.CloudChannel }
        if watched.isEmpty {
            return .single([:])
        }
        return combineLatest(watched.map { peerId -> Signal<(PeerId, PeerId?), NoError> in
            return account.viewTracker.peerView(peerId, updateData: peerId.namespace == Namespaces.Peer.CloudChannel)
            |> map { view -> (PeerId, PeerId?) in
                if let group = view.peers[peerId] as? TelegramGroup {
                    return (peerId, group.migrationReference?.peerId)
                }
                if let cachedData = view.cachedData as? CachedChannelData, case let .known(linked) = cachedData.linkedDiscussionPeerId {
                    return (peerId, linked)
                }
                return (peerId, nil)
            }
            |> distinctUntilChanged(isEqual: { $0.0 == $1.0 && $0.1 == $1.1 })
        })
        |> map { pairs -> [PeerId: Set<PeerId>] in
            var result: [PeerId: Set<PeerId>] = [:]
            for (peerId, linked) in pairs {
                if let linked = linked {
                    result[peerId, default: []].insert(linked)
                }
            }
            return result
        }
    }

    private static func expand(_ peerIds: Set<PeerId>, _ associated: [PeerId: Set<PeerId>]) -> Set<PeerId> {
        var result = peerIds
        for peerId in peerIds {
            if let secretChats = associated[peerId] {
                result.formUnion(secretChats)
            }
        }
        return result
    }

    public let visibility: Signal<HiddenChatsVisibility, NoError>

    private init(accountId: AccountRecordId, userId: PeerId, postbox: Postbox, account: Account) {
        self.accountId = accountId
        self.userId = userId
        self.postbox = postbox
        self.settingsPromise.set(HiddenChatsStorage.settings(postbox: postbox, userId: userId))
        let settings = self.settingsPromise.get()
        if let cached = HiddenChatsStorage.cachedSettings(userId: userId) {
            _ = self.mainMessageIdsValue.swap(Dictionary(grouping: cached.mainMessageIds, by: { $0.peerId }).mapValues { Set($0) })
            _ = self.mainSessionsValue.swap(Dictionary(grouping: cached.mainSessions, by: { $0.peerId }))
            _ = self.releasedValue.swap(Set(cached.releasedPeerIds))
            _ = self.hiddenValue.swap(Set(cached.peerIds))
        }
        HiddenChatsEntry.shared.registerSlotFiles([HiddenChatsContext.chatsFilePrefix + "u" + String(userId.toInt64()), HiddenChatsContext.prefsFilePrefix + "u" + String(userId.toInt64())])
        let weakAccount = WeakAccountBox(account)
        self.associatedPromise.set(combineLatest(settings, self.privatePromise.get())
        |> map { settings, privateState -> Set<PeerId> in
            return Set(settings.peerIds).union(privateState?.peerIds ?? [])
        }
        |> distinctUntilChanged
        |> mapToSignal { watched -> Signal<[PeerId: Set<PeerId>], NoError> in
            if watched.isEmpty {
                return .single([:])
            }
            let key: PostboxViewKey = .associatedPeerIds(peerIds: watched)
            let secretChats = postbox.combinedView(keys: [key])
            |> map { views -> [PeerId: Set<PeerId>] in
                return (views.views[key] as? AssociatedPeerIdsView)?.associatedPeerIds ?? [:]
            }
            let linked = HiddenChatsContext.linkedPeers(account: weakAccount.value, peerIds: watched)
            return combineLatest(secretChats, linked)
            |> map { secretChats, linked -> [PeerId: Set<PeerId>] in
                return secretChats.merging(linked, uniquingKeysWith: { $0.union($1) })
            }
        }
        |> distinctUntilChanged)
        let associatedValue = self.associatedValue
        self.associatedDisposable.set(self.associatedPromise.get().start(next: { associated in
            _ = associatedValue.swap(associated)
        }))
        self.visibility = combineLatest(settings, self.privatePromise.get(), self.associatedPromise.get())
        |> map { settings, privateState, associated -> HiddenChatsVisibility in
            return HiddenChatsVisibility(hiddenPeerIds: HiddenChatsContext.expand(Set(settings.peerIds), associated), privatePeerIds: privateState.map { HiddenChatsContext.expand($0.peerIds, associated) }, addHintDismissed: privateState?.addHintDismissed ?? false)
        }
        |> distinctUntilChanged
        let hiddenValue = self.hiddenValue
        let mainSessionsValue = self.mainSessionsValue
        let releasedValue = self.releasedValue
        let mainMessageIdsValue = self.mainMessageIdsValue
        self.settingsDisposable.set(settings.start(next: { settings in
            _ = mainMessageIdsValue.swap(Dictionary(grouping: settings.mainMessageIds, by: { $0.peerId }).mapValues { Set($0) })
            _ = mainSessionsValue.swap(Dictionary(grouping: settings.mainSessions, by: { $0.peerId }))
            _ = releasedValue.swap(Set(settings.releasedPeerIds))
            _ = hiddenValue.swap(Set(settings.peerIds))
        }))
    }

    deinit {
        self.settingsDisposable.dispose()
        self.associatedDisposable.dispose()
    }

    public var isLoaded: Bool {
        return self.hiddenValue.with { $0 != nil }
    }

    public var current: HiddenChatsVisibility {
        let hidden = self.hiddenValue.with { $0 } ?? []
        let privateSpace = self.privateValue.with { $0 }
        let associated = self.associatedValue.with { $0 }
        return HiddenChatsVisibility(hiddenPeerIds: HiddenChatsContext.expand(hidden, associated), privatePeerIds: privateSpace.map { HiddenChatsContext.expand($0.peerIds, associated) }, addHintDismissed: privateSpace?.addHintDismissed ?? false)
    }

    public func archivedHiddenState(_ visibility: HiddenChatsVisibility) -> Signal<HiddenChatsArchiveState, NoError> {
        if visibility.isPrivate || visibility.hiddenPeerIds.isEmpty {
            return .single(.unaffected)
        }
        let postbox = self.postbox
        let peerIds = visibility.hiddenPeerIds
        let unreadItems = peerIds.map { UnreadMessageCountsItem.peer(id: $0, handleThreads: true) } + [UnreadMessageCountsItem.total(nil)]
        return postbox.unreadMessageCountsView(items: unreadItems)
        |> mapToSignal { unread -> Signal<HiddenChatsArchiveState, NoError> in
            return postbox.transaction { transaction -> HiddenChatsArchiveState in
                var count = 0
                for peerId in peerIds {
                    guard let (groupId, _) = transaction.getPeerChatListIndex(peerId), groupId == Namespaces.PeerGroup.archive else {
                        continue
                    }
                    let messages = unread.count(for: .peer(id: peerId, handleThreads: true)) ?? 0
                    let markedUnread = transaction.getCombinedPeerReadState(peerId)?.markedUnread ?? false
                    if messages > 0 || markedUnread {
                        count += 1
                    }
                }
                let hasVisible = transaction.chatListGetAllPeerIds(groupId: Namespaces.PeerGroup.archive).contains(where: { !peerIds.contains($0) })
                return HiddenChatsArchiveState(hiddenUnread: count, hasVisibleChats: hasVisible)
            }
        }
        |> distinctUntilChanged
    }

    public func hasUnread(peerId: PeerId) -> Signal<Bool, NoError> {
        let postbox = self.postbox
        return postbox.unreadMessageCountsView(items: [.peer(id: peerId, handleThreads: true)])
        |> take(1)
        |> mapToSignal { unread -> Signal<Bool, NoError> in
            return postbox.transaction { transaction -> Bool in
                let messages = unread.count(for: .peer(id: peerId, handleThreads: true)) ?? 0
                return messages > 0 || (transaction.getCombinedPeerReadState(peerId)?.markedUnread ?? false)
            }
        }
    }

    public func historyFloor(for peerId: PeerId, now: Int32) -> Int32? {
        return self.current.opensWithoutHistory(peerId) ? now : nil
    }

    public func hasMainSessions(for peerId: PeerId, before timestamp: Int32) -> Bool {
        return self.mainSessionsValue.with { sessions in
            return sessions[peerId]?.contains(where: { $0.start < timestamp }) ?? false
        }
    }

    public func isVisibleWithoutHistory(_ message: Message, floor: Int32) -> Bool {
        if message.timestamp >= floor {
            return true
        }
        if self.mainMessageIdsValue.with({ $0[message.id.peerId]?.contains(message.id) ?? false }) {
            return true
        }
        return self.mainSessionsValue.with { sessions in
            return sessions[message.id.peerId]?.contains(where: { $0.contains(message.timestamp) }) ?? false
        }
    }

    public func mainMessages(peerId: PeerId) -> Signal<[Message], NoError> {
        let ids = self.mainMessageIdsValue.with { $0[peerId] } ?? []
        if ids.isEmpty {
            return .single([])
        }
        let key: PostboxViewKey = .messages(ids)
        return self.postbox.combinedView(keys: [key])
        |> map { views -> [Message] in
            return Array(((views.views[key] as? MessagesView)?.messages ?? [:]).values)
        }
    }

    public func noteMainMessages(_ messageIds: [MessageId]) {
        guard !self.isPrivate else {
            return
        }
        var fresh: [MessageId] = []
        let stored = self.mainMessageIdsValue.with { $0 }
        _ = self.notedMainMessageIds.modify { noted in
            var noted = noted
            for messageId in messageIds where messageId.namespace == Namespaces.Message.Cloud && !noted.contains(messageId) && !(stored[messageId.peerId]?.contains(messageId) ?? false) {
                noted.insert(messageId)
                fresh.append(messageId)
            }
            return noted
        }
        if !fresh.isEmpty {
            _ = HiddenChatsStorage.update(postbox: self.postbox, userId: self.userId, { $0.recordingMainMessages(fresh) }).start()
        }
    }

    public func noteMainSession(peerId: PeerId, floor: Int32, latest: Int32) {
        guard !self.isPrivate else {
            return
        }
        let end = self.clampedMainSessionEnd(floor: floor, end: latest)
        guard end >= floor else {
            return
        }
        var changed = false
        _ = self.openMainSessions.modify { sessions in
            var sessions = sessions
            if let current = sessions[peerId], current.start == floor, current.end >= end {
                return sessions
            }
            sessions[peerId] = HiddenChatsMainSession(peerId: peerId, start: floor, end: end)
            changed = true
            return sessions
        }
        if changed {
            self.writeMainSession(HiddenChatsMainSession(peerId: peerId, start: floor, end: end))
        }
    }

    public func endMainSession(peerId: PeerId, floor: Int32, now: Int32) {
        guard !self.isPrivate else {
            _ = self.openMainSessions.modify { sessions in
                var sessions = sessions
                if sessions[peerId]?.start == floor {
                    sessions[peerId] = nil
                }
                return sessions
            }
            return
        }
        var wasOpen = false
        _ = self.openMainSessions.modify { sessions in
            var sessions = sessions
            if sessions[peerId]?.start == floor {
                sessions[peerId] = nil
                wasOpen = true
            }
            return sessions
        }
        let wasStored = self.mainSessionsValue.with { $0[peerId]?.contains(where: { $0.start == floor }) ?? false }
        guard wasOpen || wasStored else {
            return
        }
        let end = self.clampedMainSessionEnd(floor: floor, end: now + HiddenChatsContext.mainSessionGrace)
        if end >= floor {
            self.writeMainSession(HiddenChatsMainSession(peerId: peerId, start: floor, end: end))
        }
    }

    private func clampedMainSessionEnd(floor: Int32, end: Int32) -> Int32 {
        if let enteredAt = self.privateEnteredAt.with({ $0 }), enteredAt >= floor {
            return min(end, enteredAt)
        }
        return end
    }

    private func writeMainSession(_ session: HiddenChatsMainSession) {
        _ = HiddenChatsStorage.update(postbox: self.postbox, userId: self.userId, { $0.recordingMainSession(session) }).start()
    }

    public func releaseFromMain(_ peerId: PeerId) -> Signal<Never, NoError> {
        _ = self.hiddenValue.modify { hidden in
            guard var hidden = hidden else {
                return hidden
            }
            hidden.remove(peerId)
            return hidden
        }
        _ = self.releasedValue.modify { released in
            var released = released
            released.insert(peerId)
            return released
        }
        return HiddenChatsStorage.update(postbox: self.postbox, userId: self.userId, { $0.releasing(peerId) })
    }

    public func closeMainSessions(at timestamp: Int32) {
        _ = self.privateEnteredAt.swap(timestamp)
        _ = HiddenChatsStorage.update(postbox: self.postbox, userId: self.userId, { $0.closingMainSessions(at: timestamp) }).start()
    }

    public var currentIfLoaded: HiddenChatsVisibility? {
        return self.isLoaded ? self.current : nil
    }

    public var currentWhenLoaded: Signal<HiddenChatsVisibility, NoError> {
        if let current = self.currentIfLoaded {
            return .single(current)
        }
        return self.visibility |> take(1)
    }

    public var isPrivate: Bool {
        return self.privateValue.with { $0 != nil }
    }

    public var activeSlotIndex: Int? {
        return self.privateValue.with { $0?.slot.index }
    }

    public func enterPrivate(slot: HiddenSpaceSlot) {
        if !HiddenChatsEntry.shared.occupiedSlots.contains(slot.index) {
            HiddenChatsEntry.shared.setSlot(slot.index, occupied: true)
        }
        self.migrateLegacyFiles(in: slot)
        var peerIds = HiddenChatsContext.decode(slot.readPaddedSealedFile(name: self.chatsFileName, label: HiddenChatsContext.chatsLabel))
        let legacyURL = slot.directory.appendingPathComponent("chats")
        if peerIds.isEmpty, FileManager.default.fileExists(atPath: legacyURL.path) {
            peerIds = HiddenChatsContext.decode(slot.readPaddedSealedFile(name: "chats", label: HiddenChatsContext.chatsLabel))
            if (try? slot.writePaddedSealedFile(HiddenChatsContext.encode(peerIds), name: self.chatsFileName, label: HiddenChatsContext.chatsLabel)) != nil {
                try? slot.scrubFile(name: "chats")
            }
        }
        let released = self.releasedValue.with { $0 }
        if !peerIds.isDisjoint(with: released) {
            peerIds.subtract(released)
            try? slot.writePaddedSealedFile(HiddenChatsContext.encode(peerIds), name: self.chatsFileName, label: HiddenChatsContext.chatsLabel)
        }
        let addHintDismissed = slot.readPaddedSealedFile(name: self.prefsFileName, label: HiddenChatsContext.prefsLabel)?.first == 1
        _ = self.privateValue.swap(PrivateSpace(slot: slot, peerIds: peerIds, addHintDismissed: addHintDismissed))
        self.privatePromise.set(PrivateState(peerIds: peerIds, addHintDismissed: addHintDismissed))
        HiddenChatsEntry.shared.refreshSlotFiles()
    }

    public func leavePrivate() {
        _ = self.privateValue.swap(nil)
        self.privatePromise.set(nil)
    }

    public func changePhrase(to phrase: String, store: HiddenSpaceStore) throws {
        guard let current = self.privateValue.with({ $0 }) else {
            throw HiddenSpaceError.slotChanged
        }
        let updated = try store.changePhrase(of: current.slot, to: phrase)
        _ = self.privateValue.modify { value in
            guard let value = value, value.slot === current.slot else {
                return value
            }
            return PrivateSpace(slot: updated, peerIds: value.peerIds, addHintDismissed: value.addHintDismissed)
        }
    }

    public func deleteSpace(store: HiddenSpaceStore) -> Signal<Never, NoError> {
        guard let current = self.privateValue.with({ $0 }) else {
            return .complete()
        }
        let directory = current.slot.directory
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(self.chatsFileName))
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(self.prefsFileName))
        let others = ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).filter { name in
            return name.hasPrefix(HiddenChatsContext.chatsFilePrefix) && current.slot.readPaddedSealedFile(name: name, label: HiddenChatsContext.chatsLabel) != nil
        }
        if others.isEmpty, (try? store.remove(current.slot)) != nil {
            HiddenChatsEntry.shared.setSlot(current.slot.index, occupied: false)
        } else {
            HiddenChatsEntry.shared.refreshSlotFiles()
        }
        return HiddenChatsStorage.update(postbox: self.postbox, userId: self.userId, { $0.removing(Array(current.peerIds)) })
    }

    public func hide(_ peerIds: [PeerId]) -> Signal<Never, NoError> {
        guard !peerIds.isEmpty, let updated = self.updatePrivate({ $0.union(peerIds) }) else {
            return .complete()
        }
        self.privatePromise.set(updated)
        HiddenChatsEntry.shared.refreshSlotFiles()
        return HiddenChatsStorage.update(postbox: self.postbox, userId: self.userId, { $0.adding(peerIds) })
    }

    public func unhide(_ peerIds: [PeerId]) -> Signal<Never, NoError> {
        guard !peerIds.isEmpty, let updated = self.updatePrivate({ $0.subtracting(peerIds) }) else {
            return .complete()
        }
        self.privatePromise.set(updated)
        HiddenChatsEntry.shared.refreshSlotFiles()
        return HiddenChatsStorage.update(postbox: self.postbox, userId: self.userId, { $0.removing(peerIds) })
    }

    private func updatePrivate(_ f: (Set<PeerId>) -> Set<PeerId>) -> PrivateState? {
        var result: PrivateState?
        _ = self.privateValue.modify { current in
            guard var current = current else {
                return nil
            }
            let updated = f(current.peerIds)
            do {
                try current.slot.writePaddedSealedFile(HiddenChatsContext.encode(updated), name: self.chatsFileName, label: HiddenChatsContext.chatsLabel)
            } catch {
                result = nil
                return current
            }
            current.peerIds = updated
            result = PrivateState(peerIds: updated, addHintDismissed: current.addHintDismissed)
            return current
        }
        return result
    }

    private static func encode(_ peerIds: Set<PeerId>) -> Data {
        var data = Data(capacity: peerIds.count * 8)
        for peerId in peerIds.sorted() {
            var value = peerId.toInt64().littleEndian
            data.append(Data(bytes: &value, count: 8))
        }
        return data
    }

    private static func decode(_ data: Data?) -> Set<PeerId> {
        guard let data = data, data.count % 8 == 0 else {
            return []
        }
        var result = Set<PeerId>()
        var offset = 0
        while offset < data.count {
            var value: Int64 = 0
            withUnsafeMutableBytes(of: &value) { buffer in
                _ = data.copyBytes(to: buffer, from: offset ..< offset + 8)
            }
            result.insert(PeerId(Int64(littleEndian: value)))
            offset += 8
        }
        return result
    }
}
