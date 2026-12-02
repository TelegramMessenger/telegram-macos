import Cocoa
import CalendarUtils
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TGUIKit

enum CalendarModalLoomLibrary {
    private static let lowYear = 2013
    private static let previewPrefix = "calendarPreview:"

    static func initialState(current: Date, peerId: PeerId?, scale: CGFloat) -> [String: Value] {
        let calendar = Calendar(identifier: .gregorian)
        let day = calendar.startOfDay(for: current)
        return [
            "month": .int(timestamp(CalendarUtils.monthDay(1, date: day))),
            "selectedDay": .int(timestamp(day)),
            "backingScale": .double(Double(scale)),
            "canSelectInitially": .bool(peerId?.namespace == Namespaces.Peer.CloudUser),
        ]
    }

    static func onSelection(_ select: @escaping (Date) -> Void) -> (Value) -> Void {
        return { result in
            if let seconds = result.asInt {
                select(Date(timeIntervalSince1970: TimeInterval(seconds)))
            }
        }
    }

    static func make(context: any AccountContextProtocol, peerId: PeerId?) -> (libraries: LoomLibraries, images: LoomImageSource?) {
        let libraries = LoomLibraries([LoomTelegramLibraries.calendarModal])
        implementDateFunctions(in: libraries)
        let media = peerId.map { ChatCalendarMedia(context: context, peerId: $0) }
        let previewsChanged = ValuePipe<Void>()
        media?.start(updated: { previewsChanged.putNext(()) })
        libraries.implementSource("calendarModal.previews") { args, _, update in
            guard let media, let date = date(args.first) else {
                update(.record([:]))
                return {}
            }
            let month = CalendarUtils.monthDay(1, date: date)
            let refresh = {
                var previews: [String: Value] = [:]
                for day in 1 ... CalendarUtils.lastDay(ofTheMonth: month) {
                    let seconds = timestamp(CalendarUtils.monthDay(day, date: month))
                    if let message = media.messagesByDay[seconds] {
                        previews[String(seconds)] = .string(previewName(context: context, message: message, seconds: seconds))
                    }
                }
                update(.record(previews))
            }
            refresh()
            let disposable = previewsChanged.signal().start(next: { _ in refresh() })
            return { disposable.dispose() }
        }
        libraries.implementSource("calendarModal.canSelect") { _, _, update in
            guard let peerId, peerId.namespace != Namespaces.Peer.CloudUser else { return {} }
            let disposable = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> deliverOnMainQueue).start(next: { peer in
                update(.bool(peer.map(chatCalendarCanClearRange) ?? false))
            })
            return { disposable.dispose() }
        }
        let deletion = CalendarRangeDeletion(context: context, peerId: peerId, media: media)
        libraries.implementAction("calendarModal.prepareClear") { args, call in
            deletion.prepare(event: args[0].text, start: date(args[1]), end: date(args[2]), call: call)
        }
        libraries.implementAction("calendarModal.clear") { args, call in
            deletion.clear(event: args[0].text, everyone: args[1].isTruthy, call: call)
        }

        guard let media else { return (libraries, nil) }
        let images = LoomImagePipeline()
        LoomMessageImages.register(images, prefix: previewPrefix) { name, scale in
            let timestampPart = name.dropFirst(previewPrefix.count).split(separator: ":", maxSplits: 1).first
            guard let timestampPart, let seconds = Int(timestampPart), let message = media.messagesByDay[seconds],
                  name == previewName(context: context, message: message, seconds: seconds) else { return .single(nil) }
            return .single(preview(context: context, message: message, scale: scale))
        }
        return (libraries, images)
    }

    static func implementDateFunctions(in libraries: LoomLibraries) {
        let dates = CalendarPickerDates(lowYear: lowYear)
        libraries.implement("calendarModal.month") { args in
            guard let month = date(args[0]) else { return .null }
            return dates.month(month, fitsWeeks: true)
        }
        libraries.implement("calendarModal.changeYear") { args in
            guard let month = date(args[0]), let selectedDay = date(args[1]), let year = args[2].asInt else { return .null }
            return dates.changeYear(month: month, selectedDay: selectedDay, year: year)
        }
        libraries.implement("calendarModal.dayCount") { args in
            guard let start = date(args[0]), let end = date(args[1]), start <= end else { return .int(0) }
            return .int(dayCount(start, end))
        }
    }

    private static func previewName(context: any AccountContextProtocol, message: Message, seconds: Int) -> String {
        let spoiler = message.attributes.contains { $0 is MediaSpoilerMessageAttribute }
        return previewPrefix + "\(seconds):\(context.peerId.toInt64()):\(spoiler):" + LoomMessageImages.name(photo: message.id)
    }

    private static func preview(context: any AccountContextProtocol, message: Message, scale: CGFloat) -> LoomMessageImages.Source? {
        let spoiler = message.attributes.contains { $0 is MediaSpoilerMessageAttribute }
        if let image = message.media.compactMap({ $0 as? TelegramMediaImage }).first {
            let reference = ImageMediaReference.message(message: MessageReference(message), media: image)
            if spoiler {
                return .init(signal: chatSecretPhoto(account: context.account, imageReference: reference, scale: scale), dimensions: image.representations.last?.dimensions.size ?? .zero)
            }
            return LoomMessageImages.photo(postbox: context.account.postbox, reference: reference, scale: scale)
        }
        if let file = message.media.compactMap({ $0 as? TelegramMediaFile }).first(where: { $0.isVideo }) {
            let reference = FileMediaReference.message(message: MessageReference(message), media: file)
            if spoiler {
                return .init(signal: chatSecretMessageVideo(account: context.account, fileReference: reference, scale: scale), dimensions: file.dimensions?.size ?? file.previewRepresentations.last?.dimensions.size ?? .zero)
            }
            return LoomMessageImages.file(account: context.account, reference: reference, scale: scale)
        }
        return nil
    }

    private static func timestamp(_ date: Date) -> Int {
        Int(date.timeIntervalSince1970)
    }

    private static func date(_ value: Value?) -> Date? {
        guard let seconds = value?.asInt else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(seconds))
    }

    static func dayCount(_ start: Date, _ end: Date) -> Int {
        let calendar = Calendar(identifier: .gregorian)
        return (calendar.dateComponents([.day], from: start, to: end).day ?? 0) + 1
    }
}

