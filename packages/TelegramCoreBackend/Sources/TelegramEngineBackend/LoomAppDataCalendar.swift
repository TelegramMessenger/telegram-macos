import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

final class LoomAppDataCalendarStore {
    final class Session {
        let source: SparseMessageCalendar
        private let disposable = DisposableSet()
        let changed = ValuePipe<Void>()
        var messagesByDay: [Int: Message] = [:]
        var refs = 0
        var releaseTimer: SwiftSignalKit.Timer?
        init(engine: TelegramEngine, peerId: PeerId, timeDifference: @escaping () -> Double) {
            source = engine.messages.sparseMessageCalendar(peerId: peerId, threadId: nil, tag: .photoOrVideo, displayMedia: true)
            disposable.add((source.state |> deliverOnMainQueue).start(next: { [weak self] state in
                guard let self else { return }
                let calendar = Calendar(identifier: .gregorian), offset = timeDifference()
                var messages: [Int: Message] = [:]
                for entry in state.messagesByDay.values {
                    let message = entry.message
                    guard !message.containsSecretMedia, message.media.contains(where: { $0 is TelegramMediaImage || ($0 as? TelegramMediaFile)?.isVideo == true }) else { continue }
                    let date = Date(timeIntervalSince1970: TimeInterval(message.timestamp) - offset)
                    let timestamp = Int(calendar.startOfDay(for: date).timeIntervalSince1970)
                    if let existing = messages[timestamp], existing.index >= message.index { continue }
                    messages[timestamp] = message
                }
                self.messagesByDay = messages
                self.changed.putNext(())
            }))
            disposable.add((source.isLoadingMore |> distinctUntilChanged |> filter { !$0 } |> deliverOnMainQueue).start(next: { [weak self] _ in self?.source.loadMore() }))
        }
        deinit {
            releaseTimer?.invalidate()
            disposable.dispose()
        }
    }

    private var sessions: [PeerId: Session] = [:]

    func acquire(engine: TelegramEngine, peerId: PeerId, timeDifference: @escaping () -> Double) -> Session {
        if let existing = sessions[peerId] {
            existing.releaseTimer?.invalidate()
            existing.releaseTimer = nil
            existing.refs += 1
            return existing
        }
        let session = Session(engine: engine, peerId: peerId, timeDifference: timeDifference)
        session.refs = 1
        sessions[peerId] = session
        return session
    }

    func release(_ peerId: PeerId) {
        guard let session = sessions[peerId] else { return }
        session.refs = max(0, session.refs - 1)
        guard session.refs == 0 else { return }
        let timer = SwiftSignalKit.Timer(timeout: 0.25, repeat: false, completion: { [weak self] in
            if let current = self?.sessions[peerId], current.refs == 0 { self?.sessions.removeValue(forKey: peerId) }
        }, queue: .mainQueue())
        session.releaseTimer = timer
        timer.start()
    }

    func active(_ peerId: PeerId) -> Session? { sessions[peerId] }
}

extension LoomAppDataAccountBackend {
    static func canClearCalendarRange(_ peer: EnginePeer) -> Bool {
        switch peer {
        case .user, .legacyGroup: return true
        case let .channel(channel):
            if channel.flags.contains(.isMonoforum) { return false }
            if case .broadcast = channel.info { return channel.hasPermission(.deleteAllMessages) }
            return true
        case .secretChat, .community: return false
        }
    }

    private static func calendarDayCount(_ start: Date, _ end: Date) -> Int {
        (Calendar(identifier: .gregorian).dateComponents([.day], from: start, to: end).day ?? 0) + 1
    }

