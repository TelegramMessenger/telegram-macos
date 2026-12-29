import Foundation
import HiddenChats
import InputDataUI
import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend

final class CalendarPage: LoomBoundLibrary, LoomPageBackend {
    private typealias Range = (min: Int32, max: Int32, days: Int)
    private static var gregorian: Calendar { Calendar(identifier: .gregorian) }
    private let context: any AccountContextProtocol, messageOnDay = Promise<(Int) -> EngineMessage?>({ _ in nil }), loading = DisposableSet()
    private var source: SparseMessageCalendar?, days = LoomCalendarDays()

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        self.context = context
    }
    deinit { loading.dispose() }

    func bind(_ screen: inout LoomScreenConfiguration) {
        let now = Value.int(Int(Date().timeIntervalSince1970))
        screen.state.merge(["initialDate": now, "now": now, "backingScale": .double(Double(context.window.backingScaleFactor))]) { opened, _ in opened }
    }
    func attach(_ screen: LoomScreenController) { _ = screen.hostObject("page") { self } }

    private func calendar(_ peerId: EnginePeer.Id) -> SparseMessageCalendar { context.engine.messages.sparseMessageCalendar(peerId: peerId, threadId: nil, tag: .photoOrVideo, displayMedia: true) }

    private func load(_ peerId: EnginePeer.Id) {
        guard source == nil else { return }
        let source = calendar(peerId)
        self.source = source
        loading.add((source.state |> deliverOnMainQueue).start(next: { [weak self] state in
            guard let self else { return }
            days.use(Self.gregorian, offset: context.timeDifference)
            let media = state.messagesByDay.values.lazy.map(\.message).filter { message in
                !message.containsSecretMedia && message.media.contains { $0 is TelegramMediaImage || ($0 as? TelegramMediaFile)?.isVideo == true }
            }
            let newest = Dictionary(media.map { (self.days.start(of: $0.timestamp), $0) }, uniquingKeysWith: { $0.index < $1.index ? $1 : $0 })
            messageOnDay.set(.single { newest[$0].map(EngineMessage.init) })
        }))
        loading.add((source.isLoadingMore |> distinctUntilChanged |> filter { !$0 } |> deliverOnMainQueue).start(next: { [weak source] _ in source?.loadMore() }))
    }

    private func visible(_ peerId: EnginePeer.Id) -> Signal<EnginePeer?, NoError> {
        combineLatest(queue: .mainQueue(), HiddenChatsContext.context(for: context.account).visibility, context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))) |> map { $0.isVisible(peerId) ? $1 : nil }
    }

    func observe(_ read: LoomReadRequest, _: LoomCall, _: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard case let .chatCalendar(peer, month) = read.fields else { return nil }
        guard let peerId = peer.flatMap(Int64.init).map(EnginePeer.Id.init) else {
            emit(LoomAppDataUpdate(["canSelect": false, "previews": [:]]))
            return {}
        }
        load(peerId)
        var days = month.map(LoomCalendarMonth.init)
        let context = self.context
        return combineLatest(queue: .mainQueue(), visible(peerId), messageOnDay.get()).start(next: { peer, message in
            let shown = peer == nil ? [] : (days?.dayStarts(in: Self.gregorian) ?? []).compactMap { day in message(day).map { (day, $0) } }
            let (previews, images) = Self.previews(shown, accountPeerId: context.peerId) { context.coversMedia(of: $0._asMessage()) }
            emit(LoomAppDataUpdate(["canSelect": .bool(peer.map(Self.canClear) ?? false), "previews": previews], native: images))
        }).dispose
    }

    func write(_ write: LoomWriteRequest, _ call: LoomCall, _: LoomAppDataAccountBackend) -> Bool {
        let work = MetaDisposable()
        func confirmed(_ peer: String, _ start: Int, _ end: Int, _ body: @escaping (EnginePeer, Range) -> Void) {
            guard let peerId = Int64(peer).map(EnginePeer.Id.init), let range = Self.range(start, end) else { return call.reply(.null) }
            work.set((visible(peerId) |> take(1)).start(next: { peer in
                if let peer, Self.canClear(peer) { body(peer, range) } else { call.reply(.null) }
            }))
        }
        switch write.fields {
        case let .prepareCalendarClear(peer, start, end):
            confirmed(peer, start, end) { [own = context.peerId] peer, range in call.reply(Self.confirmation(peer, days: range.days, own: own)) }
        case let .clearCalendarRange(peer, start, end, everyone):
            confirmed(peer, start, end) { [weak self] peer, range in self.map { work.set($0.clear(peer, range, everyone: everyone, call)) } }
        default: return false
        }
        call.waiveTimeout()
        call.onCancel(work.dispose)
        return true
    }

    private func clear(_ peer: EnginePeer, _ range: Range, everyone: Bool, _ call: LoomCall) -> Disposable? {
        let engine = context.engine
        if case .user = peer {
            let source = self.source ?? calendar(peer.id)
            _ = source.removeMessagesInRange(minTimestamp: range.min, maxTimestamp: range.max, type: everyone ? .forEveryone : .forLocalPeer, completion: { withExtendedLifetime(source) {} })
            call.reply(["outcome": .string(everyone ? "both" : "local"), "count": .int(range.days)])
            return nil
        }
        var author: EnginePeer.Id?, type: InteractiveMessagesDeletionType = everyone ? .forEveryone : .forLocalPeer
        if case let .channel(channel) = peer { (author, type) = (channel.hasPermission(.deleteAllMessages) ? nil : context.peerId, .forEveryone) }
        let location: SearchMessagesLocation = .peer(peerId: peer.id, fromId: author, tags: nil, reactions: nil, threadId: nil, minDate: range.min - 1, maxDate: range.max)
        func load(_ state: SearchMessagesState?) -> Signal<SearchMessagesResult, NoError> {
            engine.messages.searchMessages(location: location, query: "", state: state, limit: 100) |> mapToSignal { result, next in result.completed || state == next ? .single(result) : load(next) }
        }
        return (load(nil) |> deliverOnMainQueue).start(next: { result in
            let ids = Set(result.messages.lazy.filter { message in
                message.id.peerId == peer.id && message.id.namespace == Namespaces.Message.Cloud && message.timestamp >= range.min && message.timestamp < range.max && (author == nil || message.author?.id == author)
            }.map(\.id))
            if !ids.isEmpty { _ = engine.messages.deleteMessagesInteractively(messageIds: Array(ids), type: type).start() }
            call.reply(["outcome": ids.isEmpty ? "empty" : "messages", "count": .int(ids.count)])
        })
    }
}