private final class CalendarRangeDeletion {
    private struct Plan {
        let peer: EnginePeer
        let minimum: Int32
        let maximum: Int32
        let days: Int
    }

    private let context: any AccountContextProtocol
    private let peerId: PeerId?
    private let media: ChatCalendarMedia?
    private let request = MetaDisposable()
    private var plan: Plan?

    init(context: any AccountContextProtocol, peerId: PeerId?, media: ChatCalendarMedia?) {
        self.context = context
        self.peerId = peerId
        self.media = media
    }

    deinit {
        request.dispose()
    }

    func prepare(event: String, start: Date?, end: Date?, call: LoomCall) {
        plan = nil
        let calendar = Calendar(identifier: .gregorian)
        guard let peerId, let start, let end, start <= end, end <= calendar.startOfDay(for: Date()),
              let nextDay = calendar.date(byAdding: .day, value: 1, to: end),
              let minimum = Int32(exactly: start.timeIntervalSince1970),
              let maximum = Int32(exactly: nextDay.timeIntervalSince1970) else {
            call.send(event, [.null])
            return
        }
        let days = CalendarModalLoomLibrary.dayCount(start, end)
        request.set((context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> deliverOnMainQueue).start(next: { [weak self] peer in
            guard let self, let peer, chatCalendarCanClearRange(peer) else {
                call.send(event, [.null])
                return
            }
            var option = ""
            var scope = "default"
            switch peer {
            case let .user(user):
                if peerId != self.context.peerId, user.botInfo == nil {
                    option = L.chat.messageDeleteForMeAndPerson(peer._asPeer().compactDisplayTitle)
                }
            case let .legacyGroup(group):
                switch group.role {
                case .creator, .admin: option = L.deleteChat.deleteGroupForAll
                case .member: break
                }
            case let .channel(channel):
                scope = channel.hasPermission(.deleteAllMessages) ? "all" : "own"
            default:
                call.send(event, [.null])
                return
            }
            self.plan = Plan(peer: peer, minimum: minimum, maximum: maximum, days: days)
            call.send(event, [["scope": .string(scope), "option": .string(option), "days": .int(days)]])
        }))
    }

    func clear(event: String, everyone: Bool, call: LoomCall) {
        guard let plan else {
            call.send(event, [.string("cancelled"), .int(0)])
            return
        }
        self.plan = nil
        if case .user = plan.peer, let media {
            let type: InteractiveHistoryClearingType = everyone ? .forEveryone : .forLocalPeer
            _ = media.source.removeMessagesInRange(minTimestamp: plan.minimum, maxTimestamp: plan.maximum, type: type, completion: {
                withExtendedLifetime(media) {}
            })
            call.send(event, [.string(everyone ? "both" : "local"), .int(plan.days)])
            return
        }
        let isChannel = plan.peer.id.namespace == Namespaces.Peer.CloudChannel
        let author: PeerId?
        if case let .channel(channel) = plan.peer, !channel.hasPermission(.deleteAllMessages) {
            author = context.peerId
        } else {
            author = nil
        }
        let type: InteractiveMessagesDeletionType = isChannel || everyone ? .forEveryone : .forLocalPeer
        let lookup = chatCalendarMessageIds(context: context, peerId: plan.peer.id, fromId: author, minTimestamp: plan.minimum, maxTimestamp: plan.maximum)
        var delivered = false
        let tracked = lookup |> afterDisposed {
            DispatchQueue.main.async {
                if !delivered { call.send(event, [.string("cancelled"), .int(0)]) }
            }
        }
        request.set(showModalProgress(signal: tracked, for: context.window).start(next: { [weak self] ids in
            delivered = true
            guard let self else { return }
            guard !ids.isEmpty else {
                call.send(event, [.string("empty"), .int(0)])
                return
            }
            _ = self.context.engine.messages.deleteMessagesInteractively(messageIds: ids, type: type).start()
            call.send(event, [.string("messages"), .int(ids.count)])
        }))
    }
}