    func chatCalendar(_ peerId: PeerId, month: Int?) -> AppDataSignal {
        let store = calendarStore, engine = engine, accountPeerId = engine.account.peerId, clock = { [weak context = hooks.context] in context?.timeDifference ?? 0 }
        let canSelect = engine.data.subscribe(EngineItem.Peer.Peer(id: peerId))
            |> map { $0.map(Self.canClearCalendarRange) ?? false } |> distinctUntilChanged
        let previews = Signal<LoomAppDataUpdate, NoError> { subscriber in
            var session: LoomAppDataCalendarStore.Session?
            let disposable = MetaDisposable()
            Queue.mainQueue().async {
                let s = store.acquire(engine: engine, peerId: peerId, timeDifference: clock)
                session = s
                func emit() {
                    guard let month else { return subscriber.putNext(LoomAppDataUpdate(.record([:]))) }
                    let cal = Calendar(identifier: .gregorian)
                    let monthDate = Date(timeIntervalSince1970: TimeInterval(month))
                    guard let firstDay = cal.date(from: cal.dateComponents([.year, .month], from: monthDate)),
                          let days = cal.range(of: .day, in: .month, for: firstDay) else {
                        return subscriber.putNext(LoomAppDataUpdate(.record([:])))
                    }
                    var map: [String: Value] = [:]
                    var items: [String: ImageMediaReference] = [:], files: [String: FileMediaReference] = [:]
                    var secretItems: [String: ImageMediaReference] = [:], secretFiles: [String: FileMediaReference] = [:]
                    for day in days {
                        guard let date = cal.date(bySetting: .day, value: day, of: firstDay) else { continue }
                        let sec = Int(cal.startOfDay(for: date).timeIntervalSince1970)
                        guard let message = s.messagesByDay[sec] else { continue }
                        let spoiler = message.attributes.contains { $0 is MediaSpoilerMessageAttribute }
                        let name = "calendarPreview:\(sec):\(accountPeerId.toInt64()):\(spoiler):\(message.id.peerId.toInt64()):\(message.id.namespace):\(message.id.id)"
                        if let image = message.media.compactMap({ $0 as? TelegramMediaImage }).first {
                            let ref = ImageMediaReference.message(message: MessageReference(message), media: image)
                            if spoiler { secretItems[name] = ref } else { items[name] = ref }
                            map[String(sec)] = .string(name)
                        } else if let file = message.media.compactMap({ $0 as? TelegramMediaFile }).first(where: { $0.isVideo }) {
                            let ref = FileMediaReference.message(message: MessageReference(message), media: file)
                            if spoiler { secretFiles[name] = ref } else { files[name] = ref }
                            map[String(sec)] = .string(name)
                        }
                    }
                    subscriber.putNext(LoomAppDataUpdate(.record(map), native: LoomAppDataImages(items, files: files, secretItems: secretItems, secretFiles: secretFiles)))
                }
                emit()
                disposable.set(s.changed.signal().start(next: { _ in emit() }))
            }
            return ActionDisposable {
                disposable.dispose()
                Queue.mainQueue().async {
                    if session != nil { store.release(peerId); session = nil }
                }
            }
        }
        return combineLatest(canSelect, previews) |> map { can, update in
            LoomAppDataUpdate(["canSelect": .bool(can), "previews": update.value], native: update.native)
        }
    }

    private func calendarRange(_ startSec: Int, _ endSec: Int) -> (start: Date, end: Date, min: Int32, max: Int32, days: Int)? {
        let cal = Calendar(identifier: .gregorian)
        let start = Date(timeIntervalSince1970: TimeInterval(startSec)), end = Date(timeIntervalSince1970: TimeInterval(endSec))
        guard start <= end, end <= cal.startOfDay(for: Date()), let next = cal.date(byAdding: .day, value: 1, to: end),
              let minimum = Int32(exactly: start.timeIntervalSince1970), let maximum = Int32(exactly: next.timeIntervalSince1970) else { return nil }
        return (start, end, minimum, maximum, Self.calendarDayCount(start, end))
    }