extension CalendarPage {
    static func canClear(_ peer: EnginePeer) -> Bool {
        switch peer {
        case .user, .legacyGroup: return true
        case let .channel(channel):
            if channel.flags.contains(.isMonoforum) { return false }
            if case .broadcast = channel.info { return channel.hasPermission(.deleteAllMessages) }
            return true
        case .secretChat, .community: return false
        }
    }

    static func confirmation(_ peer: EnginePeer, days: Int, own: EnginePeer.Id) -> Value {
        var plan: LoomRecord = ["scope": "default", "days": .int(days)]
        switch peer {
        case let .user(user): if user.id != own, user.botInfo == nil { plan["peerName"] = .string(user.compactDisplayTitle) }
        case let .legacyGroup(group): if case .member = group.role {} else { plan["canDeleteForAllMembers"] = true }
        case let .channel(channel): plan["scope"] = channel.hasPermission(.deleteAllMessages) ? "all" : "own"
        case .secretChat, .community: return .null
        }
        return .record(plan)
    }

    private static func range(_ first: Int, _ last: Int) -> Range? {
        let start = Date(timeIntervalSince1970: TimeInterval(first)), end = Date(timeIntervalSince1970: TimeInterval(last)), calendar = gregorian
        guard start <= end, end <= calendar.startOfDay(for: Date()), let next = calendar.date(byAdding: .day, value: 1, to: end),
              let min = Int32(exactly: first), let max = Int32(exactly: next.timeIntervalSince1970) else { return nil }
        return (min, max, (calendar.dateComponents([.day], from: start, to: end).day ?? 0) + 1)
    }

    static func previews(_ days: [(start: Int, message: EngineMessage)], accountPeerId: EnginePeer.Id, covers: (EngineMessage) -> Bool) -> (Value, LoomAppDataImages) {
        var names: LoomRecord = [:], photos: [Bool: [String: ImageMediaReference]] = [:], videos: [Bool: [String: FileMediaReference]] = [:]
        for (day, message) in days {
            let spoiler = covers(message), name = "calendarPreview:\(day):\(accountPeerId.toInt64()):\(spoiler):\(message.id.peerId.toInt64()):\(message.id.namespace):\(message.id.id)"
            let reference = MessageReference(message._asMessage())
            if let photo = message.media.lazy.compactMap({ $0 as? TelegramMediaImage }).first {
                photos[spoiler, default: [:]][name] = .message(message: reference, media: photo)
            } else if let video = message.media.lazy.compactMap({ $0 as? TelegramMediaFile }).first(where: \.isVideo) {
                videos[spoiler, default: [:]][name] = .message(message: reference, media: video)
            } else { continue }
            names[String(day)] = .string(name)
        }
        return (.record(names), LoomAppDataImages(photos[false] ?? [:], files: videos[false] ?? [:], secretItems: photos[true] ?? [:], secretFiles: videos[true] ?? [:]))
    }
}