    func prepareCalendarClear(_ peerId: PeerId, start: Int, end: Int, _ call: LoomCall) {
        guard let range = calendarRange(start, end) else { return call.reply(.null) }
        let disposable = (engine.data.get(EngineItem.Peer.Peer(id: peerId)) |> deliverOnMainQueue).start(next: { [accountPeerId = engine.account.peerId] peer in
            guard let peer, Self.canClearCalendarRange(peer) else { return call.reply(.null) }
            var confirmation: [String: Value] = ["scope": "default", "days": .int(range.days)]
            switch peer {
            case let .user(user):
                if peerId != accountPeerId, user.botInfo == nil {
                    let name = (user.firstName?.isEmpty == false ? user.firstName : nil) ?? user.lastName ?? ""
                    confirmation["peerName"] = .string(name)
                }
            case let .legacyGroup(group):
                switch group.role {
                case .creator, .admin: confirmation["canDeleteForAllMembers"] = .bool(true)
                case .member: break
                }
            case let .channel(channel): confirmation["scope"] = channel.hasPermission(.deleteAllMessages) ? "all" : "own"
            default: return call.reply(.null)
            }
            call.reply(.record(confirmation))
        })
        call.onCancel { disposable.dispose() }
    }

    func clearCalendarRange(_ peerId: PeerId, start: Int, end: Int, everyone: Bool, _ call: LoomCall) {
        guard let range = calendarRange(start, end) else { return call.fail("cancelled") }
        let disposable = MetaDisposable()
        disposable.set((engine.data.get(EngineItem.Peer.Peer(id: peerId)) |> deliverOnMainQueue).start(next: { [weak self] peer in
            guard let self, let peer, Self.canClearCalendarRange(peer) else { return call.fail("cancelled") }
            if case .user = peer {
                let source = self.calendarStore.active(peerId)?.source ?? self.engine.messages.sparseMessageCalendar(peerId: peerId, threadId: nil, tag: .photoOrVideo, displayMedia: true)
                let type: InteractiveHistoryClearingType = everyone ? .forEveryone : .forLocalPeer
                _ = source.removeMessagesInRange(minTimestamp: range.min, maxTimestamp: range.max, type: type, completion: { withExtendedLifetime(source) {} })
                return call.reply(["outcome": .string(everyone ? "both" : "local"), "count": .int(range.days)])
            }
            let isChannel = peer.id.namespace == Namespaces.Peer.CloudChannel
            let author: PeerId? = if case let .channel(channel) = peer, !channel.hasPermission(.deleteAllMessages) { self.engine.account.peerId } else { nil }
            let type: InteractiveMessagesDeletionType = isChannel || everyone ? .forEveryone : .forLocalPeer
            let location: SearchMessagesLocation = .peer(peerId: peer.id, fromId: author, tags: nil, reactions: nil, threadId: nil, minDate: range.min - 1, maxDate: range.max)
            func load(_ state: SearchMessagesState?) -> Signal<[MessageId], NoError> {
                self.engine.messages.searchMessages(location: location, query: "", state: state, limit: 100) |> mapToSignal { result, nextState in
                    if result.completed || state == nextState {
                        var ids = Set<MessageId>()
                        return .single(result.messages.filter { message in
                            guard message.id.peerId == peer.id, message.id.namespace == Namespaces.Message.Cloud,
                                  message.timestamp >= range.min, message.timestamp < range.max else { return false }
                            if let author, message.author?.id != author { return false }
                            return ids.insert(message.id).inserted
                        }.map(\.id))
                    }
                    return load(nextState)
                }
            }
            disposable.set((load(nil) |> deliverOnMainQueue).start(next: { [engine = self.engine] ids in
                guard !ids.isEmpty else { return call.reply(["outcome": "empty", "count": 0]) }
                _ = engine.messages.deleteMessagesInteractively(messageIds: ids, type: type).start()
                call.reply(["outcome": "messages", "count": .int(ids.count)])
            }))
        }))
        call.onCancel { disposable.dispose() }
    }
}
